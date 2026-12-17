import AVFoundation
import MediaPlayer
import PDFKit
import SwiftUI
import os

/// On-device read aloud for guideline sections, echo pages, IBCC sections and trial abstracts.
/// Uses the best installed English voice (Premium, then Enhanced) unless a voice is chosen.
enum ReadAloudVoices {
    static let speeds: [Double] = [0.8, 1, 1.25, 1.5, 1.75, 2]

    static func available() -> [AVSpeechSynthesisVoice] {
        let preferred = "en-" + (Locale.current.region?.identifier ?? "US")
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .sorted {
                if rank($0.quality) != rank($1.quality) { return rank($0.quality) > rank($1.quality) }
                if ($0.language == preferred) != ($1.language == preferred) { return $0.language == preferred }
                return $0.name < $1.name
            }
    }

    static func voice(id: String) -> AVSpeechSynthesisVoice? {
        if !id.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: id) { return chosen }
        return available().first ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    static var hasNaturalVoice: Bool { available().contains { rank($0.quality) >= 2 } }

    static func rank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }

    static func qualityName(_ voice: AVSpeechSynthesisVoice) -> String {
        switch rank(voice.quality) { case 3: "Premium"; case 2: "Enhanced"; default: "Compact" }
    }

    /// Maps a familiar 0.8–2× speed onto AVSpeech's 0–1 rate scale (0.5 is normal speech).
    static func rate(for speed: Double) -> Float {
        let normal = AVSpeechUtteranceDefaultSpeechRate
        let rate = speed <= 1 ? normal * Float(speed)
            : normal + (AVSpeechUtteranceMaximumSpeechRate - normal) * Float(speed - 1) / 2
        return min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    static func speedLabel(_ speed: Double) -> String {
        (speed == speed.rounded() ? String(Int(speed)) : String(format: "%g", speed)) + "×"
    }
}

@MainActor
final class ReadAloudPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ReadAloudPlayer()
    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    @Published private(set) var title = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var speaking = false
    @Published private(set) var chunkIndex = 0
    @Published private(set) var chunks: [String] = []
    @Published private(set) var sourceKey: String?
    /// The sentence being spoken (passage, sentence) and the PDF lines it came from.
    @Published private(set) var sentence: (chunk: Int, index: Int)? = nil
    @Published private(set) var highlight: ReadAloudHighlight?
    /// The word being spoken, in the original text of the current passage (updated at most every 0.1 s).
    @Published private(set) var word: NSRange?
    @Published var speed: Double {
        didSet { UserDefaults.standard.set(speed, forKey: "readAloudSpeed"); restartCurrent() }
    }
    @Published var autoCheckOff: Bool {
        didSet { UserDefaults.standard.set(autoCheckOff, forKey: "readAloudCheckOff") }
    }
    /// Shown for about 10 seconds after a finished reading was checked off.
    @Published private(set) var confirmation: (label: String, undo: () -> Void)?
    @Published var voiceID: String {
        didSet { UserDefaults.standard.set(voiceID, forKey: "readAloudVoice"); restartCurrent() }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var utteranceBase = 0
    private var offsetInChunk = 0
    private var loadTask: Task<Void, Never>?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    /// Original passages shown in the bar; `chunks` holds the respelled text that is spoken.
    private(set) var displayChunks: [String] = []
    /// Per passage, each sentence's range in the original and in the spoken text.
    private(set) var sentenceMap: [[(display: NSRange, spoken: NSRange)]] = []
    private var lineSpans: [[ClosedRange<Int>?]] = []
    private var sourceLines: [ReadAloudLayout.Line] = []
    private var lastWordUpdate = Date.distantPast
    /// What the reading checks off when it is heard to the end, tied to the reading's key.
    private var checkoff: (key: String, value: ReadAloudCheckoff)?
    /// Passages spoken through to their end (skipped passages are not counted).
    private var heard: Set<Int> = []
    private var confirmationTask: Task<Void, Never>?

    override init() {
        let savedSpeed = UserDefaults.standard.double(forKey: "readAloudSpeed")
        _speed = Published(initialValue: savedSpeed > 0 ? savedSpeed : 1)
        _voiceID = Published(initialValue: UserDefaults.standard.string(forKey: "readAloudVoice") ?? "")
        _autoCheckOff = Published(initialValue: UserDefaults.standard.object(forKey: "readAloudCheckOff") as? Bool ?? true)
        super.init()
        synthesizer.delegate = self
    }

    var isActive: Bool { phase != .idle }
    var progress: Double { chunks.isEmpty ? 0 : Double(chunkIndex) / Double(chunks.count) }
    var voiceName: String {
        guard let voice = ReadAloudVoices.voice(id: voiceID) else { return "System voice" }
        return "\(voice.name) · \(ReadAloudVoices.qualityName(voice))"
    }

    /// Starts a new reading, or toggles play and pause when the same reading is already loaded.
    func start(_ title: String, key: String, checkoff: ReadAloudCheckoff? = nil,
               load: @escaping () async throws -> ReadAloudContent) {
        if key == sourceKey, phase == .ready { toggle(); return }
        if key == sourceKey, phase == .loading { return }
        stop()
        sourceKey = key
        self.checkoff = checkoff.map { (key, $0) }
        self.title = title
        phase = .loading
        loadTask = Task { [weak self] in
            do {
                let content = try await load()
                let prepared = await Task.detached(priority: .userInitiated) { Self.prepare(content) }.value
                guard let self, !Task.isCancelled, self.sourceKey == key else { return }
                guard !prepared.display.isEmpty else { self.phase = .failed("No readable text was found here."); return }
                self.displayChunks = prepared.display
                self.chunks = prepared.spoken
                self.sentenceMap = prepared.map
                self.lineSpans = prepared.spans
                self.sourceLines = content.lines
                self.phase = .ready
                self.play()
            } catch {
                guard let self, !Task.isCancelled, self.sourceKey == key else { return }
                self.phase = .failed((error as? LocalizedError)?.errorDescription ?? "This reading could not be loaded.")
            }
        }
    }

    /// Splits the text into passages and sentences, respells each sentence for speech, and finds the
    /// PDF lines of each sentence. Runs off the main thread.
    nonisolated static func prepare(_ content: ReadAloudContent)
        -> (display: [String], spoken: [String], map: [[(display: NSRange, spoken: NSRange)]], spans: [[ClosedRange<Int>?]]) {
        let display = ReadAloudText.chunks(content.text)
        var spoken: [String] = [], map: [[(display: NSRange, spoken: NSRange)]] = [], sentences: [String] = []
        for passage in display {
            let ns = passage as NSString
            var text = "", ranges: [(display: NSRange, spoken: NSRange)] = []
            for range in ReadAloudText.sentences(passage) {
                let original = ns.substring(with: range)
                let said = ReadAloudPronunciation.apply(original)
                let start = (text as NSString).length
                text += said
                ranges.append((range, NSRange(location: start, length: (said as NSString).length)))
                sentences.append(original)
            }
            spoken.append(text)
            map.append(ranges)
        }
        var spans: [[ClosedRange<Int>?]] = []
        if !content.lines.isEmpty {
            var flat = ReadAloudAlign.spans(sentences: sentences, lines: content.lines.map(\.text))[...]
            for ranges in map { spans.append(Array(flat.prefix(ranges.count))); flat = flat.dropFirst(ranges.count) }
        }
        return (display, spoken, map, spans)
    }

    /// Records the spoken position: the sentence (for the page highlight) and the word (for the bar).
    private func track(_ offset: Int) {
        guard chunkIndex < sentenceMap.count else { return }
        let ranges = sentenceMap[chunkIndex]
        guard let index = ranges.lastIndex(where: { $0.spoken.location <= offset }) else { return }
        if sentence?.chunk != chunkIndex || sentence?.index != index {
            sentence = (chunkIndex, index)
            word = nil
            updateHighlight()
        }
        let now = Date()
        guard now.timeIntervalSince(lastWordUpdate) >= 0.1 else { return }
        lastWordUpdate = now
        let pair = ranges[index]
        let display = (displayChunks[chunkIndex] as NSString).substring(with: pair.display)
        if let w = ReadAloudText.word(in: display, matching: offset - pair.spoken.location, of: pair.spoken.length) {
            word = NSRange(location: pair.display.location + w.location, length: w.length)
        }
    }

    private func updateHighlight() {
        guard let key = sourceKey, let sentence, sentence.chunk < lineSpans.count,
              sentence.index < lineSpans[sentence.chunk].count, let span = lineSpans[sentence.chunk][sentence.index]
        else { highlight = nil; return }
        let boxes = span.compactMap { i in
            i < sourceLines.count && sourceLines[i].page >= 0 ? ReadAloudHighlight.Box(page: sourceLines[i].page, rect: sourceLines[i].rect) : nil
        }
        highlight = boxes.isEmpty ? nil : ReadAloudHighlight(key: key, boxes: boxes, serial: (highlight?.serial ?? 0) + 1)
    }

    /// The reading ended naturally: check it off when enough was heard and it is still the same reading.
    private func finished() {
        guard autoCheckOff, let key = sourceKey, let (checkKey, item) = checkoff, checkKey == key,
              ReadAloudText.heardEnough(heard: heard.count, of: chunks.count), !item.isDone() else { return }
        guard item.mark() else { return }
        checkoff = nil
        confirmation = ("Checked off: " + item.label, { [weak self] in
            item.unmark()
            self?.confirmation = nil
        })
        confirmationTask?.cancel()
        confirmationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.confirmation = nil
        }
    }

    /// The highlight for the reader on screen, only when it shows this reading.
    func highlight(for key: String) -> ReadAloudHighlight? { highlight?.key == key ? highlight : nil }

    func play() {
        guard phase == .ready, !chunks.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        addRemoteCommands()
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
            speaking = true
            updateNowPlaying()
        } else {
            speak(from: offsetInChunk)
        }
    }

    func pause() {
        synthesizer.pauseSpeaking(at: .word)
        speaking = false
        updateNowPlaying()
    }

    func toggle() { speaking ? pause() : play() }

    /// Moves one passage (a few sentences) back or forward.
    func skip(_ delta: Int) {
        guard !chunks.isEmpty else { return }
        let wasSpeaking = speaking
        cancelCurrent()
        chunkIndex = min(max(0, chunkIndex + delta), chunks.count - 1)
        offsetInChunk = 0
        track(0)
        if wasSpeaking { speak(from: 0) }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        cancelCurrent()
        chunks = []
        checkoff = nil
        heard = []
        displayChunks = []
        sentenceMap = []
        lineSpans = []
        sourceLines = []
        sentence = nil
        highlight = nil
        word = nil
        chunkIndex = 0
        offsetInChunk = 0
        phase = .idle
        sourceKey = nil
        title = ""
        removeRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func speak(from offset: Int) {
        guard chunkIndex < chunks.count else { return }
        let chunk = chunks[chunkIndex] as NSString
        let start = min(max(0, offset), chunk.length)
        guard start < chunk.length else { advance(); return }
        let utterance = AVSpeechUtterance(string: chunk.substring(from: start))
        utterance.voice = ReadAloudVoices.voice(id: voiceID)
        utterance.rate = ReadAloudVoices.rate(for: speed)
        utterance.postUtteranceDelay = 0.12
        utteranceBase = start
        offsetInChunk = start
        current = utterance
        synthesizer.speak(utterance)
        speaking = true
        updateNowPlaying()
    }

    private func cancelCurrent() {
        current = nil
        speaking = false
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
    }

    /// Applies a new speed or voice from the current word.
    private func restartCurrent() {
        guard phase == .ready, current != nil else { return }
        let wasSpeaking = speaking
        cancelCurrent()
        if wasSpeaking { speak(from: offsetInChunk) }
    }

    /// Called when an utterance finishes on its own (not on stop, skip or a speed change).
    private func advance() {
        current = nil
        offsetInChunk = 0
        heard.insert(chunkIndex)
        if chunkIndex + 1 < chunks.count {
            chunkIndex += 1
            speak(from: 0)
        } else {
            finished()
            speaking = false
            chunkIndex = 0
            sentence = nil
            highlight = nil
            word = nil
            updateNowPlaying()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard utterance === self.current else { return }
            self.advance()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                                       utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard utterance === self.current else { return }
            self.offsetInChunk = self.utteranceBase + range.location
            self.track(self.offsetInChunk)
        }
    }

    private func addRemoteCommands() {
        guard remoteTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (ReadAloudPlayer) -> Void) {
            let token = command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
            remoteTargets.append((command, token))
        }
        add(center.playCommand) { $0.play() }
        add(center.pauseCommand) { $0.pause() }
        add(center.togglePlayPauseCommand) { $0.toggle() }
        add(center.nextTrackCommand) { $0.skip(1) }
        add(center.previousTrackCommand) { $0.skip(-1) }
    }

    private func removeRemoteCommands() {
        for (command, token) in remoteTargets { command.removeTarget(token) }
        remoteTargets = []
    }

    private func updateNowPlaying() {
        guard phase == .ready else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "On Track · Read aloud",
            MPNowPlayingInfoPropertyPlaybackRate: speaking ? 1.0 : 0.0,
        ]
    }
}

/// Loads the text for each kind of reading.
enum ReadAloudSource {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Text from the start heading up to the next assigned heading (or a few pages when there is none).
    static func pdf(_ url: URL, start: GuidelinePDFLocation, stop: GuidelinePDFLocation?) async throws -> ReadAloudContent {
        guard let document = PDFDocument(url: url), start.page >= 1, start.page <= document.pageCount else {
            throw Failure("This PDF could not be opened.")
        }
        var end: GuidelineColumnFlow.Stop?
        if let stop, let page = document.page(at: stop.page - 1), let heading = GuidelineColumnFlow.heading(stop, on: page) {
            end = .init(page: stop.page - 1, heading: heading)
        }
        // The same reading-order strips as the one-column reader: from the section heading to the next one.
        let strips = GuidelineColumnFlow.strips(document: document, start: start, stop: end, pageLimit: end == nil ? 4 : 16)
        var lines = strips.flatMap { strip in document.page(at: strip.page).map { lines(of: $0, in: strip.rect) } ?? [] }
        if let heading = headingText(start, in: document) {
            if let at = lines.prefix(12).firstIndex(where: { ReadAloudLayout.find(heading, in: $0.text) != nil }) {
                lines.removeFirst(at)  // Start on the heading line itself.
            } else {
                log.notice("Read aloud: heading not in the column strips; reading from the heading in the page text")
                lines = pageTextLines(document, from: start, heading: heading, pages: end == nil ? 3 : 15)
            }
        } else {
            log.notice("Read aloud: no heading text at the section location; reading the column strips as laid out")
        }
        if let stop, let tail = headingText(stop, in: document),
           let at = lines.indices.dropFirst().first(where: { ReadAloudLayout.find(tail, in: lines[$0].text) != nil }) {
            lines.removeSubrange(at...)  // Never read into the next section.
        }
        let ordered = ReadAloudLayout.orderedLines(lines)
        let cleaned = ReadAloudText.cleanPDF(ordered.text)
        guard !cleaned.isEmpty else { throw Failure("This PDF has no text layer to read.") }
        return ReadAloudContent(text: cleaned, lines: ordered.lines)
    }

    private static let log = Logger(subsystem: "com.jamesplumb.ontrack", category: "ReadAloud")

    /// The text printed at a section heading's rectangle.
    private static func headingText(_ location: GuidelinePDFLocation, in document: PDFDocument) -> String? {
        guard let page = document.page(at: location.page - 1), let rect = GuidelineColumnFlow.heading(location, on: page),
              let text = page.selection(for: rect)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), text.count >= 3
        else { return nil }
        return text
    }

    /// Lines of a region with their font size and position, for the figure and table split.
    private static func lines(of page: PDFPage, in rect: CGRect) -> [ReadAloudLayout.Line] {
        (page.selection(for: rect)?.selectionsByLine() ?? []).compactMap { line in
            guard let text = line.attributedString, text.length > 0 else { return nil }
            var sizes: [CGFloat: Int] = [:]
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if let font = value as? UIFont { sizes[(font.pointSize * 10).rounded() / 10, default: 0] += range.length }
            }
            let bounds = line.bounds(for: page)
            return .init(text: text.string, size: sizes.max { $0.value < $1.value }?.key ?? 0, x: bounds.minX, width: bounds.width,
                         page: page.document?.index(for: page) ?? -1, rect: bounds)
        }
    }

    /// Fallback when the column layout misses the heading: page text from the heading on.
    private static func pageTextLines(_ document: PDFDocument, from start: GuidelinePDFLocation, heading: String,
                                      pages: Int) -> [ReadAloudLayout.Line] {
        guard let first = document.page(at: start.page - 1)?.string else { return [] }
        var text = ReadAloudLayout.find(heading, in: first).map { String(first[$0...]) } ?? first
        for index in start.page..<min(document.pageCount, start.page + pages) { text += "\n" + (document.page(at: index)?.string ?? "") }
        return text.components(separatedBy: .newlines).map { .init(text: $0, size: 0) }
    }

    /// A web section such as an IBCC chapter part, from its anchor to the next reading's anchor.
    static func web(_ url: URL, stop: URL?) async throws -> ReadAloudContent {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        guard let page = components?.url else { throw Failure("This link could not be read.") }
        let (data, response) = try await URLSession.shared.data(from: page)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
            throw Failure("The page did not load. Check the connection and try again.")
        }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let text = ReadAloudText.fromHTML(html, fragment: url.fragment, stopFragment: stop?.fragment)
        guard !text.isEmpty else { throw Failure("No readable text was found on this page.") }
        return ReadAloudContent(text: text)
    }

    /// The PubMed title and abstract for a DOI or PubMed link, through NCBI E-utilities.
    static func abstract(_ url: URL) async throws -> ReadAloudContent {
        var pmid: String?
        if url.host?.contains("pubmed") == true {
            pmid = url.pathComponents.first { Int($0) != nil }
        } else if url.host?.contains("doi.org") == true {
            let doi = String(url.path.dropFirst()).removingPercentEncoding ?? String(url.path.dropFirst())
            var search = URLComponents(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi")!
            search.queryItems = [.init(name: "db", value: "pubmed"), .init(name: "term", value: "\(doi)[doi]"),
                                 .init(name: "retmode", value: "json"), .init(name: "tool", value: "OnTrack")]
            let (data, _) = try await URLSession.shared.data(from: search.url!)
            struct Search: Decodable { struct Result: Decodable { let idlist: [String] }; let esearchresult: Result }
            pmid = (try? JSONDecoder().decode(Search.self, from: data))?.esearchresult.idlist.first
        }
        guard let pmid else {
            if url.host?.contains("doi.org") == true { throw Failure("No PubMed abstract was found for this trial.") }
            return try await web(url, stop: nil)
        }
        var fetch = URLComponents(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi")!
        fetch.queryItems = [.init(name: "db", value: "pubmed"), .init(name: "id", value: pmid),
                            .init(name: "retmode", value: "xml"), .init(name: "tool", value: "OnTrack")]
        let (data, _) = try await URLSession.shared.data(from: fetch.url!)
        guard let text = ReadAloudText.pubMedAbstract(data) else { throw Failure("PubMed has no abstract for this trial.") }
        return ReadAloudContent(text: text)
    }

    static func isAbstractLink(_ url: URL) -> Bool {
        url.host?.contains("doi.org") == true || url.host?.contains("pubmed") == true
    }
}

/// A speaker button that starts, pauses or resumes one reading.
struct ReadAloudButton: View {
    let title: String
    let key: String
    var label: String? = nil
    var checkoff: ReadAloudCheckoff? = nil
    let load: () async throws -> ReadAloudContent
    @ObservedObject private var player = ReadAloudPlayer.shared

    var body: some View {
        let active = player.sourceKey == key
        let icon = active && player.speaking ? "pause.circle" : "speaker.wave.2"
        Button {
            player.start(title, key: key, checkoff: checkoff, load: load)
        } label: {
            if let label { Label(active && player.speaking ? "Pause" : label, systemImage: icon) } else { Image(systemName: icon) }
        }
        .accessibilityLabel(active && player.speaking ? "Pause reading" : "Read aloud")
    }
}

/// The player shown at the bottom of a tab while something is being read.
struct ReadAloudBar: View {
    @ObservedObject private var player = ReadAloudPlayer.shared
    @State private var expanded = false

    var body: some View {
        if let confirmation = player.confirmation {
            HStack {
                Label(confirmation.label, systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.green).lineLimit(2)
                Spacer()
                Button("Undo", action: confirmation.undo).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal).padding(.vertical, 8)
            .background(.regularMaterial)
        }
        if player.isActive {
            VStack(spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button { player.stop() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .foregroundStyle(.secondary).accessibilityLabel("Stop reading")
                }
                if player.phase == .ready, let caption = caption {
                    Text(caption)
                        .font(.footnote)
                        .lineLimit(expanded ? 12 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
                        .accessibilityHint(expanded ? "Shows only the current sentence" : "Shows the whole passage")
                }
                if player.phase == .ready {
                    ProgressView(value: player.progress)
                    HStack(spacing: 32) {
                        Button { player.skip(-1) } label: { Image(systemName: "backward.end") }
                            .accessibilityLabel("Previous passage")
                        Button { player.toggle() } label: {
                            Image(systemName: player.speaking ? "pause.fill" : "play.fill").font(.title2)
                        }.accessibilityLabel(player.speaking ? "Pause" : "Play")
                        Button { player.skip(1) } label: { Image(systemName: "forward.end") }
                            .accessibilityLabel("Next passage")
                        settings
                    }
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal).padding(.vertical, 8)
            .background(.regularMaterial)
        }
    }

    /// The sentence being read (or the whole passage when expanded), with the current word bold and tinted.
    private var caption: AttributedString? {
        guard let current = player.sentence, current.chunk < player.displayChunks.count,
              current.chunk < player.sentenceMap.count, current.index < player.sentenceMap[current.chunk].count
        else { return nil }
        let passage = player.displayChunks[current.chunk] as NSString
        let sentence = player.sentenceMap[current.chunk][current.index].display
        let shown = expanded ? NSRange(location: 0, length: passage.length) : sentence
        let text = NSMutableAttributedString(string: passage.substring(with: shown))
        if expanded {
            text.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.18),
                              range: NSRange(location: sentence.location, length: sentence.length))
        }
        if let word = player.word, NSLocationInRange(word.location, shown), NSMaxRange(word) <= NSMaxRange(shown) {
            let local = NSRange(location: word.location - shown.location, length: word.length)
            text.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .footnote).withBold(), range: local)
            text.addAttribute(.foregroundColor, value: UIColor.systemBlue, range: local)
        }
        return try? AttributedString(text, including: \.uiKit)
    }

    private var status: String {
        switch player.phase {
        case .idle: return ""
        case .loading: return "Preparing text…"
        case .failed(let message): return message
        case .ready: return "Passage \(player.chunkIndex + 1) of \(player.chunks.count) · \(player.voiceName)"
        }
    }

    private var settings: some View {
        Menu {
            Picker("Speed", selection: $player.speed) {
                ForEach(ReadAloudVoices.speeds, id: \.self) { Text(ReadAloudVoices.speedLabel($0)).tag($0) }
            }
            Picker("Voice", selection: $player.voiceID) {
                Text("Best available").tag("")
                ForEach(ReadAloudVoices.available(), id: \.identifier) { voice in
                    Text("\(voice.name) (\(voice.language)) · \(ReadAloudVoices.qualityName(voice))").tag(voice.identifier)
                }
            }
            Toggle("Check off when finished", isOn: $player.autoCheckOff)
            if !ReadAloudVoices.hasNaturalVoice {
                Text("For a natural voice, download an Enhanced or Premium English voice in Settings › Accessibility › Spoken Content › Voices.")
            }
        } label: {
            Text(ReadAloudVoices.speedLabel(player.speed)).font(.subheadline.monospacedDigit())
        }
        .accessibilityLabel("Speed and voice")
    }
}

extension View {
    /// Shows the read-aloud player above the tab bar on every screen of a navigation stack.
    func readAloudBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { VStack(spacing: 0) { ReadAloudBar() } }
    }
}

/// The PDF lines of the sentence being read, for the reader that shows this reading.
struct ReadAloudHighlight: Equatable {
    struct Box: Equatable {
        let page: Int  // Zero-based.
        let rect: CGRect
    }
    let key: String
    let boxes: [Box]
    let serial: Int
}

/// What a reading checks off when read aloud to the end. `mark` returns false when its guards
/// (today's assignment, the active profile) no longer hold.
struct ReadAloudCheckoff {
    let label: String
    let isDone: () -> Bool
    let mark: () -> Bool
    let unmark: () -> Void
}

private extension UIFont {
    func withBold() -> UIFont {
        fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: pointSize) } ?? self
    }
}
