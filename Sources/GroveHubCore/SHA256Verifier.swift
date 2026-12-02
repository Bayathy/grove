import CryptoKit
import Foundation

public enum ChecksumError: Error, Equatable, Sendable {
    case invalidChecksumFormat
    case mismatch(expected: String, actual: String)
    case fileReadFailed
}

/// ダウンロードした `.pkg` を `.sha256`（`shasum -a 256` 形式）と突き合わせて改ざん・破損を検出する。
public enum SHA256Verifier {
    /// `.sha256` テキスト（`<64 桁 hex>  Grove-0.3.0.pkg` またはハッシュ単体）から小文字の 64 桁 hex を取り出す。
    public static func parseExpectedDigest(from checksumText: String) -> String? {
        for rawLine in checksumText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let token = line.split(whereSeparator: \.isWhitespace).first else { return nil }
            let digest = token.lowercased()
            guard digest.count == 64, digest.allSatisfy(isLowercaseHexDigit) else {
                return nil
            }
            return digest
        }
        return nil
    }

    public static func hexDigest(of data: Data) -> String {
        format(SHA256.hash(data: data))
    }

    /// 大きな `.pkg` でもメモリを圧迫しないよう、64 KiB 単位でストリーミング計算する。
    public static func hexDigest(ofFileAt url: URL) throws -> String {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ChecksumError.fileReadFailed
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 64 * 1024)
            } catch {
                throw ChecksumError.fileReadFailed
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return format(hasher.finalize())
    }

    @discardableResult
    public static func verify(data: Data, checksumText: String) throws -> String {
        guard let expected = parseExpectedDigest(from: checksumText) else {
            throw ChecksumError.invalidChecksumFormat
        }
        let actual = hexDigest(of: data)
        guard actual == expected else {
            throw ChecksumError.mismatch(expected: expected, actual: actual)
        }
        return actual
    }

    @discardableResult
    public static func verify(fileAt url: URL, checksumText: String) throws -> String {
        guard let expected = parseExpectedDigest(from: checksumText) else {
            throw ChecksumError.invalidChecksumFormat
        }
        let actual = try hexDigest(ofFileAt: url)
        guard actual == expected else {
            throw ChecksumError.mismatch(expected: expected, actual: actual)
        }
        return actual
    }

    private static func format(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func isLowercaseHexDigit(_ character: Character) -> Bool {
        switch character {
        case "0"..."9", "a"..."f": true
        default: false
        }
    }
}
