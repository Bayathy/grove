import Foundation

/// GitHub Release に添付された配布ファイル 1 件。
public struct ReleaseAsset: Equatable, Sendable {
    public let name: String
    public let downloadURL: URL
    public let size: Int?

    public init(name: String, downloadURL: URL, size: Int? = nil) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
    }
}

/// GitHub Releases API から抽出した Grove のリリース情報。
public struct ReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: SemanticVersion
    /// `tag_name` から先頭の `v` / `V` を剥がした文字列（`Grove-<ver>.pkg` の `<ver>` と一致する）。
    public let versionString: String
    public let pkgAsset: ReleaseAsset
    public let sha256Asset: ReleaseAsset
    public let releaseNotes: String?
    public let htmlURL: URL?
    public let isPrerelease: Bool

    public init(
        tagName: String,
        version: SemanticVersion,
        versionString: String,
        pkgAsset: ReleaseAsset,
        sha256Asset: ReleaseAsset,
        releaseNotes: String? = nil,
        htmlURL: URL? = nil,
        isPrerelease: Bool = false
    ) {
        self.tagName = tagName
        self.version = version
        self.versionString = versionString
        self.pkgAsset = pkgAsset
        self.sha256Asset = sha256Asset
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.isPrerelease = isPrerelease
    }
}

public enum ReleaseParseError: Error, Equatable, Sendable {
    case invalidJSON
    case invalidVersion(String)
    case missingPackageAsset(expectedName: String)
    case missingChecksumAsset(expectedName: String)
    case invalidAssetURL(String)
}

/// GitHub Releases API（`/repos/Bayathy/grove/releases/latest`）の応答から
/// バージョンと `Grove-<ver>.pkg`・`.sha256` アセットを取り出す。
public enum ReleaseParser {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/Bayathy/grove/releases/latest")!

    private struct RawRelease: Decodable {
        struct RawAsset: Decodable {
            let name: String
            let browserDownloadURL: String
            let size: Int?

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
                case size
            }
        }

        let tagName: String
        let body: String?
        let htmlURL: String?
        let prerelease: Bool?
        let assets: [RawAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case body
            case htmlURL = "html_url"
            case prerelease
            case assets
        }
    }

    public static func parse(json: String) throws -> ReleaseInfo {
        try parse(data: Data(json.utf8))
    }

    public static func parse(data: Data) throws -> ReleaseInfo {
        let raw: RawRelease
        do {
            raw = try JSONDecoder().decode(RawRelease.self, from: data)
        } catch {
            throw ReleaseParseError.invalidJSON
        }

        let versionString = SemanticVersion.stripLeadingV(raw.tagName)
        guard let version = SemanticVersion(parsing: raw.tagName) else {
            throw ReleaseParseError.invalidVersion(raw.tagName)
        }

        let expectedPkgName = "Grove-\(versionString).pkg"
        guard let rawPkg = raw.assets.first(where: { $0.name == expectedPkgName }) else {
            throw ReleaseParseError.missingPackageAsset(expectedName: expectedPkgName)
        }

        // release.yml は `Grove-<ver>.pkg.sha256` を公開する。将来 `Grove-<ver>.sha256` になっても拾えるようフォールバックする
        let expectedChecksumName = "\(expectedPkgName).sha256"
        let alternateChecksumName = "Grove-\(versionString).sha256"
        guard let rawChecksum = raw.assets.first(where: { $0.name == expectedChecksumName })
            ?? raw.assets.first(where: { $0.name == alternateChecksumName }) else {
            throw ReleaseParseError.missingChecksumAsset(expectedName: expectedChecksumName)
        }

        let pkgAsset = try makeAsset(rawPkg)
        let sha256Asset = try makeAsset(rawChecksum)
        let htmlURL = raw.htmlURL.flatMap(URL.init(string:))

        return ReleaseInfo(
            tagName: raw.tagName,
            version: version,
            versionString: versionString,
            pkgAsset: pkgAsset,
            sha256Asset: sha256Asset,
            releaseNotes: raw.body,
            htmlURL: htmlURL,
            isPrerelease: raw.prerelease ?? version.isPrerelease
        )
    }

    /// 取得したリリースが現在のバージョンより新しいかを判定する。
    public static func isNewer(_ release: ReleaseInfo, than currentVersionString: String) -> Bool {
        guard let current = SemanticVersion(parsing: currentVersionString) else { return false }
        return release.version > current
    }

    private static func makeAsset(_ raw: RawRelease.RawAsset) throws -> ReleaseAsset {
        guard let url = URL(string: raw.browserDownloadURL),
              url.scheme?.lowercased() == "https",
              url.host != nil else {
            throw ReleaseParseError.invalidAssetURL(raw.browserDownloadURL)
        }
        return ReleaseAsset(name: raw.name, downloadURL: url, size: raw.size)
    }
}
