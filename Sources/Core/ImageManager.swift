// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Combine
import CryptoKit
import Compression

struct ReleaseManifest: Codable, Equatable {
    let schemaVersion: Int
    let version: String
    let imageFile: String
    let compression: String
    let compressedSizeBytes: Int64
    let uncompressedSizeBytes: Int64
    let compressedSha256: String
    let uncompressedSha256: String
    let builtAt: String
    let rootfsHash: String?
    let imageReleaseTag: String?
}

enum ImagePhase: Equatable {
    case notInstalled
    case checkingStorage
    case downloading(progress: Double, speedMBps: Double, etaSeconds: Int)
    case verifyingArchive(progress: Double)
    case decompressing(progress: Double, etaSeconds: Int)
    case verifyingDisk(progress: Double)
    case ready(version: String)
    case failed(String)
}

private struct GitHubReleaseRecord: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let draft: Bool
    let assets: [Asset]
}

@MainActor
final class ImageManager: NSObject, ObservableObject {
    static let minimumFreeStorageBytes: Int64 = 3 * 1024 * 1024 * 1024 // 3.0 GiB

    @Published private(set) var phase: ImagePhase = .notInstalled
    @Published private(set) var verifiedManifest: ReleaseManifest?

    private var downloadTask: URLSessionDownloadTask?
    private var downloadStartTime: Date = .now
    private lazy var session: URLSession = {
        let id = (Bundle.main.bundleIdentifier ?? "dev.archos.ios") + ".image-download"
        let config = URLSessionConfiguration.background(withIdentifier: id)
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    var vmDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("VMs", isDirectory: true)
    }

    var stagingDirectoryURL: URL {
        vmDirectoryURL.appendingPathComponent("staging", isDirectory: true)
    }

    var diskImageURL: URL {
        vmDirectoryURL.appendingPathComponent("ArchOS-ARM64.qcow2")
    }

    var manifestURL: URL {
        vmDirectoryURL.appendingPathComponent("verified-manifest.json")
    }

    var resumeDataURL: URL {
        vmDirectoryURL.appendingPathComponent(".download.resume")
    }

    var resumeShaURL: URL {
        vmDirectoryURL.appendingPathComponent(".download.resume.sha256")
    }

    override init() {
        super.init()
        ensureSandboxLayout()
        loadVerifiedState()
    }

    func ensureSandboxLayout() {
        let fm = FileManager.default
        try? fm.createDirectory(at: vmDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: stagingDirectoryURL, withIntermediateDirectories: true)
        excludeFromBackup(vmDirectoryURL)
    }

    func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    func loadVerifiedState() {
        guard FileManager.default.fileExists(atPath: diskImageURL.path),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(ReleaseManifest.self, from: data) else {
            phase = .notInstalled
            return
        }
        verifiedManifest = manifest
        phase = .ready(version: manifest.version)
    }

    func availableStorageBytes() -> Int64 {
        let values = try? vmDirectoryURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    func startInstall(source: ReleaseSourceConfig) async {
        phase = .checkingStorage
        ensureSandboxLayout()

        let freeBytes = availableStorageBytes()
        if freeBytes < Self.minimumFreeStorageBytes {
            let freeGB = Double(freeBytes) / 1_073_741_824.0
            phase = .failed(String(format: "Low storage: %.2f GB free, requires at least 3.00 GB.", freeGB))
            return
        }

        // 1. Try ordered direct release pairs (custom, archglass-image-latest, latest)
        for pair in source.candidateAssetPairs {
            if let manifest = await fetchValidManifest(from: pair.manifest) {
                beginDownload(manifest: manifest, imageRemoteURL: pair.image, freeBytes: freeBytes)
                return
            }
        }

        // 2. Fallback: scan recent non-draft GitHub releases for the newest cached image release
        if let apiURL = source.releasesAPIURL,
           let discovered = await discoverLatestCachedImageRelease(apiURL: apiURL),
           let manifest = await fetchValidManifest(from: discovered.manifest) {
            beginDownload(manifest: manifest, imageRemoteURL: discovered.image, freeBytes: freeBytes)
            return
        }

        phase = .failed("Could not locate a published ArchGlass image release. Check your connection and retry.")
    }

    func startInstall(manifestRemoteURL: URL, imageRemoteURL: URL) async {
        phase = .checkingStorage
        ensureSandboxLayout()

        let freeBytes = availableStorageBytes()
        if freeBytes < Self.minimumFreeStorageBytes {
            let freeGB = Double(freeBytes) / 1_073_741_824.0
            phase = .failed(String(format: "Low storage: %.2f GB free, requires at least 3.00 GB.", freeGB))
            return
        }

        guard let manifest = await fetchValidManifest(from: manifestRemoteURL) else {
            phase = .failed("Failed to fetch release manifest.")
            return
        }
        beginDownload(manifest: manifest, imageRemoteURL: imageRemoteURL, freeBytes: freeBytes)
    }

    private func fetchValidManifest(from url: URL) async -> ReleaseManifest? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            let manifest = try JSONDecoder().decode(ReleaseManifest.self, from: data)
            guard manifest.imageFile == ReleaseSourceConfig.imageAssetFilename else { return nil }
            return manifest
        } catch {
            return nil
        }
    }

    private func discoverLatestCachedImageRelease(apiURL: URL) async -> (manifest: URL, image: URL)? {
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            let releases = try JSONDecoder().decode([GitHubReleaseRecord].self, from: data)
            for release in releases where !release.draft {
                guard let mAsset = release.assets.first(where: { $0.name == ReleaseSourceConfig.manifestAssetFilename }),
                      let imgAsset = release.assets.first(where: { $0.name == ReleaseSourceConfig.imageAssetFilename }),
                      let mURL = URL(string: mAsset.browserDownloadURL),
                      let imgURL = URL(string: imgAsset.browserDownloadURL),
                      mURL.scheme?.lowercased() == "https",
                      imgURL.scheme?.lowercased() == "https" else {
                    continue
                }
                return (manifest: mURL, image: imgURL)
            }
            return nil
        } catch {
            return nil
        }
    }

    private func beginDownload(manifest: ReleaseManifest, imageRemoteURL: URL, freeBytes: Int64) {
        let required = manifest.compressedSizeBytes + manifest.uncompressedSizeBytes + (512 * 1024 * 1024)
        if freeBytes < required {
            let reqGB = Double(required) / 1_073_741_824.0
            phase = .failed(String(format: "Need %.2f GB free to extract ArchOS image.", reqGB))
            return
        }

        // Discard stale resume data if the target archive SHA-256 changed
        let savedSha = (try? String(contentsOf: resumeShaURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if savedSha?.lowercased() != manifest.compressedSha256.lowercased() {
            try? FileManager.default.removeItem(at: resumeDataURL)
            try? FileManager.default.removeItem(at: resumeShaURL)
        }

        verifiedManifest = manifest
        downloadStartTime = .now

        if let resumeData = try? Data(contentsOf: resumeDataURL) {
            downloadTask = session.downloadTask(withResumeData: resumeData)
        } else {
            downloadTask = session.downloadTask(with: imageRemoteURL)
        }
        downloadTask?.resume()
        phase = .downloading(progress: 0, speedMBps: 0, etaSeconds: 0)
    }

    func verifyImageBeforeBoot() async -> Bool {
        // Full SHA-256 verification runs once at install time before verified-manifest.json is written.
        // Because Linux writes to the qcow2 disk after first boot, re-hashing on subsequent boots
        // would always mismatch; verify manifest presence and non-empty qcow2 file instead.
        guard verifiedManifest != nil,
              FileManager.default.fileExists(atPath: diskImageURL.path),
              let size = try? diskImageURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 1_048_576 else {
            return false
        }
        return true
    }

    nonisolated static func sha256(of fileURL: URL, onProgress: (Double) -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let total = Int64((try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var hasher = SHA256()
        var readBytes: Int64 = 0
        let chunkSize = 4 * 1024 * 1024

        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            readBytes += Int64(chunk.count)
            if total > 0 {
                onProgress(Double(readBytes) / Double(total))
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func decompressXZ(from sourceURL: URL, to destURL: URL, onProgress: (Double, Int) -> Void) throws {
        let inHandle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? inHandle.close() }
        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: destURL)
        defer { try? outHandle.close() }

        let totalSize = max(1, Int64((try sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 1))
        let bufferSize = 1 * 1024 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { dstBuffer.deallocate() }

        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        dummy.pointee = 0
        defer { dummy.deallocate() }
        let dummyPtr = UnsafePointer(dummy)
        var stream = compression_stream(dst_ptr: dstBuffer, dst_size: bufferSize, src_ptr: dummyPtr, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw NSError(domain: "ArchOS.Compression", code: 1, userInfo: [NSLocalizedDescriptionKey: "LZMA decoder init failed"])
        }
        defer { compression_stream_destroy(&stream) }

        var totalRead: Int64 = 0
        let start = Date()

        while true {
            let chunk = try inHandle.read(upToCount: bufferSize) ?? Data()
            let isEOF = chunk.isEmpty
            totalRead += Int64(chunk.count)
            let flags = isEOF ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0

            let done: Bool = try chunk.withUnsafeBytes { rawBuf in
                stream.src_ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress ?? dummyPtr
                stream.src_size = chunk.count

                while true {
                    stream.dst_ptr = dstBuffer
                    stream.dst_size = bufferSize
                    let status = compression_stream_process(&stream, flags)
                    let produced = bufferSize - stream.dst_size
                    if produced > 0 {
                        try outHandle.write(contentsOf: Data(bytesNoCopy: dstBuffer, count: produced, deallocator: .none))
                    }
                    switch status {
                    case COMPRESSION_STATUS_OK:
                        if stream.src_size == 0 && !isEOF { return false }
                    case COMPRESSION_STATUS_END:
                        return true
                    default:
                        throw NSError(domain: "ArchOS.Compression", code: 2, userInfo: [NSLocalizedDescriptionKey: "Corrupted .xz archive"])
                    }
                }
            }

            let elapsed = max(0.1, Date().timeIntervalSince(start))
            let fraction = min(1.0, Double(totalRead) / Double(totalSize))
            let speed = Double(totalRead) / elapsed
            let eta = speed > 0 ? Int(Double(totalSize - totalRead) / speed) : 0
            onProgress(fraction, eta)
            if done { break }
        }
    }
}

extension ImageManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in
            let elapsed = max(0.1, Date().timeIntervalSince(self.downloadStartTime))
            let bps = Double(totalBytesWritten) / elapsed
            let mbps = bps / 1_048_576.0
            let eta = bps > 0 ? Int(Double(totalBytesExpectedToWrite - totalBytesWritten) / bps) : 0
            self.phase = .downloading(progress: progress, speedMBps: mbps, etaSeconds: eta)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempArchive = FileManager.default.temporaryDirectory.appendingPathComponent("ArchOS-ARM64.qcow2.xz")
        try? FileManager.default.removeItem(at: tempArchive)
        do {
            try FileManager.default.moveItem(at: location, to: tempArchive)
        } catch {
            Task { @MainActor in self.phase = .failed("Could not stage downloaded archive.") }
            return
        }

        Task { @MainActor in
            guard let manifest = self.verifiedManifest else {
                self.phase = .failed("Missing release manifest.")
                return
            }
            let partURL = self.stagingDirectoryURL.appendingPathComponent("ArchOS-ARM64.qcow2.part")
            try? FileManager.default.removeItem(at: partURL)

            do {
                self.phase = .verifyingArchive(progress: 0)
                let xzSha = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256(of: tempArchive) { p in
                        Task { @MainActor in self.phase = .verifyingArchive(progress: p) }
                    }
                }.value

                guard xzSha.lowercased() == manifest.compressedSha256.lowercased() else {
                    try? FileManager.default.removeItem(at: tempArchive)
                    self.phase = .failed("Archive SHA-256 mismatch. Download deleted for safety.")
                    return
                }

                self.phase = .decompressing(progress: 0, etaSeconds: 0)
                try await Task.detached(priority: .userInitiated) {
                    try Self.decompressXZ(from: tempArchive, to: partURL) { p, eta in
                        Task { @MainActor in self.phase = .decompressing(progress: p, etaSeconds: eta) }
                    }
                }.value
                try? FileManager.default.removeItem(at: tempArchive)

                self.phase = .verifyingDisk(progress: 0)
                let rawSha = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256(of: partURL) { p in
                        Task { @MainActor in self.phase = .verifyingDisk(progress: p) }
                    }
                }.value

                guard rawSha.lowercased() == manifest.uncompressedSha256.lowercased() else {
                    try? FileManager.default.removeItem(at: partURL)
                    self.phase = .failed("Extracted disk SHA-256 mismatch. Corrupted image removed.")
                    return
                }

                try? FileManager.default.removeItem(at: self.diskImageURL)
                try FileManager.default.moveItem(at: partURL, to: self.diskImageURL)
                self.excludeFromBackup(self.diskImageURL)

                let manifestData = try JSONEncoder().encode(manifest)
                try manifestData.write(to: self.manifestURL, options: .atomic)
                self.excludeFromBackup(self.manifestURL)
                try? FileManager.default.removeItem(at: self.resumeDataURL)
                try? FileManager.default.removeItem(at: self.resumeShaURL)
                self.phase = .ready(version: manifest.version)
            } catch {
                try? FileManager.default.removeItem(at: tempArchive)
                try? FileManager.default.removeItem(at: partURL)
                self.phase = .failed("Install error: \(error.localizedDescription)")
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError? else { return }
        let resume = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            if let resume {
                try? resume.write(to: self.resumeDataURL, options: .atomic)
                if let sha = self.verifiedManifest?.compressedSha256 {
                    try? sha.write(to: self.resumeShaURL, atomically: true, encoding: .utf8)
                }
                self.phase = .failed("Download paused: \(error.localizedDescription)")
            } else {
                self.phase = .failed("Download failed: \(error.localizedDescription)")
            }
        }
    }
}
