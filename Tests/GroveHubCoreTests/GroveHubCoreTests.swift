import Foundation
import GroveHubCore
import Testing

@Suite struct GroveHubCoreTests {
    // MARK: - SemanticVersion

    @Test func parsesVersionsWithOrWithoutLeadingV() throws {
        let a = try #require(SemanticVersion(parsing: "v0.3.0"))
        let b = try #require(SemanticVersion(parsing: "0.3.0"))
        let c = try #require(SemanticVersion(parsing: "V0.3.0"))
        #expect(a == b)
        #expect(b == c)
        #expect(a.description == "0.3.0")
        #expect(!a.isPrerelease)

        let pre = try #require(SemanticVersion(parsing: "v0.3.0-rc.1"))
        #expect(pre.isPrerelease)
        #expect(pre.description == "0.3.0-rc.1")

        let withBuild = try #require(SemanticVersion(parsing: "0.3.0+build.42"))
        #expect(withBuild == b)
    }

    @Test func rejectsMalformedVersions() {
        #expect(SemanticVersion(parsing: "") == nil)
        #expect(SemanticVersion(parsing: "v") == nil)
        #expect(SemanticVersion(parsing: "vv0.1.0") == nil)
        #expect(SemanticVersion(parsing: "0..1") == nil)
        #expect(SemanticVersion(parsing: "0.1.0-") == nil)
        #expect(SemanticVersion(parsing: "0.1.0-rc..1") == nil)
        #expect(SemanticVersion(parsing: "abc") == nil)
    }

    @Test func comparesDottedNumbersAndPrereleases() throws {
        let ordered = [
            "0.2.0",
            "0.2.1-alpha",
            "0.2.1-alpha.1",
            "0.2.1-alpha.beta",
            "0.2.1-beta",
            "0.2.1-beta.2",
            "0.2.1-beta.11",
            "0.2.1-rc.1",
            "0.2.1-rc.2",
            "0.2.1-rc.10",
            "0.2.1",
            "0.10.0",
            "1.0.0-rc.1",
            "1.0.0",
        ]
        let parsed = try ordered.map { try #require(SemanticVersion(parsing: $0)) }
        for i in 0..<(parsed.count - 1) {
            #expect(parsed[i] < parsed[i + 1], "\(parsed[i]) should be < \(parsed[i + 1])")
            #expect(!(parsed[i + 1] < parsed[i]))
        }

        // 桁数が違っても末尾 0 補完で比較し、同値性も一致させる
        let short = try #require(SemanticVersion(parsing: "0.2"))
        let long = try #require(SemanticVersion(parsing: "0.2.0"))
        #expect(short == long)
        #expect(!(short < long))
        #expect(!(long < short))
    }

    @Test func autoCheckRespectsOneHourInterval() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(UpdateSchedule.shouldAutoCheck(lastCheckedAt: nil, now: base))
        #expect(!UpdateSchedule.shouldAutoCheck(lastCheckedAt: base, now: base.addingTimeInterval(3599)))
        #expect(UpdateSchedule.shouldAutoCheck(lastCheckedAt: base, now: base.addingTimeInterval(3600)))
        #expect(UpdateSchedule.shouldAutoCheck(lastCheckedAt: base, now: base.addingTimeInterval(7200)))
    }

    // MARK: - ReleaseParser

    @Test func parsesLatestReleaseAndPicksPkgAndSha256Assets() throws {
        let json = """
        {
          "tag_name": "v0.3.0",
          "name": "Grove v0.3.0",
          "html_url": "https://github.com/Bayathy/grove/releases/tag/v0.3.0",
          "prerelease": false,
          "body": "## 変更点\\n\\n- Grove ダッシュボードを追加",
          "assets": [
            {
              "name": "README.txt",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0/README.txt",
              "size": 120
            },
            {
              "name": "Grove-0.3.0.pkg",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg",
              "size": 8421000
            },
            {
              "name": "Grove-0.3.0.pkg.sha256",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg.sha256",
              "size": 82
            }
          ]
        }
        """

        let info = try ReleaseParser.parse(json: json)
        #expect(info.tagName == "v0.3.0")
        #expect(info.versionString == "0.3.0")
        #expect(info.version == SemanticVersion(parsing: "0.3.0"))
        #expect(info.pkgAsset.name == "Grove-0.3.0.pkg")
        #expect(info.pkgAsset.downloadURL.absoluteString == "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg")
        #expect(info.pkgAsset.size == 8_421_000)
        #expect(info.sha256Asset.name == "Grove-0.3.0.pkg.sha256")
        #expect(info.sha256Asset.downloadURL.absoluteString == "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg.sha256")
        #expect(!info.isPrerelease)

        #expect(ReleaseParser.isNewer(info, than: "0.2.0"))
        #expect(ReleaseParser.isNewer(info, than: "0.3.0-rc.1"))
        #expect(!ReleaseParser.isNewer(info, than: "0.3.0"))
        #expect(!ReleaseParser.isNewer(info, than: "0.4.0"))
    }

    @Test func acceptsAlternateSha256AssetNameAndPrereleaseTag() throws {
        let json = """
        {
          "tag_name": "v0.3.0-rc.1",
          "prerelease": true,
          "assets": [
            {
              "name": "Grove-0.3.0-rc.1.pkg",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0-rc.1/Grove-0.3.0-rc.1.pkg"
            },
            {
              "name": "Grove-0.3.0-rc.1.sha256",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0-rc.1/Grove-0.3.0-rc.1.sha256"
            }
          ]
        }
        """

        let info = try ReleaseParser.parse(json: json)
        #expect(info.versionString == "0.3.0-rc.1")
        #expect(info.isPrerelease)
        #expect(info.sha256Asset.name == "Grove-0.3.0-rc.1.sha256")
        #expect(ReleaseParser.isNewer(info, than: "0.2.0"))
        #expect(!ReleaseParser.isNewer(info, than: "0.3.0"))
    }

    @Test func reportsMissingAssetsOrInvalidReleaseJSON() {
        let missingPkg = """
        {
          "tag_name": "v0.3.0",
          "assets": [
            {
              "name": "Grove-0.3.0.pkg.sha256",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg.sha256"
            }
          ]
        }
        """
        #expect(throws: ReleaseParseError.missingPackageAsset(expectedName: "Grove-0.3.0.pkg")) {
            try ReleaseParser.parse(json: missingPkg)
        }

        let missingSha = """
        {
          "tag_name": "v0.3.0",
          "assets": [
            {
              "name": "Grove-0.3.0.pkg",
              "browser_download_url": "https://github.com/Bayathy/grove/releases/download/v0.3.0/Grove-0.3.0.pkg"
            }
          ]
        }
        """
        #expect(throws: ReleaseParseError.missingChecksumAsset(expectedName: "Grove-0.3.0.pkg.sha256")) {
            try ReleaseParser.parse(json: missingSha)
        }

        let insecureURL = """
        {
          "tag_name": "v0.3.0",
          "assets": [
            {
              "name": "Grove-0.3.0.pkg",
              "browser_download_url": "http://example.com/Grove-0.3.0.pkg"
            },
            {
              "name": "Grove-0.3.0.pkg.sha256",
              "browser_download_url": "https://example.com/Grove-0.3.0.pkg.sha256"
            }
          ]
        }
        """
        #expect(throws: ReleaseParseError.invalidAssetURL("http://example.com/Grove-0.3.0.pkg")) {
            try ReleaseParser.parse(json: insecureURL)
        }

        #expect(throws: ReleaseParseError.invalidJSON) {
            try ReleaseParser.parse(json: "{not valid json")
        }
    }

    // MARK: - SHA256Verifier

    @Test func verifiesSHA256OkAndMismatchForDataAndFiles() throws {
        let payload = Data("grove-installer-payload".utf8)
        let digest = SHA256Verifier.hexDigest(of: payload)
        #expect(digest.count == 64)

        // shasum -a 256 形式（空白 2 つ＋ファイル名）と大文字表記のどちらも通る
        let shasumText = "\(digest)  Grove-0.3.0.pkg\n"
        let upperText = "\(digest.uppercased()) *Grove-0.3.0.pkg\n"
        #expect(try SHA256Verifier.verify(data: payload, checksumText: shasumText) == digest)
        #expect(try SHA256Verifier.verify(data: payload, checksumText: upperText) == digest)
        #expect(try SHA256Verifier.verify(data: payload, checksumText: digest) == digest)

        // 一致しないハッシュは mismatch を投げる
        let wrongDigest = String(repeating: "0", count: 64)
        #expect(throws: ChecksumError.mismatch(expected: wrongDigest, actual: digest)) {
            try SHA256Verifier.verify(data: payload, checksumText: "\(wrongDigest)  Grove-0.3.0.pkg\n")
        }

        // 壊れたチェックサム書式は invalidChecksumFormat を投げる
        #expect(throws: ChecksumError.invalidChecksumFormat) {
            try SHA256Verifier.verify(data: payload, checksumText: "not-a-sha256  Grove-0.3.0.pkg\n")
        }
        #expect(throws: ChecksumError.invalidChecksumFormat) {
            try SHA256Verifier.verify(data: payload, checksumText: "   \n")
        }

        // ファイルのストリーミング検証も一致・不一致の両方を確かめる
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("grove-sha256-test-\(UUID().uuidString).pkg")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try payload.write(to: tempURL)

        #expect(try SHA256Verifier.verify(fileAt: tempURL, checksumText: shasumText) == digest)
        #expect(throws: ChecksumError.mismatch(expected: wrongDigest, actual: digest)) {
            try SHA256Verifier.verify(fileAt: tempURL, checksumText: wrongDigest)
        }
    }
}
