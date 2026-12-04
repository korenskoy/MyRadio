import Foundation
import Testing
@testable import MyRadio

struct AtomFeedAndDurationTests {

    // MARK: - AtomFeedParser security & edge cases

    @Test func rejectsPrereleaseInTitleEvenWithCleanTag() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <link rel="alternate" href="https://github.com/korenskoy/MyRadio/releases/tag/v2.0.0"/>
            <title>MyRadio 2.0.0-beta</title>
          </entry>
          <entry>
            <link rel="alternate" href="https://github.com/korenskoy/MyRadio/releases/tag/v1.3.0"/>
            <title>MyRadio 1.3.0</title>
          </entry>
        </feed>
        """
        let latest = AtomFeedParser.parseLatestStable(data: Data(xml.utf8))
        #expect(latest?.version == "1.3.0")
    }

    @Test func skipsNonVersionTopEntryAndFindsNextStable() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <link rel="alternate" href="https://github.com/korenskoy/MyRadio/releases/tag/latest"/>
            <title>Announcement 2026</title>
          </entry>
          <entry>
            <link rel="alternate" href="https://github.com/korenskoy/MyRadio/releases/tag/v1.4.2"/>
            <title>MyRadio 1.4.2</title>
          </entry>
        </feed>
        """
        let latest = AtomFeedParser.parseLatestStable(data: Data(xml.utf8))
        #expect(latest?.version == "1.4.2")
    }

    @Test func rejectsNonGitHubOrNonHTTPSReleaseURL() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <link rel="alternate" href="http://evil.example.com/releases/tag/v9.9.9"/>
            <title>MyRadio 9.9.9</title>
          </entry>
        </feed>
        """
        #expect(AtomFeedParser.parseLatestStable(data: Data(xml.utf8)) == nil)
    }

    @Test func parseFeedReturnsNilOnCaptivePortalHTML() {
        let html = "<html><body>Sign in to Wi-Fi</body></html>"
        let parsed = AtomFeedParser.parseFeed(data: Data(html.utf8))
        #expect(parsed == nil)
    }

    // MARK: - DurationLabel

    @Test func durationLabelHandlesEdgeValues() {
        #expect(!DurationLabel.narrow(seconds: .infinity).isEmpty)
        #expect(!DurationLabel.narrow(seconds: .nan).isEmpty)
        #expect(DurationLabel.narrow(seconds: 0.4) == DurationLabel.narrow(seconds: 1))
        #expect(DurationLabel.narrow(minutes: -5) == DurationLabel.narrow(minutes: 0))
    }

    // MARK: - UpdateStatusFormatter clock skew

    @Test func nextCheckClampsFutureLastCheckedAt() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let future = now.addingTimeInterval(3600 * 48)
        let result = UpdateStatusFormatter.nextCheck(after: future, interval: 24 * 3600, now: now)
        #expect(result == "next check in ~1 day")
    }
}
