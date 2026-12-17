import Foundation

let vtt = """
WEBVTT

00:00:00.000 --> 00:00:03.000
This episode is brought

00:00:03.000 --> 00:00:08.000
to you by Example Shoes.

00:00:08.000 --> 00:00:14.000
Use our promo code FELLOWS for a discount.

00:00:14.000 --> 00:00:20.000
Back to the study. The trial sponsor provided funding.

00:00:20.000 --> 00:00:26.000
We use a code team for cardiac arrest.
"""
let cues = PodcastTranscript.parse(Data(vtt.utf8))
precondition(cues.count == 5)
let ads = PodcastTranscript.commercials(in: cues)
precondition(ads.count == 1 && ads[0].start == 0 && ads[0].end == 14)
let block = "00:00:00.000 --> 00:00:05.000\nThis podcast is sponsored by Shoes.\n\n00:00:05.000 --> 00:00:15.000\nComfort for your longest day.\n\n00:00:15.000 --> 00:00:20.000\nNow back to the show."
precondition(PodcastTranscript.commercials(in: PodcastTranscript.parse(Data(block.utf8))).first?.end == 15)
let unbounded = block.replacingOccurrences(of: "Now back to the show.", with: "Here is the next topic.")
precondition(PodcastTranscript.commercials(in: PodcastTranscript.parse(Data(unbounded.utf8))).first?.end == 5)
let srt = "1\n00:01:00,500 --> 00:01:10,000\nUse the coupon code LEARN.\n"
precondition(PodcastTranscript.parse(Data(srt.utf8)).first?.start == 60.5)
let json = #"{"version":"1.0.0","segments":[{"startTime":2,"endTime":7,"body":"This podcast is sponsored by Shoes."},{"startTime":7,"endTime":12,"body":"The trial was sponsored by Pharma."}]}"#
precondition(PodcastTranscript.commercials(in: PodcastTranscript.parse(Data(json.utf8))).count == 1)
for invalid in ["This episode is sponsored by Shoes.", "00:00:20.000 --> 00:00:10.000\nAdvertisement", "00:60:00.000 --> 00:61:00.000\nAdvertisement", #"{"segments":[{"startTime":0,"body":"Advertisement"}]}"#] {
    precondition(PodcastTranscript.parse(Data(invalid.utf8)).isEmpty)
}
let overlap = "00:00:00.000 --> 00:00:10.000\nAdvertisement\n\n00:00:08.000 --> 00:00:12.000\nTeaching"
precondition(PodcastTranscript.parse(Data(overlap.utf8)).isEmpty)
let clinical = "00:00:00.000 --> 00:00:10.000\nThe industry sponsor supported the randomized trial.\n\n00:00:10.000 --> 00:00:20.000\nThis episode is sponsored by Shoes. Back to our patient."
precondition(PodcastTranscript.commercials(in: PodcastTranscript.parse(Data(clinical.utf8))).isEmpty)

let part = PodcastPart(id: "test", title: "Test", catalogID: nil, start: 0, stop: 30, finished: false)
var progress = PodcastPlaybackProgress(part: part, cursor: 0)
precondition(!progress.skipCommercial(ads[0], landedAt: 12) && progress.cursor == 0)
precondition(progress.skipCommercial(ads[0], landedAt: 14) && progress.cursor == 14)
precondition(progress.skippedCommercialSeconds == 14 && !progress.finished)
progress.observe(from: 14, to: 30, elapsed: 1)
precondition(!progress.finished)
progress.observe(from: 14, to: 30, elapsed: 16)
precondition(progress.finished)
let restored = try JSONDecoder().decode(PodcastPlaybackProgress.self, from: JSONEncoder().encode(progress))
precondition(restored.skippedCommercialSeconds == 14)
var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(progress)) as! [String: Any]
legacy.removeValue(forKey: "skippedCommercialSeconds")
let decodedLegacy = try JSONDecoder().decode(PodcastPlaybackProgress.self, from: JSONSerialization.data(withJSONObject: legacy))
precondition(decodedLegacy.skippedCommercialSeconds == nil)
let late = PodcastCommercial(start: 20, end: 40, evidence: "Advertisement")
var middle = PodcastPlaybackProgress(part: part, cursor: 22)
precondition(middle.skipCommercial(late, landedAt: 30) && middle.finished && middle.skippedCommercialSeconds == 8)
var before = PodcastPlaybackProgress(part: part, cursor: 15)
precondition(!before.skipCommercial(late, landedAt: 30))

let xml = #"<rss xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel><item><guid>test</guid><title>Test</title><pubDate>2026-12-02T12:00:00Z</pubDate><podcast:transcript url="https://example.org/a.vtt" type="text/vtt" language="en"/><podcast:transcript url="https://example.org/a.json" type="application/json"/></item><item><guid>none</guid><title>None</title><pubDate>2026-12-02T12:00:00Z</pubDate></item></channel></rss>"#
let parser = XMLParser(data: Data(xml.utf8))
let delegate = EpisodeFeedParser(show: "Test")
parser.delegate = delegate
precondition(parser.parse())
precondition(delegate.episodes.count == 2 && delegate.episodes[0].transcripts?.count == 2 && delegate.episodes[1].transcripts?.isEmpty == true)
var plan = PlanState()
plan.mergeFeed(delegate.episodes)
precondition(plan.episode(delegate.episodes[0].id)?.transcripts?.first?.url == "https://example.org/a.vtt")
let page = URL(string: "https://example.org/episodes/one")!
let html = #"<h1>Heart Failure Discussion</h1><a href="/one-transcript.vtt">Transcript</a>"#
precondition(PodcastTranscriptLoader.discover(in: html, page: page, title: "Heart Failure Discussion").first?.url == "https://example.org/one-transcript.vtt")
precondition(PodcastTranscriptLoader.discover(in: html, page: page, title: "A different clinical episode").isEmpty)
precondition(PodcastTranscriptLoader.discover(in: html + #"<a href="/other-transcript.vtt">Transcript</a>"#, page: page, title: "Heart Failure Discussion").isEmpty)
if let index = CommandLine.arguments.firstIndex(of: "--live-vtt"), CommandLine.arguments.count > index + 1 {
    let live = PodcastTranscript.parse(try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index + 1])))
    precondition(live.count > 20)
    print("Live publisher VTT:", live.count, "cues;", PodcastTranscript.commercials(in: live).count, "commercial ranges")
}
print("PASS: transcript formats, ad detection, clinical negative controls, seek verification, legacy decoding, feed merge, and episode-bound discovery")
