import Foundation

public enum LuminaFormatters {
    public static func normalizeServerURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        components.scheme = scheme
        return components.url
    }

    public static func formatBytes<T: BinaryInteger>(_ bytes: T) -> String {
        let signed = Int64(clamping: bytes)
        guard signed > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(signed)
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024
            idx += 1
        }
        if idx == 0 || value >= 100 {
            return String(format: "%.0f %@", value, units[idx])
        }
        return String(format: "%.1f %@", value, units[idx])
    }

    public static func formatDuration(ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "" }
        let totalSeconds = Int((Double(ms) / 1000.0).rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    public static func formatMonthLabel(_ ym: String) -> String {
        let parts = ym.split(separator: "-")
        guard parts.count == 2, let m = Int(parts[1]) else {
            return ym.isEmpty ? "未知时间" : ym
        }
        return "\(parts[0]) 年 \(m) 月"
    }

    public static func formatShortMonth(_ ym: String) -> String {
        let parts = ym.split(separator: "-")
        guard parts.count == 2, let m = Int(parts[1]) else { return ym }
        return "\(parts[0]).\(String(format: "%02d", m))"
    }

    public static func formatDateTime(ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "-" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        return dateTimeFormatter.string(from: date)
    }

    public static func formatDateOnly(ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "-" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        return dateOnlyFormatter.string(from: date)
    }

    public static func formatExifLine(detail: PhotoDetail) -> String? {
        var parts: [String] = []
        if let focal = detail.focalLength, focal > 0 {
            parts.append(String(format: "%.0fmm", focal))
        }
        if let aperture = detail.aperture, aperture > 0 {
            parts.append(String(format: "f/%.1f", aperture))
        }
        if let shutter = detail.shutterSpeed, !shutter.isEmpty {
            parts.append(shutter.hasSuffix("s") ? shutter : "\(shutter)s")
        }
        if let iso = detail.iso, iso > 0 {
            parts.append("ISO \(iso)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    private static let dateOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月d日"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()
}
