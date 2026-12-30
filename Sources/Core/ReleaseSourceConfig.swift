// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

struct ReleaseSourceConfig: Codable, Equatable {
    static let defaultImageReleaseTag = "archglass-image-latest"
    static let imageAssetFilename = "ArchOS-ARM64.qcow2.xz"
    static let manifestAssetFilename = "manifest.json"

    var ownerRepo: String
    var tag: String
    var imageTag: String
    var customManifestURL: String?

    init(
        ownerRepo: String,
        tag: String = "latest",
        imageTag: String = ReleaseSourceConfig.defaultImageReleaseTag,
        customManifestURL: String? = nil
    ) {
        self.ownerRepo = ownerRepo
        self.tag = tag
        self.imageTag = imageTag
        self.customManifestURL = customManifestURL
    }

    enum CodingKeys: String, CodingKey {
        case ownerRepo
        case tag
        case imageTag
        case customManifestURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ownerRepo = try container.decode(String.self, forKey: .ownerRepo)
        tag = try container.decodeIfPresent(String.self, forKey: .tag) ?? "latest"
        imageTag = try container.decodeIfPresent(String.self, forKey: .imageTag) ?? Self.defaultImageReleaseTag
        customManifestURL = try container.decodeIfPresent(String.self, forKey: .customManifestURL)
    }

    static func defaultFromBundle() -> ReleaseSourceConfig {
        let injected = (Bundle.main.object(forInfoDictionaryKey: "ArchOSReleaseRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let injectedImageTag = (Bundle.main.object(forInfoDictionaryKey: "ArchOSImageReleaseTag") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedImageTag = injectedImageTag.isEmpty ? Self.defaultImageReleaseTag : injectedImageTag
        return ReleaseSourceConfig(ownerRepo: injected, tag: "latest", imageTag: resolvedImageTag, customManifestURL: nil)
    }

    var isValidOwnerRepo: Bool {
        ownerRepo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
            && !ownerRepo.contains("..")
    }

    private func assetURL(tag targetTag: String, filename: String) -> URL? {
        guard isValidOwnerRepo else { return nil }
        let path = targetTag == "latest"
            ? "releases/latest/download/\(filename)"
            : "releases/download/\(targetTag)/\(filename)"
        return URL(string: "https://github.com/\(ownerRepo)/\(path)")
    }

    /// Ordered candidate (manifest, image) URL pairs for cached-image reuse:
    /// 1) Custom manifest URL (if configured)
    /// 2) Dedicated rolling image release tag (`archglass-image-latest`)
    /// 3) Primary app release tag (`latest` or explicit tag)
    var candidateAssetPairs: [(manifest: URL, image: URL)] {
        var pairs: [(manifest: URL, image: URL)] = []

        if let custom = customManifestURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           let mURL = URL(string: custom),
           mURL.scheme?.lowercased() == "https",
           let imgURL = assetURL(tag: imageTag, filename: Self.imageAssetFilename)
            ?? assetURL(tag: tag, filename: Self.imageAssetFilename) {
            pairs.append((manifest: mURL, image: imgURL))
        }

        if let mURL = assetURL(tag: imageTag, filename: Self.manifestAssetFilename),
           let imgURL = assetURL(tag: imageTag, filename: Self.imageAssetFilename) {
            pairs.append((manifest: mURL, image: imgURL))
        }

        if tag != imageTag,
           let mURL = assetURL(tag: tag, filename: Self.manifestAssetFilename),
           let imgURL = assetURL(tag: tag, filename: Self.imageAssetFilename) {
            pairs.append((manifest: mURL, image: imgURL))
        }

        return pairs
    }

    var releasesAPIURL: URL? {
        guard isValidOwnerRepo else { return nil }
        return URL(string: "https://api.github.com/repos/\(ownerRepo)/releases?per_page=15")
    }

    var latestManifestURL: URL? {
        candidateAssetPairs.first?.manifest
    }

    var latestImageURL: URL? {
        candidateAssetPairs.first?.image
    }
}
