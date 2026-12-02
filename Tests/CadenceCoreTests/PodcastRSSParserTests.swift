import Foundation
import XCTest
@testable import CadenceCore

final class PodcastRSSParserTests: XCTestCase {
    let feed = URL(string: "https://example.org/pod/feed.xml")!

    func testChannelAndEpisodeMetadataAndStableIDs() throws {
        let xml = """
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
          <title>The Show</title><itunes:author>A &amp; B</itunes:author><itunes:image href="/cover.png"/>
          <description><![CDATA[<p>A</p><p>show &amp; more.</p>]]></description>
          <item><title>A Title</title><guid>same-guid</guid><pubDate>Sat, 01 Jan 2000 01:00:00 +0100</pubDate>
            <itunes:summary><![CDATA[First<br/>second <b>word</b>.]]></itunes:summary>
            <link>https://podcasts.apple.com/ep/1</link>
            <enclosure url="ep.mp3" type="audio/mpeg" length="100"/><itunes:duration>1:02:03</itunes:duration>
            <itunes:image href="ep.jpg"/></item>
          <item><title>Old duplicate</title><guid>same-guid</guid></item>
          <item><title>Two</title><enclosure url="two.mp3"/><itunes:duration>03:10</itunes:duration>
            <pubDate>2026-01-01T00:00:00.500Z</pubDate></item>
          <item><title>Three</title><guid>three</guid><itunes:duration>92</itunes:duration></item>
        </channel></rss>
        """
        let data = Data(xml.utf8)
        let result = try PodcastRSSParser.parse(data, feedURL: feed)
        let show = try XCTUnwrap(result.shows.first)
        XCTAssertEqual(show.title, "The Show")
        XCTAssertEqual(show.author, "A & B")
        XCTAssertEqual(show.feedURL, feed)
        XCTAssertEqual(show.artworkURL?.absoluteString, "https://example.org/cover.png")
        XCTAssertEqual(show.summary, "A show & more.")
        XCTAssertEqual(result.episodes.map(\.duration), [3723, 190, 92])
        XCTAssertEqual(result.episodes[0].publishedAt, Date(timeIntervalSince1970: 946684800))
        XCTAssertEqual(result.episodes[1].publishedAt, Date(timeIntervalSince1970: 1767225600.5))
        XCTAssertEqual(result.episodes[0].audioURL?.absoluteString, "https://example.org/pod/ep.mp3")
        XCTAssertEqual(result.episodes[0].artworkURL?.absoluteString, "https://example.org/pod/ep.jpg")
        XCTAssertEqual(result.episodes[1].artworkURL, show.artworkURL)
        XCTAssertEqual(result.episodes[0].applePodcastsURL?.host, "podcasts.apple.com")
        XCTAssertEqual(result.episodes[0].summary, "First second word.")
        XCTAssertEqual(result.episodes.map(\.id), try PodcastRSSParser.parse(data, feedURL: feed).episodes.map(\.id))
    }

    func testMalformedXMLMissingChannelAndUnsafeEnclosures() throws {
        for xml in ["<rss><channel><title>a</rss>", "<html><title>a</title></html>"] {
            XCTAssertThrowsError(try PodcastRSSParser.parse(Data(xml.utf8), feedURL: feed))
        }
        let xml = """
        <rss><channel><title>S</title><item><title>T</title><guid>1</guid>
          <enclosure url="file:///private/test.mp3"/></item></channel></rss>
        """
        let episode = try XCTUnwrap(PodcastRSSParser.parse(Data(xml.utf8), feedURL: feed).episodes.first)
        XCTAssertNil(episode.audioURL)
        XCTAssertNil(episode.localFileURL)
    }
}
