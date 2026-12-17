import AVFoundation
import SwiftUI

struct AssignedPodcastPlayer: View {
    @EnvironmentObject private var store: Store
    let part: PodcastPart
    let episode: CatalogEpisode
    let day: Date
    @StateObject private var playback = SegmentPlayer()

    var body: some View {
        List {
            Section {
                Text(part.title).font(.headline)
                LabeledContent("Assigned segment", value: part.rangeText)
                ProgressView(value: max(0, playback.cursor - Double(part.start)),
                             total: Double(max(1, part.stop - part.start)))
                LabeledContent("Playback position", value: PodcastPart.clock(max(part.start, Int(playback.cursor))))
                if store.state.isDone(.podcast, on: day) {
                    Label("Podcast checked off", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button(playback.playing ? "Pause" : "Play assigned segment") {
                        if !playback.playing {
                            store.edit {
                                let progress = $0.playbackProgress(for: part, on: day)
                                $0.savePodcastPlayback(progress, on: day)
                            }
                        }
                        playback.toggle()
                    }
                        .disabled(!playback.ready)
                }
                if let error = playback.error { Text(error).foregroundStyle(.secondary) }
            }
            Section {
                Text(playback.transcriptMessage).foregroundStyle(.secondary)
                if !playback.commercials.isEmpty {
                    Toggle("Skip transcript-identified promotions", isOn: $playback.skipCommercials)
                    ForEach(Array(playback.commercials.enumerated()), id: \.offset) { _, commercial in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(PodcastPart.clock(Int(commercial.start)) + "–" + PodcastPart.clock(Int(commercial.end)))
                                .font(.subheadline.monospacedDigit())
                            Text(commercial.evidence).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if playback.skippedSeconds > 0 {
                    Text("Skipped promotions: " + PodcastPart.clock(Int(playback.skippedSeconds)))
                }
                if let source = playback.transcriptSource { Link("View transcript", destination: source) }
            } header: {
                Text("Commercials")
            } footer: {
                Text("Only clear, timestamped promotions are skipped. Uncertain passages remain. Skipping applies in On Track; inserted ads can shift publisher timestamps.")
            }
            if let link = episode.playbackLink(startingAt: part.start) {
                Section {
                    Link(link.title, destination: link.url)
                } footer: {
                    Text("When listening in another app, use the manual checkoff in On Track.")
                }
            }
        }
        .navigationTitle("Podcast segment")
        .task { [store] in
            var resolved = episode
            if episode.transcripts == nil || episode.playableAudio == nil,
               let feed = PodcastCatalog.feed(named: episode.show) {
                let items = await EpisodeFeedParser.read(feed)
                if let found = items.first(where: { $0.id == episode.id }) {
                    resolved = found
                }
            }
            let review = await PodcastTranscriptLoader.review(resolved)
            let audio = resolved.playableAudio ?? episode.playableAudio
            guard !Task.isCancelled else { return }
            guard let audio else {
                playback.error = "Audio for this segment is unavailable in On Track."
                return
            }
            let owner = store.state.owner
            let progress = store.state.playbackProgress(for: part, on: day)
            playback.prepare(audio: audio, progress: progress, review: review) { [weak store] progress, end in
                store?.edit {
                    guard $0.owner == owner else { return }
                    $0.savePodcastPlayback(progress, on: day, end: end)
                }
            }
        }
        .onDisappear { playback.stop() }
        .onChange(of: store.state.isDone(.podcast, on: day)) { _, done in
            if done { playback.stop() }
        }
    }
}

private final class SegmentPlayer: ObservableObject {
    @Published var ready = false
    @Published var playing = false
    @Published var cursor = 0.0
    @Published var error: String?
    @Published var transcriptMessage = "Checking for a transcript…"
    @Published var transcriptSource: URL?
    @Published var commercials: [PodcastCommercial] = []
    @Published var skipCommercials = true
    @Published var skippedSeconds = 0.0
    private let player = AVPlayer()
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var status: NSKeyValueObservation?
    private var progress: PodcastPlaybackProgress?
    private var seeking = false
    private var lastPosition = 0.0
    private var lastUptime = 0.0
    private var checkpoint = 0.0
    private var publish: ((PodcastPlaybackProgress, Double?) -> Void)?

    func prepare(audio: URL, progress: PodcastPlaybackProgress, review: PodcastTranscriptReview,
                 publish: @escaping (PodcastPlaybackProgress, Double?) -> Void) {
        self.progress = progress
        transcriptMessage = review.message
        transcriptSource = review.source
        commercials = review.commercials
        skippedSeconds = progress.skippedCommercialSeconds ?? 0
        self.publish = publish
        checkpoint = progress.cursor
        cursor = progress.cursor
        let item = AVPlayerItem(url: audio)
        player.replaceCurrentItem(with: item)
        status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                if item.status == .failed {
                    self.error = "This audio could not be played."
                    self.playing = false
                } else if item.status == .readyToPlay {
                    if let end = review.lastCueEnd, item.duration.seconds.isFinite,
                       abs(item.duration.seconds - end) > 15, !self.commercials.isEmpty {
                        self.skipCommercials = false
                        self.commercials = []
                        self.transcriptMessage = "Transcript timing differs from this audio version; automatic skipping is unavailable."
                    }
                    self.ready = true
                }
            }
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                   queue: .main) { [weak self] time in
            self?.observe(time.seconds)
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: item, queue: .main) { [weak self] _ in
            guard let self, let duration = self.player.currentItem?.duration.seconds else { return }
            self.observe(self.player.currentTime().seconds, end: duration)
        }
    }

    func toggle() {
        if playing {
            player.pause()
            playing = false
            save()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            self.error = "Audio could not start. Try again."
            return
        }
        let start = CMTime(seconds: cursor, preferredTimescale: 600)
        playing = true
        seeking = true
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seeking = false
                guard self.playing else { return }
                guard finished else { self.playing = false; return }
                self.lastPosition = start.seconds
                self.lastUptime = ProcessInfo.processInfo.systemUptime
                if !self.skipPromotionIfNeeded() { self.player.play() }
            }
        }
    }

    private func observe(_ time: Double, end: Double? = nil) {
        guard playing, !seeking, var progress, time.isFinite else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        progress.observe(from: lastPosition, to: time, elapsed: uptime - lastUptime)
        lastPosition = time
        lastUptime = uptime
        cursor = progress.cursor
        self.progress = progress
        if progress.finished || end.map(progress.reachedEpisodeEnd) == true {
            player.pause()
            playing = false
            save(end: end)
        } else if !skipPromotionIfNeeded(), cursor - checkpoint >= 10 {
            save()
        }
    }

    @discardableResult
    private func skipPromotionIfNeeded() -> Bool {
        guard playing, !seeking, skipCommercials, let progress,
              let commercial = commercials.first(where: { $0.start <= progress.cursor && progress.cursor < $0.end }),
              let item = player.currentItem else { return false }
        let target = min(commercial.end, Double(progress.part.stop))
        // A transcript from a different audio cut must not seek beyond this actual item.
        if item.duration.seconds.isFinite, target > item.duration.seconds { return false }
        player.pause()
        seeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                self.seeking = false
                guard finished, var updated = self.progress,
                      updated.skipCommercial(commercial, landedAt: self.player.currentTime().seconds) else {
                    self.skipCommercials = false
                    self.transcriptMessage = "Commercial skipping paused because the seek could not be verified."
                    self.playing = false
                    return
                }
                self.progress = updated
                self.cursor = updated.cursor
                self.skippedSeconds = updated.skippedCommercialSeconds ?? 0
                self.lastPosition = updated.cursor
                self.lastUptime = ProcessInfo.processInfo.systemUptime
                if updated.finished { self.playing = false }
                self.save()
                if self.playing { self.player.play() }
            }
        }
        return true
    }

    private func save(end: Double? = nil) {
        guard let progress, progress.cursor > checkpoint || end != nil else { return }
        checkpoint = progress.cursor
        publish?(progress, end)
    }

    func stop() {
        player.pause()
        playing = false
        save()
        if let observer { player.removeTimeObserver(observer); self.observer = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        status = nil
        player.replaceCurrentItem(with: nil)
        ready = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
