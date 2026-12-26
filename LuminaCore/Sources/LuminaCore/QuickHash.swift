import CryptoKit
import Foundation

/// Cross-platform 128 KiB fast partial fingerprint (`quick_hash`) matching Lumina Rust `hash_file_quick_sha256`:
/// `hex_lower(SHA-256(u64_le(file_size) || file[0..<min(65536, size)] || tail_remaining_min_65536))`
public enum LuminaQuickHash {
    public static let chunkBytes: UInt64 = 65_536

    public static func compute(fileURL: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }

        let size = try fh.seekToEnd()
        var hasher = SHA256()
        var leSize = size.littleEndian
        withUnsafeBytes(of: &leSize) { hasher.update(bufferPointer: $0) }

        try fh.seek(toOffset: 0)
        let headLen = Int(min(size, chunkBytes))
        if headLen > 0, let head = try fh.read(upToCount: headLen) {
            hasher.update(data: head)
        }

        if size > chunkBytes {
            let tailLen = Int(min(size - chunkBytes, chunkBytes))
            try fh.seek(toOffset: size - UInt64(tailLen))
            if let tail = try fh.read(upToCount: tailLen) {
                hasher.update(data: tail)
            }
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func compute(data: Data) -> String {
        let size = UInt64(data.count)
        var hasher = SHA256()
        var leSize = size.littleEndian
        withUnsafeBytes(of: &leSize) { hasher.update(bufferPointer: $0) }

        let headLen = Int(min(size, chunkBytes))
        if headLen > 0 {
            hasher.update(data: data.prefix(headLen))
        }

        if size > chunkBytes {
            let tailLen = Int(min(size - chunkBytes, chunkBytes))
            hasher.update(data: data.suffix(tailLen))
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
