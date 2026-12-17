import AVFoundation
import AVKit
import CoreImage
import ImageIO
import SwiftUI
import UIKit
import Vision

/// Renders the growth time-lapse on this device: every day from the first scan to the latest gets equal screen time,
/// stamped with the date and gestational age. Nothing leaves the device unless the owner shares the file.
enum GrowthVideoRenderer {
    static let size = CGSize(width: 1080, height: 1350)
    static let fps = 30
    private static let picture = CGRect(x: 0, y: 0, width: 1080, height: 1080)

    struct Options: Equatable {
        var pacing: GrowthTimelapse.Pacing = .blend
        var daysPerSecond: Double = 4
        var align = true
    }

    static func outputURL() throws -> URL { try ScanLibrary.folder().appending(path: "GrowthVideo.mp4") }

    /// Seconds the finished video will run, including the opening and closing holds.
    static func duration(days: Int, options: Options) -> Double {
        guard days > 0 else { return 0 }
        let perDay = GrowthTimelapse.framesPerDay(fps: fps, daysPerSecond: options.daysPerSecond)
        return Double(days * perDay + fps + 2 * fps) / Double(fps)
    }

    static func render(_ family: FamilyPregnancy, options: Options, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let steps = GrowthTimelapse.days(family, pacing: options.pacing)
        let keyframes = GrowthTimelapse.keyframes(family)
        guard !steps.isEmpty else { throw CocoaError(.fileNoSuchFile) }

        // One square, letterboxed picture per scan, then optional line-up of each scan with the one before.
        var pictures: [String: CGImage] = [:]
        for scan in keyframes {
            if let image = await sourceImage(scan), let fitted = fit(image) { pictures[scan.id] = fitted }
        }
        var offsets: [String: CGPoint] = [:]
        if options.align {
            var total = CGPoint.zero
            var previous: CGImage?
            for scan in keyframes {
                guard let image = pictures[scan.id] else { continue }
                if let previous, let shift = shift(of: image, onto: previous) {
                    let limit = picture.width * 0.15
                    total = CGPoint(x: min(max(total.x + shift.x, -limit), limit), y: min(max(total.y + shift.y, -limit), limit))
                }
                offsets[scan.id] = total
                previous = image
            }
        }

        let url = try outputURL()
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let perDay = GrowthTimelapse.framesPerDay(fps: fps, daysPerSecond: options.daysPerSecond)
        var plan: [(GrowthTimelapse.Step, Double)] = []
        if let first = steps.first { plan += Array(repeating: (first, 0), count: fps) }
        for step in steps {
            for i in 0..<perDay {
                let t = perDay == 1 ? 0 : Double(i) / Double(perDay)
                plan.append((step, step.mixStart + (step.mixEnd - step.mixStart) * t))
            }
        }
        if let last = steps.last { plan += Array(repeating: (last, 0), count: 2 * fps) }

        let twins = family.twins
        for (index, (step, mix)) in plan.enumerated() {
            if Task.isCancelled {
                writer.cancelWriting()
                throw CancellationError()
            }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            let day = FamilyPregnancy.date(step.key)
            let age = day.flatMap { family.status(on: $0) }.flatMap { $0.remaining >= -21 ? $0 : nil }
            draw(into: buffer, step: step, mix: mix, pictures: pictures, offsets: offsets, day: day, age: age, twins: twins)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
            if index % 15 == 0 { await progress(Double(index) / Double(plan.count)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        await progress(1)
        return url
    }

    // MARK: Frames

    private static func sourceImage(_ scan: PregnancyScan) async -> CGImage? {
        guard let url = try? ScanLibrary.url(scan) else { return nil }
        if scan.video {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1600, height: 1600)
            let length = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            // The middle of a sweep is usually the clearest view of the clip.
            return try? await generator.image(at: CMTime(seconds: max(0, length / 2), preferredTimescale: 600)).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ] as CFDictionary)
    }

    /// Fits the scan inside the square picture area on black, keeping its proportions.
    private static func fit(_ image: CGImage) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: picture.size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(picture)
            let scale = min(picture.width / CGFloat(image.width), picture.height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            UIImage(cgImage: image).draw(in: CGRect(x: (picture.width - w) / 2, y: (picture.height - h) / 2, width: w, height: h))
        }
        return rendered.cgImage
    }

    /// How far `image` must move (UIKit points) to sit over `reference`, or nil when Vision can't tell.
    private static func shift(of image: CGImage, onto reference: CGImage) -> CGPoint? {
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: image)
        try? VNImageRequestHandler(cgImage: reference).perform([request])
        guard let t = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform else { return nil }
        // Vision measures with the origin at the bottom left; flip y for drawing.
        let move = CGPoint(x: t.tx, y: -t.ty)
        return abs(move.x) > picture.width * 0.2 || abs(move.y) > picture.height * 0.2 ? nil : move
    }

    private static func draw(into buffer: CVPixelBuffer, step: GrowthTimelapse.Step, mix: Double,
                             pictures: [String: CGImage], offsets: [String: CGPoint],
                             day: Date?, age: Gestation?, twins: Bool) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }

        UIColor.black.setFill()
        context.fill(CGRect(origin: .zero, size: size))
        func place(_ id: String, alpha: CGFloat) {
            guard let image = pictures[id] else { return }
            let offset = offsets[id] ?? .zero
            UIImage(cgImage: image).draw(in: picture.offsetBy(dx: offset.x, dy: offset.y), blendMode: .normal, alpha: alpha)
        }
        place(step.from, alpha: 1)
        if let to = step.to, mix > 0 { place(to, alpha: CGFloat(mix)) }

        // Stamp: gestational age, date, and a 40-week bar.
        let band = CGRect(x: 0, y: picture.maxY, width: size.width, height: size.height - picture.maxY)
        UIColor(white: 0.06, alpha: 1).setFill()
        context.fill(band)
        let big = UIFont.monospacedDigitSystemFont(ofSize: 96, weight: .bold)
        let small = UIFont.systemFont(ofSize: 40, weight: .medium)
        let headline = age.map { "\($0.week)w \($0.day)d" } ?? ""
        headline.draw(at: CGPoint(x: 60, y: band.minY + 40), withAttributes: [.font: big, .foregroundColor: UIColor.white])
        var details = [day?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()) ?? step.key]
        if twins { details.append("Twins") }
        if step.isScanDay { details.append("Scan") }
        details.joined(separator: "  ·  ").draw(at: CGPoint(x: 64, y: band.minY + 150),
                                               withAttributes: [.font: small, .foregroundColor: UIColor(white: 0.75, alpha: 1)])
        if let age {
            let track = CGRect(x: 60, y: band.maxY - 44, width: size.width - 120, height: 8)
            UIColor(white: 0.25, alpha: 1).setFill()
            UIBezierPath(roundedRect: track, cornerRadius: 4).fill()
            UIColor.systemMint.setFill()
            UIBezierPath(roundedRect: CGRect(x: track.minX, y: track.minY, width: track.width * age.fraction, height: track.height),
                         cornerRadius: 4).fill()
        }
    }
}

struct GrowthVideoView: View {
    @EnvironmentObject var store: Store
    @ViewState private var options = GrowthVideoRenderer.Options()
    @ViewState private var progress: Double?
    @ViewState private var result: URL?
    @ViewState private var player: AVPlayer?
    @ViewState private var failure: String?
    @ViewState private var job: Task<Void, Never>?

    var body: some View {
        let family = store.state.family ?? FamilyPregnancy()
        let scans = GrowthTimelapse.keyframes(family)
        let days = GrowthTimelapse.days(family, pacing: options.pacing).count
        Form {
            Section {
                LabeledContent("Scans used", value: "\(scans.count)")
                LabeledContent("Days covered", value: "\(days)")
                LabeledContent("Length", value: "about \(Int(GrowthVideoRenderer.duration(days: days, options: options).rounded())) s")
                if family.due == nil {
                    Text("Save the due date in Pregnancy plan to stamp each day with the week and day.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("Between scans", selection: $options.pacing) {
                    ForEach(GrowthTimelapse.Pacing.allCases) { Text($0.title).tag($0) }
                }
                Picker("Speed", selection: $options.daysPerSecond) {
                    Text("2 days a second").tag(2.0)
                    Text("4 days a second").tag(4.0)
                    Text("8 days a second").tag(8.0)
                }
                Toggle("Line up scans", isOn: $options.align)
            } footer: {
                Text("Each day gets the same time on screen, so weeks without a scan still pass at an even pace. Line up nudges each scan to match the one before it. Leave a scan out from its detail screen.")
            }
            Section {
                if let progress {
                    ProgressView(value: progress) { Text("Making the video…") }
                    Button("Cancel", role: .cancel) { job?.cancel() }
                } else {
                    Button(result == nil ? "Make video" : "Make it again") { make(family) }
                        .disabled(scans.isEmpty)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            if let result, progress == nil {
                Section {
                    VideoPlayer(player: player)
                        .frame(height: 420)
                        .onAppear { player = AVPlayer(url: result) }
                        .onDisappear { player?.pause() }
                    ShareLink(item: result) { Label("Save or share", systemImage: "square.and.arrow.up") }
                } footer: {
                    Text("Saved on this device only. Use Save or share to put a copy in Photos.")
                }
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Growth time-lapse")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if result == nil, let url = try? GrowthVideoRenderer.outputURL(), FileManager.default.fileExists(atPath: url.path) { result = url }
        }
        .onDisappear { job?.cancel() }
    }

    private func make(_ family: FamilyPregnancy) {
        failure = nil
        player?.pause()
        player = nil
        result = nil
        progress = 0
        let chosen = options
        job = Task { @MainActor in
            defer { progress = nil }
            do {
                let url = try await GrowthVideoRenderer.render(family, options: chosen) { progress = $0 }
                result = url
                player = AVPlayer(url: url)
            } catch is CancellationError {
            } catch {
                failure = "Couldn’t make the video: " + error.localizedDescription
            }
        }
    }
}
