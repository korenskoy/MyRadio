import Foundation
import RadioBrowserKit

enum M3UParser {
    /// Parses either M3U/M3U8 or SHOUTcast/Winamp PLS playlist text.
    static func parse(_ text: String) -> [CustomStation] {
        let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        if isPLS(cleaned) {
            return parsePLS(cleaned)
        }
        return parseM3U(cleaned)
    }

    private static func isPLS(_ text: String) -> Bool {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.lowercased() == "[playlist]" { return true }
            if trimmed.lowercased().hasPrefix("file1=") { return true }
            if trimmed.hasPrefix("#") { return false }
        }
        return false
    }

    private static func parsePLS(_ text: String) -> [CustomStation] {
        var files: [Int: String] = [:]
        var titles: [Int: String] = [:]

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix(";"), !trimmed.hasPrefix("#"),
                  let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            guard !val.isEmpty else { continue }

            if key.hasPrefix("file"), let idx = Int(key.dropFirst(4)) {
                files[idx] = val
            } else if key.hasPrefix("title"), let idx = Int(key.dropFirst(5)) {
                titles[idx] = val
            }
        }

        return files.keys.sorted().compactMap { idx -> CustomStation? in
            guard let urlStr = files[idx], isValidStreamURL(urlStr) else { return nil }
            let rawTitle = titles[idx]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawTitle?.isEmpty == false ? rawTitle : nil) ?? urlToFallbackName(urlStr)
            return CustomStation(id: UUID(), name: name, url: urlStr, addedAt: Date())
        }
    }

    private static func parseM3U(_ text: String) -> [CustomStation] {
        let lines = text.components(separatedBy: .newlines)
        var stations: [CustomStation] = []
        var pendingName: String?

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "#EXTM3U" { continue }

            if trimmed.hasPrefix("#EXTINF:") {
                let afterPrefix = String(trimmed.dropFirst("#EXTINF:".count))
                if let commaIndex = lastUnquotedComma(in: afterPrefix) {
                    let candidate = String(afterPrefix[afterPrefix.index(after: commaIndex)...])
                        .trimmingCharacters(in: .whitespaces)
                    pendingName = candidate.isEmpty ? nil : candidate
                }
                continue
            }

            if trimmed.hasPrefix("#") { continue }

            guard isValidStreamURL(trimmed) else {
                pendingName = nil
                continue
            }

            let name = pendingName ?? urlToFallbackName(trimmed)
            stations.append(CustomStation(
                id: UUID(),
                name: name,
                url: trimmed,
                addedAt: Date()
            ))
            pendingName = nil
        }

        return stations
    }

    /// Finds the comma separating `#EXTINF` attributes from the display title,
    /// ignoring commas inside quoted attribute values (e.g. `tvg-name="A, B",Title`).
    private static func lastUnquotedComma(in text: String) -> String.Index? {
        var inQuotes = false
        var lastComma: String.Index?
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                lastComma = idx
            }
            idx = text.index(after: idx)
        }
        return lastComma
    }

    private static func isValidStreamURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              !(url.host?.isEmpty ?? true) else {
            return false
        }
        return true
    }

    static func export(_ stations: [CustomStation]) -> String {
        var lines = ["#EXTM3U"]
        for s in stations {
            lines.append("#EXTINF:-1,\(sanitizeLine(s.name))")
            lines.append(sanitizeLine(s.url))
        }
        return lines.joined(separator: "\n")
    }

    static func export(_ stations: [Station]) -> String {
        var lines = ["#EXTM3U"]
        for s in stations {
            lines.append("#EXTINF:-1,\(sanitizeLine(s.name))")
            lines.append(sanitizeLine(s.urlResolved ?? s.url))
        }
        return lines.joined(separator: "\n")
    }

    /// Strips newlines so station metadata can't break the line-oriented
    /// M3U structure (and spawn phantom entries on re-import).
    private static func sanitizeLine(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func urlToFallbackName(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else { return urlString }
        return url.host ?? urlString
    }
}
