import AVFoundation
import SwiftUI

/// A picture to send family and friends: each scan day's key view, oldest first, labeled with the
/// date and weeks of pregnancy. No names, scanner settings or medical words.
enum DayByDayShare {
    struct Panel: Identifiable {
        let id: String
        let image: UIImage
        let date: String
        let age: String?
    }

    @MainActor
    static func render(_ family: FamilyPregnancy) async -> UIImage? {
        var panels: [Panel] = []
        for day in ScanDay.all(family).reversed() {
            guard let key = day.key(family), let image = await still(key) else { continue }
            let date = FamilyPregnancy.date(day.date)?.formatted(.dateTime.month(.abbreviated).day()) ?? day.date
            panels.append(Panel(id: day.date, image: image, date: date, age: day.age(family).map(spelledOut)))
        }
        guard !panels.isEmpty else { return nil }
        let renderer = ImageRenderer(content: Card(panels: panels, twins: family.twins))
        renderer.scale = 2
        return renderer.uiImage
    }

    /// "6w 1d" -> "6 weeks 1 day"; "6w 0d" -> "6 weeks".
    static func spelledOut(_ label: String) -> String {
        let n = label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard n.count == 2 else { return label }
        let weeks = "\(n[0]) week" + (n[0] == 1 ? "" : "s")
        return n[1] == 0 ? weeks : weeks + " \(n[1]) day" + (n[1] == 1 ? "" : "s")
    }

    /// The scan as a square picture of the middle of the image, where the uterus sits on Butterfly views.
    static func still(_ scan: PregnancyScan) async -> UIImage? {
        guard let url = try? ScanLibrary.url(scan) else { return nil }
        var cg: CGImage?
        if scan.video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1200, height: 1200)
            cg = try? await generator.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)).image
        } else {
            cg = UIImage(contentsOfFile: url.path)?.cgImage
        }
        guard let cg else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let side = min(w, h * 0.55)
        let y = h > w ? min(max(h * 0.48 - side / 2, 0), h - side) : (h - side) / 2
        let rect = CGRect(x: (w - side) / 2, y: y, width: side, height: side).integral
        return cg.cropping(to: rect).map { UIImage(cgImage: $0) }
    }

    struct Card: View {
        let panels: [Panel]
        let twins: Bool
        private let ink = Color(red: 0.24, green: 0.2, blue: 0.18)
        private let soft = Color(red: 0.47, green: 0.41, blue: 0.37)

        var body: some View {
            let columns = panels.count <= 4 ? max(panels.count, 1) : 3
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text(twins ? "Twins, day by day" : "Day by day").font(.system(size: 34, weight: .semibold, design: .rounded))
                    if twins { Text("Two little sacs, side by side").font(.system(size: 18)).foregroundStyle(soft) }
                }
                .foregroundStyle(ink)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(260), spacing: 16), count: columns), spacing: 18) {
                    ForEach(panels) { panel in
                        VStack(spacing: 6) {
                            Image(uiImage: panel.image).resizable().scaledToFill()
                                .frame(width: 260, height: 260).clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(panel.date).font(.system(size: 20, weight: .semibold)).foregroundStyle(ink)
                            if let age = panel.age { Text(age).font(.system(size: 16)).foregroundStyle(soft) }
                        }
                    }
                }
            }
            .padding(28)
            .background(Color(red: 0.98, green: 0.965, blue: 0.94))
        }
    }
}

/// Shows the day-by-day picture with a Share button. Pick a different picture for a day by
/// pressing and holding a scan and choosing Make key view.
struct DayByDayShareView: View {
    @EnvironmentObject var store: Store
    @ViewState private var image: UIImage?
    @ViewState private var loading = true

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Twins, day by day", image: Image(uiImage: image))) {
                        Label("Share picture", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Text("Each day uses its key view. To pick another, open the day, press and hold a scan, and choose Make key view.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if loading {
                    ProgressView().padding(.top, 60)
                } else {
                    ContentUnavailableView("No scans yet", systemImage: "photo")
                }
            }
            .padding()
        }
        .navigationTitle("Day by day")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.state.family?.keyScans ?? [:]) {
            if let family = store.state.family { image = await DayByDayShare.render(family) }
            loading = false
        }
    }
}
