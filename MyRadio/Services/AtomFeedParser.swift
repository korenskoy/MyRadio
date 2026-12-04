//
//  AtomFeedParser.swift
//  MyRadio
//
//  Minimal Atom feed parser tailored to GitHub /releases.atom shape.
//

import Foundation

nonisolated final class AtomFeedParser: NSObject, XMLParserDelegate {
    struct LatestEntry {
        let version: String
        let url: URL
    }

    private nonisolated static let tagVersionRegex = try? NSRegularExpression(
        pattern: #"^[vV]?(\d+(?:\.\d+){0,3})$"#
    )
    private nonisolated static let titleVersionRegex = try? NSRegularExpression(
        pattern: #"(?:^|[^0-9A-Za-z])[vV]?(\d+\.\d+(?:\.\d+){0,2})(?:$|[^0-9A-Za-z])"#
    )

    /// Returns `.none` if the XML is invalid (e.g. captive portal HTML),
    /// `.some(nil)` if the feed parsed cleanly but had no stable release,
    /// or `.some(entry)` for the newest valid stable release.
    nonisolated static func parseFeed(data: Data) -> LatestEntry?? {
        let delegate = AtomFeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.sawFeedRoot else { return nil }
        let latest = delegate.entries.compactMap { entry -> LatestEntry? in
            guard !UpdateChecker.isPrerelease(entry.tag),
                  !UpdateChecker.isPrerelease(entry.title),
                  let url = entry.url,
                  Self.isAllowedReleaseURL(url),
                  let version = extractVersion(fromTag: entry.tag) ?? extractVersion(fromTitle: entry.title) else {
                return nil
            }
            return LatestEntry(version: version, url: url)
        }.first
        return .some(latest)
    }

    /// Returns the newest non-prerelease entry, or nil if none.
    nonisolated static func parseLatestStable(data: Data) -> LatestEntry? {
        parseFeed(data: data) ?? nil
    }

    private struct RawEntry {
        var title: String
        var tag: String   // last path segment of href, e.g. "v1.1.2"
        var url: URL?
    }

    private var entries: [RawEntry] = []
    private var sawFeedRoot = false
    private var insideEntry = false
    private var currentElement: String?
    private var titleBuffer = ""

    nonisolated func parser(_ parser: XMLParser,
                            didStartElement elementName: String,
                            namespaceURI: String?,
                            qualifiedName qName: String?,
                            attributes attributeDict: [String: String]) {
        if elementName == "feed" {
            sawFeedRoot = true
            return
        }
        if elementName == "entry" {
            insideEntry = true
            entries.append(RawEntry(title: "", tag: "", url: nil))
            titleBuffer = ""
            return
        }
        guard insideEntry else { return }
        currentElement = elementName
        if elementName == "link", entries.last?.url == nil {
            let rel = attributeDict["rel"] ?? "alternate"
            if rel == "alternate", let href = attributeDict["href"], let url = URL(string: href) {
                entries[entries.count - 1].url = url
                entries[entries.count - 1].tag = url.lastPathComponent
            }
        }
    }

    nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideEntry, currentElement == "title" else { return }
        titleBuffer += string
    }

    nonisolated func parser(_ parser: XMLParser,
                            didEndElement elementName: String,
                            namespaceURI: String?,
                            qualifiedName qName: String?) {
        if elementName == "title", insideEntry, entries.last?.title.isEmpty == true {
            entries[entries.count - 1].title = titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            titleBuffer = ""
        }
        if elementName == "entry" {
            insideEntry = false
        }
        currentElement = nil
    }

    /// Strip leading "v" and accept anchored "1", "1.2", "1.2.3", "1.2.3.4".
    nonisolated static func extractVersion(fromTag tag: String) -> String? {
        matchVersion(in: tag, using: tagVersionRegex)
    }

    nonisolated static func extractVersion(fromTitle title: String) -> String? {
        matchVersion(in: title, using: titleVersionRegex)
    }

    private nonisolated static func matchVersion(in raw: String, using regex: NSRegularExpression?) -> String? {
        guard let regex else { return nil }
        let range = NSRange(raw.startIndex..., in: raw)
        guard let match = regex.firstMatch(in: raw, range: range),
              let r = Range(match.range(at: 1), in: raw) else { return nil }
        return String(raw[r])
    }

    private nonisolated static func isAllowedReleaseURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
    }
}
