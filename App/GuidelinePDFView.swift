import PDFKit
import SwiftUI

enum GuidelinePDFLibrary {
    static let sections: [String: GuidelinePDFLocation] = {
        let editions = ["guideline-sections", "consensus-sections", "udmi-sections", "update-sections"].compactMap {
            BundledJSON.resource($0, as: [String: GuidelinePDFLocation].self)
        }
        return editions.reduce(into: [:]) { $0.merge($1) { _, added in added } }
    }()

    static func file(for title: String) -> URL? {
        Bundle.main.url(forResource: title, withExtension: "pdf", subdirectory: "GuidelinePDFs")
            ?? Bundle.main.url(forResource: title, withExtension: "pdf")
    }
}

struct GuidelineReaderCheckoff {
    let done: Bool
    let toggle: () -> Void
    /// For read aloud: today's current state, and marking done (false when today's assignment or profile changed).
    var isDone: (() -> Bool)? = nil
    var mark: (() -> Bool)? = nil
    var unmark: (() -> Void)? = nil

    func readAloud(_ label: String) -> ReadAloudCheckoff? {
        guard let isDone, let mark, let unmark else { return nil }
        return ReadAloudCheckoff(label: label, isDone: isDone, mark: mark, unmark: unmark)
    }
}

struct GuidelinePDFReader: View {
    @Environment(\.dismiss) private var dismiss
    let item: GuidelineSection
    let url: URL
    let location: GuidelinePDFLocation?
    var visual: GuidelineVisual? = nil
    var checkoff: GuidelineReaderCheckoff? = nil
    @ViewState private var returnToSection = 0
    @ViewState private var pageLayout = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// On iPhone a section reads as one column, top to bottom. iPad and Mac keep the page.
    private var canUseColumns: Bool { sizeClass == .compact && visual == nil && location != nil }
    private var columnLayout: Bool { canUseColumns && !pageLayout }

    /// The following headings in this PDF, where the reading stops (and can continue).
    private var stops: [GuidelineColumnReader.Stop] {
        guard let index = GuidelineSection.all.firstIndex(where: { $0.id == item.id }) else { return [] }
        return GuidelineSection.all.dropFirst(index + 1)
            .filter { $0.pdfTitle == item.pdfTitle }
            .compactMap { next in GuidelinePDFLibrary.sections[next.id].map { .init(title: next.section, location: $0) } }
            .filter { (location.map(GuidelineColumnReader.order) ?? []).lexicographicallyPrecedes(GuidelineColumnReader.order($0.location)) }
            .prefix(8).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.pdfTitle).font(.caption).foregroundStyle(.secondary)
                Text(visual.map { $0.title.isEmpty ? $0.label : "\($0.label) · \($0.title)" } ?? item.section).font(.headline)
                Text(location.map { "PDF page \($0.page)" } ?? "Section page unverified for this older reading").font(.caption).foregroundStyle(.secondary)
                if let reference = item.currentMIReference, let currentPDF = GuidelinePDFLibrary.file(for: reference.pdfTitle) {
                    NavigationLink("Current MI definition · Fifth UDMI") {
                        GuidelinePDFReader(item: reference, url: currentPDF, location: GuidelinePDFLibrary.sections[reference.id])
                    }.font(.subheadline)
                }
                if visual == nil && checkoff != nil,
                   let index = GuidelineSection.all.firstIndex(where: { $0.id == item.id }),
                   let next = GuidelineSection.all.dropFirst(index + 1).first(where: { $0.pdfTitle == item.pdfTitle }) {
                    Text("Stop before \(next.section)").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal).padding(.bottom, 8)
            Divider()
            if columnLayout, let location {
                GuidelineColumnReader(url: url, start: location, stops: stops, returnToSection: returnToSection,
                                      readAloudKey: "guideline:" + item.id)
            } else {
                SectionPDFView(url: url, location: location, returnToSection: returnToSection, fitPageWidth: visual != nil,
                               readAloudKey: visual == nil ? "guideline:" + item.id : nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let checkoff {
                Button(checkoff.done ? "Undo checkoff" : "Mark done and return") {
                    checkoff.toggle()
                    dismiss()
                }.buttonStyle(.borderedProminent)
                    .padding(8).frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .navigationTitle(visual?.label ?? "Guideline PDF")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let location, visual == nil {
                ReadAloudButton(title: item.section, key: "guideline:" + item.id,
                                checkoff: checkoff?.readAloud(item.section)) { [url, stop = readAloudStop] in
                    try await ReadAloudSource.pdf(url, start: location, stop: stop)
                }
            }
            if canUseColumns {
                Button { pageLayout.toggle() } label: {
                    Image(systemName: pageLayout ? "text.justify.leading" : "doc.richtext")
                }.accessibilityLabel(pageLayout ? "Show as one column" : "Show original page layout")
            }
            if location != nil {
                Button { returnToSection += 1 } label: { Image(systemName: "scope") }
                    .accessibilityLabel(visual.map { "Return to \($0.label)" } ?? "Return to assigned section")
            }
        }
    }

    /// Read aloud stops at the next section of the same document, in reading order (as the one-column reader does).
    private var readAloudStop: GuidelinePDFLocation? { stops.first?.location }
}

extension SectionPDFView.Reader: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct SectionPDFView: UIViewControllerRepresentable {
    let url: URL
    let location: GuidelinePDFLocation?
    let returnToSection: Int
    var fitPageWidth = false
    /// The read-aloud key of this reading; its spoken sentence is highlighted while it plays.
    var readAloudKey: String? = nil
    /// Maps a spoken line's page in the read-aloud source to this document, when they differ (echo segment composite).
    var highlightPage: ((Int) -> Int?)? = nil
    @ObservedObject private var player = ReadAloudPlayer.shared

    func makeUIViewController(context: Context) -> Reader {
        Reader(url: url, location: location, fitPageWidth: fitPageWidth)
    }
    func updateUIViewController(_ reader: Reader, context: Context) {
        if reader.lastRequest != returnToSection {
            reader.lastRequest = returnToSection
            reader.goToSection()
        }
        var spoken = readAloudKey.flatMap { player.highlight(for: $0) }
        if let map = highlightPage, let highlight = spoken {
            spoken = ReadAloudHighlight(key: highlight.key, boxes: highlight.boxes.compactMap { box in
                map(box.page).map { ReadAloudHighlight.Box(page: $0, rect: box.rect) }
            }, serial: highlight.serial)
        }
        reader.show(spoken, passage: player.chunkIndex)
    }

    final class Reader: UIViewController {
        let url: URL
        let location: GuidelinePDFLocation?
        let fitPageWidth: Bool
        let pdf = PDFView()
        var lastRequest = 0
        private var didOpen = false
        private var heading: PDFSelection?
        private var shownSerial: Int?
        private var userScrolled = (at: Date.distantPast, passage: -1)

        init(url: URL, location: GuidelinePDFLocation?, fitPageWidth: Bool) {
            self.url = url
            self.location = location
            self.fitPageWidth = fitPageWidth
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            let number = location?.page ?? 1
            guard let document = PDFDocument(url: url), number > 0, number <= document.pageCount else {
                let message = UILabel()
                message.text = "This section could not be opened in the local PDF."
                message.textAlignment = .center
                message.numberOfLines = 0
                view = message
                return
            }
            pdf.displayMode = .singlePageContinuous
            pdf.displayDirection = .vertical
            pdf.displayBox = .cropBox
            pdf.autoScales = true
            pdf.document = document
            let pan = UIPanGestureRecognizer(target: self, action: #selector(userPanned))
            pan.cancelsTouchesInView = false
            pan.delegate = self
            pdf.addGestureRecognizer(pan)
            view = pdf
        }

        private var passage = -1
        @objc private func userPanned() { userScrolled = (Date(), passage) }

        /// Tints the lines of the sentence being read and keeps them in view, unless the reader scrolled
        /// in the last 8 seconds of this passage.
        func show(_ highlight: ReadAloudHighlight?, passage: Int) {
            self.passage = passage
            guard highlight?.serial != shownSerial, let document = pdf.document else { return }
            shownSerial = highlight?.serial
            let spoken: [PDFSelection] = (highlight?.boxes ?? []).compactMap { box in
                guard let page = document.page(at: box.page), let selection = page.selection(for: box.rect) else { return nil }
                selection.color = UIColor.systemBlue.withAlphaComponent(0.25)
                return selection
            }
            pdf.highlightedSelections = (heading.map { [$0] } ?? []) + spoken
            guard let first = highlight?.boxes.first, let page = document.page(at: first.page) else { return }
            let following = Date().timeIntervalSince(userScrolled.at) > 8 || userScrolled.passage != passage
            let onScreen = pdf.convert(first.rect, from: page)
            guard following, !pdf.bounds.insetBy(dx: 0, dy: 40).contains(onScreen) else { return }
            pdf.go(to: first.rect.insetBy(dx: 0, dy: -pdf.bounds.height * 0.3 / max(pdf.scaleFactor, 0.1)), on: page)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !didOpen, pdf.bounds.width > 0, pdf.bounds.height > 0, pdf.document != nil else { return }
            didOpen = true
            goToSection()
        }

        func goToSection() {
            guard let location, let page = pdf.document?.page(at: location.page - 1) else { return }
            pdf.go(to: page)
            let h = location.heading
            guard h.count == 4 else { return }
            let box = page.bounds(for: .cropBox)
            let rect = CGRect(x: box.minX + h[0] * box.width, y: box.maxY - h[3] * box.height,
                              width: (h[2] - h[0]) * box.width, height: (h[3] - h[1]) * box.height)
            if let selection = page.selection(for: rect.insetBy(dx: -1, dy: -1)) {
                selection.color = UIColor.systemYellow.withAlphaComponent(0.42)
                heading = selection
                pdf.highlightedSelections = [selection]
            }
            userScrolled = (.distantPast, -1)
            shownSerial = nil
            // Open a journal column at reading size. Wider headings keep their full width.
            let margin = box.width * 0.025
            if fitPageWidth && page.rotation % 180 != 0 {
                let scale = pdf.bounds.width / box.height
                pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.scaleFactorForSizeToFit, scale))
                pdf.go(to: rect.insetBy(dx: -margin, dy: -margin), on: page)
                return
            }
            let readingWidth = fitPageWidth ? box.width : min(box.width, max(box.width * 0.49, rect.width + 2 * margin))
            let scale = pdf.bounds.width / readingWidth
            pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.scaleFactorForSizeToFit, scale))
            let leadingEdge = min(max(box.minX, rect.minX - margin), box.maxX - readingWidth)
            let top = location.startTop.map { box.maxY - $0 * box.height } ?? rect.maxY
            let start = CGPoint(x: leadingEdge, y: min(box.maxY, top + margin))
            pdf.go(to: PDFDestination(page: page, at: start))
        }
    }
}

/// The assigned section on a phone: each journal column stacked top to bottom at screen width,
/// from the section heading to the next one. Tap a table or figure to zoom it.
struct GuidelineColumnReader: View {
    struct Stop {
        let title: String
        let location: GuidelinePDFLocation
    }

    let url: URL
    let start: GuidelinePDFLocation
    let stops: [Stop]
    let returnToSection: Int
    var readAloudKey: String? = nil
    @ObservedObject private var player = ReadAloudPlayer.shared
    @State private var userScrolled = (at: Date.distantPast, passage: -1)
    @Environment(\.displayScale) private var displayScale
    @ViewState private var document: PDFDocument?
    @ViewState private var strips: [GuidelineColumnStrip]?
    @ViewState private var extraSections = 0
    @ViewState private var zoomed: GuidelineColumnStrip?

    /// Reading order of a heading: page, then column, then from the top.
    static func order(_ location: GuidelinePDFLocation) -> [CGFloat] {
        let h = location.heading
        guard h.count == 4 else { return [CGFloat(location.page), 0, 0] }
        return [CGFloat(location.page), h[0] > 0.45 ? 1 : 0, h[1]]
    }

    private var stop: Stop? { stops.indices.contains(extraSections) ? stops[extraSections] : nil }

    private var spoken: ReadAloudHighlight? { readAloudKey.flatMap { player.highlight(for: $0) } }

    /// Tints the lines of the sentence being read on this strip.
    @ViewBuilder private func spokenOverlay(_ strip: GuidelineColumnStrip, width: CGFloat) -> some View {
        let scale = width / max(strip.rect.width, 1)
        let boxes = (spoken?.boxes ?? []).filter { $0.page == strip.page && $0.rect.intersects(strip.rect) }
        ForEach(Array(boxes.enumerated()), id: \.offset) { index, box in
            let r = box.rect.intersection(strip.rect)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.blue.opacity(0.25))
                .frame(width: r.width * scale + 4, height: r.height * scale + 2)
                .id(box == spoken?.boxes.first ? "spoken-line" : "spoken-\(strip.id)-\(index)")
                .padding(.leading, max(0, (r.minX - strip.rect.minX) * scale - 2))
                .padding(.top, max(0, (strip.rect.maxY - r.maxY) * scale - 1))
                .allowsHitTesting(false)
        }
    }

    /// Keeps the spoken line in view, unless the reader scrolled in the last 8 seconds of this passage.
    private func follow(_ proxy: ScrollViewProxy) {
        guard let box = spoken?.boxes.first, let strips,
              let strip = strips.first(where: { $0.page == box.page && $0.rect.insetBy(dx: -2, dy: -2).contains(CGPoint(x: box.rect.midX, y: box.rect.midY)) })
        else { return }
        guard Date().timeIntervalSince(userScrolled.at) > 8 || userScrolled.passage != player.chunkIndex else { return }
        // Bring the strip in (it may not be laid out yet), then put the spoken line a third of the way down,
        // clear of the player bar.
        let fraction = min(0.9, max(0.1, (strip.rect.maxY - box.rect.midY) / max(strip.rect.height, 1)))
        proxy.scrollTo(strip.id, anchor: UnitPoint(x: 0.5, y: fraction))
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo("spoken-line", anchor: UnitPoint(x: 0.5, y: 0.3)) }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 16
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Color.clear.frame(height: 0).id("top")
                        if let document, let strips {
                            if strips.isEmpty {
                                Text("This section could not be laid out for the phone. Use the page layout button above.")
                                    .font(.footnote).foregroundStyle(.secondary).padding()
                            }
                            ForEach(strips) { strip in
                                if let page = document.page(at: strip.page) {
                                    GuidelineStripImage(page: page, strip: strip, width: width, scale: displayScale)
                                        .overlay(alignment: .topLeading) { spokenOverlay(strip, width: width) }
                                        .overlay(alignment: .topTrailing) {
                                            if strip.fullWidth {
                                                Image(systemName: "plus.magnifyingglass")
                                                    .font(.footnote).padding(6)
                                                    .background(.regularMaterial, in: Circle()).padding(4)
                                                    .accessibilityHidden(true)
                                            }
                                        }
                                        .onTapGesture { if strip.fullWidth { zoomed = strip } }
                                        .accessibilityAddTraits(strip.fullWidth ? .isButton : [])
                                        .accessibilityLabel(strip.fullWidth ? "Table or figure. Double tap to zoom." : "Guideline text, PDF page \(strip.page + 1)")
                                }
                            }
                            footer
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 8)
                }
                .background(Color(.secondarySystemBackground))
                .onChange(of: returnToSection) { _, _ in
                    userScrolled = (.distantPast, -1)
                    withAnimation { proxy.scrollTo("top", anchor: .top) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                    userScrolled = (Date(), player.chunkIndex)
                })
                .onChange(of: spoken?.serial) { _, _ in follow(proxy) }
            }
        }
        .task(id: extraSections) { await load() }
        .sheet(item: $zoomed) { strip in
            if let page = document?.page(at: strip.page) {
                NavigationStack {
                    GuidelineZoomedStrip(page: page, strip: strip)
                        .navigationTitle("PDF page \(strip.page + 1)").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Done") { zoomed = nil } }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let stop {
                Text("End of this reading. Next heading: \(stop.title)")
                    .font(.footnote).foregroundStyle(.secondary)
                if stops.indices.contains(extraSections + 1) {
                    Button("Keep reading into \(stop.title)") { extraSections += 1 }
                        .font(.subheadline)
                }
            } else {
                Text("Showing the next pages of this document. Use the page layout button for the rest.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 12).padding(.bottom, 60)
    }

    private func load() async {
        let url = url, start = start, stop = stop
        let result: (PDFDocument?, [GuidelineColumnStrip]) = await withCheckedContinuation { done in
            GuidelineStripRenderer.queue.async {
                guard let document = PDFDocument(url: url) else { return done.resume(returning: (nil, [])) }
                var end: GuidelineColumnFlow.Stop?
                if let stop, let page = document.page(at: stop.location.page - 1),
                   let heading = GuidelineColumnFlow.heading(stop.location, on: page) {
                    end = .init(page: stop.location.page - 1, heading: heading)
                }
                done.resume(returning: (document, GuidelineColumnFlow.strips(document: document, start: start, stop: end)))
            }
        }
        document = result.0
        strips = result.1
    }
}

enum GuidelineStripRenderer {
    static let queue = DispatchQueue(label: "OnTrack.GuidelineStrips", qos: .userInitiated)

    static func render(page: PDFPage, strip: GuidelineColumnStrip, width: CGFloat, scale: CGFloat) async -> UIImage? {
        await withCheckedContinuation { done in
            queue.async {
                let height = (strip.rect.height * width / strip.rect.width).rounded(.up)
                guard width > 0, height > 0 else { return done.resume(returning: nil) }
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                format.opaque = true
                let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
                    GuidelineColumnFlow.draw(strip, of: page, width: width, in: context.cgContext)
                }
                done.resume(returning: image)
            }
        }
    }
}

private struct GuidelineStripImage: View {
    let page: PDFPage
    let strip: GuidelineColumnStrip
    let width: CGFloat
    let scale: CGFloat
    @ViewState private var image: UIImage?

    var body: some View {
        let height = max(1, strip.rect.height * width / strip.rect.width)
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().interpolation(.high) }
        }
        .frame(width: max(1, width), height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: width) {
            // Full-width tables render sharper so they stay legible when zoomed in the sheet.
            image = await GuidelineStripRenderer.render(page: page, strip: strip, width: width, scale: scale)
        }
        .onDisappear { image = nil }
    }
}

/// A table or figure that spans both columns, zoomable with a pinch, the only place the
/// phone reader pans sideways.
private struct GuidelineZoomedStrip: UIViewRepresentable {
    let page: PDFPage
    let strip: GuidelineColumnStrip

    func makeUIView(context: Context) -> PDFView {
        let pdf = PDFView()
        let document = PDFDocument()
        if let copy = page.copy() as? PDFPage {
            copy.setBounds(strip.rect, for: .cropBox)
            document.insert(copy, at: 0)
        }
        pdf.document = document
        pdf.displayMode = .singlePage
        pdf.displayBox = .cropBox
        pdf.autoScales = true
        pdf.backgroundColor = .systemBackground
        return pdf
    }

    func updateUIView(_ pdf: PDFView, context: Context) {}
}
