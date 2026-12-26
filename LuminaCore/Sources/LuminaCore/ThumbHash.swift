import CoreGraphics
import Foundation

public struct ThumbHashRGBA: Sendable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]
}

/// Pure Swift zero-dependency ThumbHash decoder compatible with Lumina's Rust `thumbhash` crate.
public enum ThumbHashDecoder {
    public static func decodeRGBA(base64: String) -> ThumbHashRGBA? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return decodeRGBA(data: data)
    }

    public static func decodeRGBA(data: Data) -> ThumbHashRGBA? {
        let hash = [UInt8](data)
        guard hash.count >= 5 else { return nil }

        let header24 = UInt32(hash[0]) | (UInt32(hash[1]) << 8) | (UInt32(hash[2]) << 16)
        let header16 = UInt16(hash[3]) | (UInt16(hash[4]) << 8)

        let lDC = Float(header24 & 63) / 63.0
        let pDC = Float((header24 >> 6) & 63) / 31.5 - 1.0
        let qDC = Float((header24 >> 12) & 63) / 31.5 - 1.0
        let lScale = Float((header24 >> 18) & 31) / 31.0
        let hasAlpha = (header24 >> 23) != 0
        let pScale = Float((header16 >> 3) & 63) / 63.0
        let qScale = Float((header16 >> 9) & 63) / 63.0
        let isLandscape = (header16 >> 15) != 0

        let lx = max(3, isLandscape ? (hasAlpha ? 5 : 7) : Int(header16 & 7))
        let ly = max(3, isLandscape ? Int(header16 & 7) : (hasAlpha ? 5 : 7))

        if hasAlpha && hash.count < 6 { return nil }
        let aDC: Float = hasAlpha ? Float(hash[5] & 15) / 15.0 : 1.0
        let aScale: Float = hasAlpha ? Float(hash[5] >> 4) / 15.0 : 0.0

        let acStart = hasAlpha ? 6 : 5
        var acIndex = 0

        func decodeChannel(nx: Int, ny: Int, scale: Float) -> [Float] {
            var ac: [Float] = []
            for cy in 0..<ny {
                var cx = cy > 0 ? 0 : 1
                while cx * ny < nx * (ny - cy) {
                    let byteIdx = acStart + (acIndex >> 1)
                    let nibble: UInt8
                    if byteIdx < hash.count {
                        nibble = (hash[byteIdx] >> ((acIndex & 1) << 2)) & 15
                    } else {
                        nibble = 8
                    }
                    ac.append((Float(nibble) / 7.5 - 1.0) * scale)
                    acIndex += 1
                    cx += 1
                }
            }
            return ac
        }

        let lAC = decodeChannel(nx: lx, ny: ly, scale: lScale)
        let pAC = decodeChannel(nx: 3, ny: 3, scale: pScale * 1.25)
        let qAC = decodeChannel(nx: 3, ny: 3, scale: qScale * 1.25)
        let aAC = hasAlpha ? decodeChannel(nx: 5, ny: 5, scale: aScale) : []

        let ratio = approxAspectRatio(hash: hash)
        let w = max(1, Int((ratio > 1 ? 32.0 : 32.0 * ratio).rounded()))
        let h = max(1, Int((ratio > 1 ? 32.0 / ratio : 32.0).rounded()))

        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let maxX = max(lx, hasAlpha ? 5 : 3)
        let maxY = max(ly, hasAlpha ? 5 : 3)
        var fx = [Float](repeating: 0, count: maxX)
        var fy = [Float](repeating: 0, count: maxY)

        let pi = Float.pi
        var idx = 0

        for y in 0..<h {
            for cy in 0..<maxY {
                fy[cy] = cosf((pi / Float(h)) * (Float(y) + 0.5) * Float(cy))
            }
            for x in 0..<w {
                for cx in 0..<maxX {
                    fx[cx] = cosf((pi / Float(w)) * (Float(x) + 0.5) * Float(cx))
                }

                var l = lDC
                var p = pDC
                var q = qDC
                var a = aDC

                var j = 0
                for cy in 0..<ly {
                    let fy2 = fy[cy] * 2.0
                    var cx = cy > 0 ? 0 : 1
                    while cx * ly < lx * (ly - cy) {
                        l += lAC[j] * fx[cx] * fy2
                        j += 1
                        cx += 1
                    }
                }

                j = 0
                for cy in 0..<3 {
                    let fy2 = fy[cy] * 2.0
                    var cx = cy > 0 ? 0 : 1
                    while cx < 3 - cy {
                        let f = fx[cx] * fy2
                        p += pAC[j] * f
                        q += qAC[j] * f
                        j += 1
                        cx += 1
                    }
                }

                if hasAlpha {
                    j = 0
                    for cy in 0..<5 {
                        let fy2 = fy[cy] * 2.0
                        var cx = cy > 0 ? 0 : 1
                        while cx < 5 - cy {
                            a += aAC[j] * fx[cx] * fy2
                            j += 1
                            cx += 1
                        }
                    }
                }

                let b = l - (2.0 / 3.0) * p
                let r = (3.0 * l - b + q) * 0.5
                let g = r - q

                rgba[idx] = UInt8(max(0, min(255, Int((r * 255.0).rounded()))))
                rgba[idx + 1] = UInt8(max(0, min(255, Int((g * 255.0).rounded()))))
                rgba[idx + 2] = UInt8(max(0, min(255, Int((b * 255.0).rounded()))))
                rgba[idx + 3] = UInt8(max(0, min(255, Int((a * 255.0).rounded()))))
                idx += 4
            }
        }

        return ThumbHashRGBA(width: w, height: h, rgba: rgba)
    }

    public static func decodeCGImage(base64: String) -> CGImage? {
        guard let decoded = decodeRGBA(base64: base64) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        let data = Data(decoded.rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: decoded.width,
            height: decoded.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: decoded.width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func approxAspectRatio(hash: [UInt8]) -> Float {
        let header = hash[3]
        let hasAlpha = (hash[2] & 0x80) != 0
        let isLandscape = (hash[4] & 0x80) != 0
        let lx = isLandscape ? (hasAlpha ? 5 : 7) : Int(header & 7)
        let ly = isLandscape ? Int(header & 7) : (hasAlpha ? 5 : 7)
        guard ly > 0 else { return 1.0 }
        return Float(max(1, lx)) / Float(max(1, ly))
    }
}
