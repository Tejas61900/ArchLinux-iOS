// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

struct ReleaseSourceConfig: Codable, Equatable {
    var ownerRepo: String
    var tag: String
    var customManifestURL: String?

    static func defaultFromBundle() -> ReleaseSourceConfig {
        let injected = (Bundle.main.object(forInfoDictionaryKey: "ArchOSReleaseRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ReleaseSourceConfig(ownerRepo: injected, tag: "latest", customManifestURL: nil)
    }

    var isValidOwnerRepo: Bool {
        ownerRepo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
            && !ownerRepo.contains("..")
    }

    var latestManifestURL: URL? {
        if let custom = customManifestURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           let url = URL(string: custom),
           url.scheme?.lowercased() == "https" {
            return url
        }
        guard isValidOwnerRepo else { return nil }
        let path = tag == "latest"
            ? "releases/latest/download/manifest.json"
            : "releases/download/\(tag)/manifest.json"
        return URL(string: "https://github.com/\(ownerRepo)/\(path)")
    }

    var latestImageURL: URL? {
        guard isValidOwnerRepo else { return nil }
        let path = tag == "latest"
            ? "releases/latest/download/ArchOS-ARM64.qcow2.xz"
            : "releases/download/\(tag)/ArchOS-ARM64.qcow2.xz"
        return URL(string: "https://github.com/\(ownerRepo)/\(path)")
    }
}
