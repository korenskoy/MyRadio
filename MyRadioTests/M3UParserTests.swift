import Foundation
import Testing
@testable import MyRadio

struct M3UParserTests {

    @Test func parsesStandardM3U() {
        let m3u = """
        #EXTM3U
        #EXTINF:-1,Jazz FM
        https://stream.example.com/jazz.mp3
        #EXTINF:123,Chillout Lounge
        http://radio.example.org:8000/chill
        """
        let result = M3UParser.parse(m3u)
        #expect(result.count == 2)
        #expect(result[0].name == "Jazz FM")
        #expect(result[0].url == "https://stream.example.com/jazz.mp3")
        #expect(result[1].name == "Chillout Lounge")
        #expect(result[1].url == "http://radio.example.org:8000/chill")
    }

    @Test func handlesUTF8BOMAndQuotedCommasInExtinf() {
        let m3u = "\u{FEFF}#EXTINF:-1 tvg-name=\"Jazz, Blues\",My Station\nhttps://example.com/live\n"
        let result = M3UParser.parse(m3u)
        #expect(result.count == 1)
        #expect(result[0].name == "My Station")
        #expect(result[0].url == "https://example.com/live")
    }

    @Test func emptyExtinfTitleFallsBackToHost() {
        let m3u = """
        #EXTM3U
        #EXTINF:-1,
        https://stream.radio.test/live.aac
        """
        let result = M3UParser.parse(m3u)
        #expect(result.count == 1)
        #expect(result[0].name == "stream.radio.test")
    }

    @Test func rejectsNonHttpOrHostlessURLs() {
        let m3u = """
        #EXTM3U
        #EXTINF:-1,Bad File
        file:///etc/passwd
        #EXTINF:-1,Hostless
        https://
        #EXTINF:-1,Good
        https://ok.example.com/stream
        """
        let result = M3UParser.parse(m3u)
        #expect(result.count == 1)
        #expect(result[0].name == "Good")
    }

    @Test func parsesPLSPlaylist() {
        let pls = """
        [playlist]
        NumberOfEntries=3
        File1=https://one.example.com/radio.mp3
        Title1=Radio One
        File2=http://two.example.com/stream
        File3=file:///bad/local.mp3
        Title3=Local Bad
        Version=2
        """
        let result = M3UParser.parse(pls)
        #expect(result.count == 2)
        #expect(result[0].name == "Radio One")
        #expect(result[0].url == "https://one.example.com/radio.mp3")
        #expect(result[1].name == "two.example.com")
        #expect(result[1].url == "http://two.example.com/stream")
    }

    @Test func exportSanitizesNewlinesInNameAndURL() {
        let station = CustomStation(
            id: UUID(),
            name: "Line1\nLine2",
            url: "https://example.com/a\r\nb",
            addedAt: Date()
        )
        let exported = M3UParser.export([station])
        let lines = exported.components(separatedBy: "\n")
        #expect(lines.count == 3)
        #expect(lines[0] == "#EXTM3U")
        #expect(lines[1] == "#EXTINF:-1,Line1 Line2")
        #expect(lines[2] == "https://example.com/a b")
    }
}
