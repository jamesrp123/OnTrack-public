import AVFoundation
import AVKit
import CryptoKit
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Ultrasound images and clips (for example from the Butterfly iQ app) saved with the family pregnancy plan.
// Files stay in the app group container on this device, which iCloud Backup covers. Nothing is uploaded.
enum ScanLibrary {
    static func folder() throws -> URL {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
        else { throw CocoaError(.fileNoSuchFile) }
        let dir = group.appending(path: PregnancyScan.folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ scan: PregnancyScan) throws -> URL { try folder().appending(path: scan.file) }

    private static func thumbURL(_ scan: PregnancyScan) throws -> URL {
        let dir = try folder().appending(path: "thumbs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: scan.id + ".jpg")
    }

    static func isScanFile(_ url: URL) -> Bool { contentType(url).map(isMedia) ?? false }

    private static func contentType(_ url: URL) -> UTType? {
        (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
    }

    private static func isMedia(_ type: UTType) -> Bool { type.conforms(to: .image) || type.conforms(to: .audiovisualContent) }

    /// Copies an image or clip into the scans folder. Returns nil for any other kind of file.
    static func store(_ source: URL, taken: Date? = nil) throws -> PregnancyScan? {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        guard let type = contentType(source), isMedia(type) else { return nil }
        let video = !type.conforms(to: .image)
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = source.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? (video ? "mov" : "png")) : source.pathExtension.lowercased()
        let target = try folder().appending(path: id + "." + ext)
        if !FileManager.default.fileExists(atPath: target.path) {
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        let date = taken ?? (video ? nil : photoDate(data)) ?? fileDate(source) ?? Date()
        return PregnancyScan(id: id, file: target.lastPathComponent, video: video, date: Day.key(date), time: clock(date))
    }

    /// Capture time from an export name such as "2026-12-08_2007_ihdDAP_01.png".
    static func takenFromName(_ name: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        return name.count >= 15 ? formatter.date(from: String(name.prefix(15))) : nil
    }

    static func clock(_ date: Date) -> String {
        let c = Day.cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// SHA-256 of a Photos item's original bytes, the same id `store` gives it.
    static func hash(_ asset: PHAsset) async -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizePhoto || $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .photo || $0.type == .video }) else { return nil }
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: temp, options: options) { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
            let data = try Data(contentsOf: temp, options: .mappedIfSafe)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }

    private static func photoDate(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    private static func fileDate(_ url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate
    }

    /// Copies a Photos library item into the scans folder, dated when it was taken.
    static func store(_ asset: PHAsset) async throws -> PregnancyScan? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizePhoto || $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .photo || $0.type == .video }) else { return nil }
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "-" + resource.originalFilename)
        defer { try? FileManager.default.removeItem(at: temp) }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: temp, options: options) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        return try store(temp, taken: asset.creationDate)
    }

    struct Album: Identifiable { let id: String; let title: String }

    static func albums() -> [Album] {
        var list: [Album] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { album, _, _ in
            list.append(Album(id: album.localIdentifier, title: album.localizedTitle ?? "Untitled album"))
        }
        return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func albumTitle(_ id: String) -> String? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject?.localizedTitle
    }

    static var photosAllowed: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func remove(_ scan: PregnancyScan) {
        if let url = try? url(scan) { try? FileManager.default.removeItem(at: url) }
        if let thumb = try? thumbURL(scan) { try? FileManager.default.removeItem(at: thumb) }
    }

    static func thumbnail(_ scan: PregnancyScan) async -> UIImage? {
        guard let source = try? url(scan), let cache = try? thumbURL(scan) else { return nil }
        if let cached = UIImage(contentsOfFile: cache.path) { return cached }
        var image: CGImage?
        if scan.video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 360, height: 360)
            image = try? await generator.image(at: .zero).image
        } else if let file = CGImageSourceCreateWithURL(source as CFURL, nil) {
            image = CGImageSourceCreateThumbnailAtIndex(file, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 360
            ] as CFDictionary)
        }
        guard let image else { return nil }
        let thumb = UIImage(cgImage: image)
        try? thumb.jpegData(compressionQuality: 0.8)?.write(to: cache, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return thumb
    }
}

extension Store {
    /// Saves shared or opened files (such as Butterfly exports). Returns how many new scans were added.
    @MainActor @discardableResult
    func importScans(from urls: [URL], taken: Date? = nil) -> Int {
        var found: [PregnancyScan] = []
        for url in urls {
            do { if let scan = try ScanLibrary.store(url, taken: taken) { found.append(scan) } }
            catch { saveError = "Couldn’t save the scan: " + error.localizedDescription }
            // Files handed over by “Open in” land in Documents/Inbox; the saved copy replaces them.
            if url.pathComponents.contains("Inbox") { try? FileManager.default.removeItem(at: url) }
        }
        return addScans(found)
    }

    @MainActor
    private func addScans(_ scans: [PregnancyScan], seenAssets: [String] = []) -> Int {
        var added = 0
        guard !scans.isEmpty || !seenAssets.isEmpty else { return 0 }
        edit { state in
            if state.family == nil { state.family = FamilyPregnancy() }
            for scan in scans where state.family?.addScan(scan) == true { added += 1 }
            if !seenAssets.isEmpty {
                let prior = state.family?.scanAlbumSeen ?? []
                state.family?.scanAlbumSeen = prior + seenAssets
            }
        }
        return added
    }

    /// Reads the Mac copies into this app's Documents folder (ScanReads.json, date -> text).
    static let deliveredReadsFile = URL.documentsDirectory.appending(path: "ScanReads.json")

    /// Takes in scan reads delivered from the Mac. Runs when the app becomes active.
    @MainActor
    func importDeliveredReads() {
        guard state.family != nil, let data = try? Data(contentsOf: Self.deliveredReadsFile),
              let incoming = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        var probe = state.family!
        guard probe.mergeDeliveredReads(incoming) else { return }
        edit { _ = $0.family?.mergeDeliveredReads(incoming) }
    }

    /// Key views chosen on the Mac (ScanKeys.json, date -> scan id). A day keeps any key starred here.
    @MainActor
    func importDeliveredKeys() {
        guard let family = state.family,
              let data = try? Data(contentsOf: URL.documentsDirectory.appending(path: "ScanKeys.json")),
              let incoming = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        let ids = Set((family.scans ?? []).map(\.id))
        let fresh = incoming.filter { family.keyScans?[$0.key] == nil && ids.contains($0.value) }
        guard !fresh.isEmpty else { return }
        edit { state in
            if state.family?.keyScans == nil { state.family?.keyScans = [:] }
            for (date, id) in fresh { state.family?.keyScans?[date] = id }
        }
    }

    /// Scans the Mac copies straight into this app's Documents folder, so a study shows up
    /// without waiting for iCloud Photos. Each file is saved like a shared scan, then removed.
    static let deliveredScansFolder = URL.documentsDirectory.appending(path: "DeliveredScans")

    @MainActor
    func importDeliveredScans() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: Self.deliveredScansFolder, includingPropertiesForKeys: nil),
              !files.isEmpty else { return }
        var found: [PregnancyScan] = []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                if let scan = try ScanLibrary.store(url, taken: ScanLibrary.takenFromName(url.lastPathComponent)) { found.append(scan) }
                try? FileManager.default.removeItem(at: url)
            } catch { saveError = "Couldn’t save the scan: " + error.localizedDescription }
        }
        // A fresh phone (Partner's) has no family plan yet; addScans creates it so delivered scans are kept.
        _ = addScans(found)
    }

    /// Imports anything new in the watched Photos album. Runs when the app becomes active.
    @MainActor
    func syncScanAlbum() async {
        guard !ScanAlbumSync.running, let album = state.family?.scanAlbum, ScanLibrary.photosAllowed,
              let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject
        else { return }
        ScanAlbumSync.running = true
        defer { ScanAlbumSync.running = false }
        let seen = Set(state.family?.scanAlbumSeen ?? [])
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
            if !seen.contains(asset.localIdentifier) { assets.append(asset) }
        }
        guard !assets.isEmpty else { return }
        var found: [PregnancyScan] = []
        var taken: [String] = []
        for asset in assets {
            do {
                if let scan = try await ScanLibrary.store(asset) { found.append(scan) }
                taken.append(asset.localIdentifier)
            } catch {
                // Leave it unseen (for example while iCloud Photos is still downloading it) and retry next time.
            }
        }
        guard state.family?.scanAlbum == album else { return }
        _ = addScans(found, seenAssets: taken)
    }

    /// Once: gives scans saved before capture times were kept the time of their Photos item.
    @MainActor
    func fillScanTimes() async {
        guard state.family?.scanTimesFilled != true, state.family?.scans?.contains(where: { $0.time == nil }) == true,
              let album = state.family?.scanAlbum, ScanLibrary.photosAllowed,
              let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject
        else { return }
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in assets.append(asset) }
        var times: [String: String] = [:]
        for asset in assets {
            guard let taken = asset.creationDate, let id = await ScanLibrary.hash(asset) else { continue }
            times[id] = ScanLibrary.clock(taken)
        }
        edit { state in
            guard var scans = state.family?.scans else { return }
            for i in scans.indices where scans[i].time == nil { scans[i].time = times[scans[i].id] }
            state.family?.scans = scans
            state.family?.scanTimesFilled = true
        }
    }
}

private enum ScanAlbumSync { @MainActor static var running = false }

struct PregnancyScansView: View {
    @EnvironmentObject var store: Store
    @ViewState private var picks: [PhotosPickerItem] = []
    @ViewState private var importing = false
    @ViewState private var choosingAlbum = false
    @ViewState private var photosRefused = false

    /// One section per pregnancy week, one row per scan day (newest first).
    private struct WeekGroup: Identifiable { let id: String; let days: [ScanDay] }

    private var weeks: [WeekGroup] {
        guard let family = store.state.family else { return [] }
        var order: [String] = []
        var byWeek: [String: [ScanDay]] = [:]
        for day in ScanDay.all(family) {
            var title = day.date
            if let date = FamilyPregnancy.date(day.date) {
                if let status = family.status(on: date), status.remaining >= -21 {
                    title = "Week \(status.week)"
                } else {
                    title = date.formatted(.dateTime.month(.wide).year())
                }
            }
            if byWeek[title] == nil { order.append(title) }
            byWeek[title, default: []].append(day)
        }
        return order.map { WeekGroup(id: $0, days: byWeek[$0] ?? []) }
    }

    var body: some View {
        let family = store.state.family
        List {
            if weeks.isEmpty {
                Section {
                    Text(importing ? "Saving…" : "No scans yet. Share one from Butterfly, or tap + to add from Photos.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    NavigationLink { GrowthVideoView() } label: {
                        Label("Growth time-lapse", systemImage: "film.stack")
                    }
                    NavigationLink { DayByDayShareView() } label: {
                        Label("Share day-by-day picture", systemImage: "square.and.arrow.up")
                    }
                }
            }
            ForEach(weeks) { week in
                Section(week.id) {
                    ForEach(week.days) { day in
                        NavigationLink { ScanDayView(date: day.date) } label: {
                            ScanDayRow(day: day, family: family, age: family.flatMap { day.age($0) }, read: family?.reads?[day.date])
                        }
                    }
                }
            }
            Section {
                if let album = family?.scanAlbum {
                    Menu {
                        Button("Choose another album") { chooseAlbum() }
                        Button("Stop watching", role: .destructive) {
                            store.edit { $0.family?.scanAlbum = nil; $0.family?.scanAlbumSeen = nil }
                        }
                    } label: {
                        LabeledContent("Watching album", value: ScanLibrary.albumTitle(album) ?? "Not found")
                    }
                    .tint(.primary)
                } else {
                    Button("Watch a Photos album") { chooseAlbum() }
                }
            } footer: {
                Text("New photos in the album are added when On Track opens. In Butterfly, share de-identified PNG or MP4, not DICOM. Scans stay on this device.")
            }
        }
        .navigationTitle("Scan days")
        .toolbar {
            PhotosPicker(selection: $picks, maxSelectionCount: 30, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                Label("Add from Photos", systemImage: "plus")
            }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            Task { await load(items) }
        }
        .sheet(isPresented: $choosingAlbum) { AlbumChooser().environmentObject(store) }
        .alert("On Track needs access to Photos to watch an album", isPresented: $photosRefused) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            Button("Cancel", role: .cancel) {}
        }
        .task { store.importDeliveredScans(); store.importDeliveredReads(); store.importDeliveredKeys(); await store.syncScanAlbum(); await store.fillScanTimes() }
    }

    private func chooseAlbum() {
        Task { @MainActor in
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            if status == .authorized || status == .limited { choosingAlbum = true } else { photosRefused = true }
        }
    }

    @MainActor
    private func load(_ items: [PhotosPickerItem]) async {
        importing = true
        defer { importing = false }
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first { $0.conforms(to: .image) || $0.conforms(to: .audiovisualContent) }
            let temp = FileManager.default.temporaryDirectory
                .appending(path: UUID().uuidString + "." + (type?.preferredFilenameExtension ?? "png"))
            defer { try? FileManager.default.removeItem(at: temp) }
            var taken: Date?
            if let id = item.itemIdentifier, ScanLibrary.photosAllowed {
                taken = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
            }
            do {
                try data.write(to: temp)
                // Picker copies carry no creation date of their own, so an undated video falls back to today.
                store.importScans(from: [temp], taken: taken)
            } catch { store.saveError = error.localizedDescription }
        }
    }
}

private struct AlbumChooser: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var albums: [ScanLibrary.Album] = []

    var body: some View {
        NavigationStack {
            List {
                if albums.isEmpty {
                    Text("No albums found. Create one in Photos, for example “Butterfly”, then come back.").foregroundStyle(.secondary)
                }
                ForEach(albums) { album in
                    Button(album.title) {
                        store.edit { state in
                            if state.family == nil { state.family = FamilyPregnancy() }
                            state.family?.scanAlbum = album.id
                            state.family?.scanAlbumSeen = []
                        }
                        dismiss()
                        Task { await store.syncScanAlbum() }
                    }
                }
            }
            .navigationTitle("Watch album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .onAppear { albums = ScanLibrary.albums() }
        }
    }
}

private struct ScanThumbnail: View {
    let scan: PregnancyScan
    var side: CGFloat = 64
    @ViewState private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            if scan.video {
                Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.white).shadow(radius: 2)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: scan.id) { image = await ScanLibrary.thumbnail(scan) }
        .accessibilityHidden(true)
    }
}

/// All the scans taken on one day.
struct ScanDay: Identifiable {
    let date: String
    let scans: [PregnancyScan]
    var id: String { date }

    static func all(_ family: FamilyPregnancy) -> [ScanDay] {
        var order: [String] = []
        var byDate: [String: [PregnancyScan]] = [:]
        for scan in family.scansNewestFirst {
            if byDate[scan.date] == nil { order.append(scan.date) }
            byDate[scan.date, default: []].append(scan)
        }
        // Oldest first within the day, the order they were taken.
        return order.map { ScanDay(date: $0, scans: (byDate[$0] ?? []).reversed()) }
    }

    func age(_ family: FamilyPregnancy) -> String? { scans.first.flatMap { family.gestationLabel(for: $0) } }

    /// The starred key view, else the day's first clip, else its first image.
    func key(_ family: FamilyPregnancy?) -> PregnancyScan? {
        if let id = family?.keyScans?[date], let scan = scans.first(where: { $0.id == id }) { return scan }
        return scans.first(where: \.video) ?? scans.first
    }

    /// A sitting with the probe: scans less than 20 minutes apart. Untimed scans form one session.
    struct Session: Identifiable {
        let id: Int
        let start: String?
        let clips: [PregnancyScan]
        let images: [PregnancyScan]
    }

    var sessions: [Session] {
        func minutes(_ t: String?) -> Int? {
            guard let t, t.count == 5, let h = Int(t.prefix(2)), let m = Int(t.suffix(2)) else { return nil }
            return h * 60 + m
        }
        let timed = scans.filter { minutes($0.time) != nil }.sorted { minutes($0.time)! < minutes($1.time)! }
        let untimed = scans.filter { minutes($0.time) == nil }
        var groups: [[PregnancyScan]] = []
        for scan in timed {
            if let last = groups.last?.last, let a = minutes(last.time), let b = minutes(scan.time), b - a < 20 {
                groups[groups.count - 1].append(scan)
            } else {
                groups.append([scan])
            }
        }
        if !untimed.isEmpty { groups.append(untimed) }
        return groups.enumerated().map { i, g in
            Session(id: i, start: g.first?.time, clips: g.filter(\.video), images: g.filter { !$0.video })
        }
    }

    var countLabel: String {
        let clips = scans.filter(\.video).count, images = scans.count - clips
        return [clips > 0 ? "\(clips) clip\(clips == 1 ? "" : "s")" : nil,
                images > 0 ? "\(images) image\(images == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct ScanDayRow: View {
    let day: ScanDay
    var family: FamilyPregnancy?
    let age: String?
    let read: String?

    var body: some View {
        HStack(spacing: 12) {
            if let key = day.key(family) { ScanThumbnail(scan: key) }
            VStack(alignment: .leading, spacing: 2) {
                Text([age, FamilyPregnancy.date(day.date)?.formatted(.dateTime.weekday(.abbreviated).month().day())]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.headline)
                ForEach(family?.milestones(on: day.date) ?? []) { milestone in
                    Label(milestone.title, systemImage: "star.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.yellow)
                }
                Text(day.countLabel).font(.subheadline).foregroundStyle(.secondary)
                if let read, !read.isEmpty {
                    Text(read).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text("No read yet").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OpenedScan: Identifiable, Hashable { let id: String }

/// One scan day: the read, then every image and clip from that day.
struct ScanDayView: View {
    @EnvironmentObject var store: Store
    let date: String
    @ViewState private var editing = false
    @ViewState private var draft = ""
    /// The open image or clip. One destination for the whole day, set by plain buttons: several
    /// NavigationLinks in one List row (the thumbnail grid) made Back skip this screen.
    @ViewState private var opened: OpenedScan?

    private var day: ScanDay? { store.state.family.flatMap { ScanDay.all($0).first { $0.date == date } } }
    private var read: String { store.state.family?.reads?[date] ?? "" }

    var body: some View {
        let family = store.state.family
        List {
            if let milestones = family?.milestones(on: date), !milestones.isEmpty {
                Section("Milestone") {
                    ForEach(milestones) { milestone in
                        Label(milestone.title, systemImage: "star.fill").font(.headline).foregroundStyle(.yellow)
                    }
                }
            }
            Section("Read") {
                if read.isEmpty {
                    Text("No read yet. Reads arrive from the Mac, or copy one from Claude and tap Paste read.").foregroundStyle(.secondary)
                } else {
                    Text(read).textSelection(.enabled)
                }
                HStack {
                    Button("Paste read", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            save(text)
                        }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button(read.isEmpty ? "Write" : "Edit", systemImage: "pencil") { draft = read; editing = true }
                        .buttonStyle(.borderless)
                }
            }
            if let day {
                if let key = day.key(family) {
                    Section {
                        Button { opened = OpenedScan(id: key.id) } label: {
                            HStack(spacing: 12) {
                                ScanThumbnail(scan: key, side: 120)
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(family?.keyScans?[date] == key.id ? "Key view" : "Key view (auto)", systemImage: "star.fill")
                                        .font(.headline).foregroundStyle(.yellow)
                                    Text("Day thumbnail and time-lapse frame. Open any scan below and tap Make key view, or press and hold it, to choose another.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                let sessions = day.sessions
                ForEach(sessions) { session in
                    Section(sessionTitle(session, count: sessions.count)) {
                        if !session.clips.isEmpty { grid(session.clips) }
                        if !session.images.isEmpty {
                            if session.images.count <= 6 || session.clips.isEmpty && session.images.count <= 9 {
                                grid(session.images)
                            } else {
                                grid(Array(session.images.prefix(session.clips.isEmpty ? 6 : 3)))
                                DisclosureGroup("More images (\(session.images.count - (session.clips.isEmpty ? 6 : 3)))") {
                                    grid(Array(session.images.dropFirst(session.clips.isEmpty ? 6 : 3)))
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle([day.flatMap { f in family.flatMap { f.age($0) } }, FamilyPregnancy.date(date)?.formatted(.dateTime.month(.abbreviated).day())]
            .compactMap { $0 }.joined(separator: " · "))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { scan in ScanDetailView(id: scan.id) }
        .sheet(isPresented: $editing) {
            NavigationStack {
                TextEditor(text: $draft)
                    .padding(.horizontal)
                    .navigationTitle("Read")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Save") { save(draft); editing = false } }
                    }
            }
        }
    }

    private func sessionTitle(_ session: ScanDay.Session, count: Int) -> String {
        var parts: [String] = []
        if let t = session.start, let d = FamilyPregnancy.date(date),
           let h = Int(t.prefix(2)), let m = Int(t.suffix(2)),
           let at = Day.cal.date(bySettingHour: h, minute: m, second: 0, of: d) {
            parts.append(at.formatted(date: .omitted, time: .shortened))
        } else if count > 1 {
            parts.append("Time not known")
        }
        let c = session.clips.count, i = session.images.count
        if c > 0 { parts.append("\(c) clip\(c == 1 ? "" : "s")") }
        if i > 0 { parts.append("\(i) image\(i == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private func grid(_ scans: [PregnancyScan]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(scans) { scan in
                Button { opened = OpenedScan(id: scan.id) } label: {
                    ScanThumbnail(scan: scan, side: 96)
                        .overlay(alignment: .topTrailing) {
                            if store.state.family?.keyScans?[date] == scan.id {
                                Image(systemName: "star.fill").foregroundStyle(.yellow).padding(4).shadow(radius: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Make key view", systemImage: "star") {
                        store.edit { state in
                            if state.family?.keyScans == nil { state.family?.keyScans = [:] }
                            state.family?.keyScans?[date] = scan.id
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func save(_ text: String) {
        store.edit { state in
            if state.family == nil { state.family = FamilyPregnancy() }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if state.family?.reads == nil { state.family?.reads = [:] }
            state.family?.reads?[date] = trimmed.isEmpty ? nil : trimmed
        }
    }
}

struct ScanDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let id: String
    @ViewState private var confirmDelete = false
    @ViewState private var player: AVPlayer?
    @ViewState private var zoom: CGFloat = 1

    private var scan: PregnancyScan? { store.state.family?.scans?.first { $0.id == id } }

    private func change(_ edit: @escaping (inout PregnancyScan) -> Void) {
        store.edit { state in
            guard let i = state.family?.scans?.firstIndex(where: { $0.id == id }) else { return }
            edit(&state.family!.scans![i])
        }
    }

    var body: some View {
        Form {
            if let scan, let url = try? ScanLibrary.url(scan) {
                Section {
                    if scan.video {
                        VideoPlayer(player: player)
                            .frame(height: 320)
                            .onAppear {
                                let item = AVPlayer(url: url)
                                item.isMuted = true
                                player = item
                                item.play()
                            }
                            .onDisappear { player?.pause() }
                    } else if let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .scaleEffect(zoom)
                            .gesture(MagnifyGesture().onChanged { zoom = max(1, $0.magnification) }.onEnded { _ in withAnimation { zoom = 1 } })
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Ultrasound image")
                    } else {
                        Text("The saved file is missing.").foregroundStyle(.secondary)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.black)
                Section {
                    if let age = store.state.family?.gestationLabel(for: scan) {
                        LabeledContent("Gestational age", value: age)
                    }
                    DatePicker("Scan date", selection: Binding(
                        get: { FamilyPregnancy.date(scan.date) ?? store.today },
                        set: { value in change { $0.date = Day.key(value) } }), in: ...store.today, displayedComponents: .date)
                    if store.state.family?.keyScans?[scan.date] == scan.id {
                        Label("Key view for this day", systemImage: "star.fill").foregroundStyle(.yellow)
                    } else {
                        Button("Make key view", systemImage: "star") {
                            store.edit { state in
                                if state.family?.keyScans == nil { state.family?.keyScans = [:] }
                                state.family?.keyScans?[scan.date] = scan.id
                            }
                        }
                    }
                    Toggle("Use in growth video", isOn: Binding(
                        get: { scan.inVideo != false },
                        set: { value in change { $0.inVideo = value ? nil : false } }))
                    TextField("Note, such as heartbeat seen or CRL", text: Binding(
                        get: { scan.note ?? "" },
                        set: { value in change { $0.note = value.isEmpty ? nil : value } }), axis: .vertical)
                }
                Section {
                    Button("Remove scan", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(scan.flatMap { store.state.family?.gestationLabel(for: $0) } ?? "Scan")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this scan from On Track? Copies in Butterfly or Photos are not affected.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let scan else { return }
                store.edit { $0.family?.scans?.removeAll { $0.id == scan.id } }
                ScanLibrary.remove(scan)
                dismiss()
            }
        }
    }
}

/// Adds the saved scans to the offline pregnancy timeline page, highlighting the week it is showing.
enum PregnancyScanStrip {
    static let script = #"""
    (() => {
      if (document.getElementById("ontrack-scans")) return;
      const ga = document.getElementById("ga");
      const anchor = document.getElementById("ontrack-development") || ga?.closest(".stats");
      if (!anchor) return;
      const box = document.createElement("div");
      box.id = "ontrack-scans";
      box.className = "stat";
      box.style.marginTop = "1.25rem";
      box.style.display = "none";
      const label = document.createElement("span");
      label.className = "k";
      label.textContent = "Ultrasound scans";
      const strip = document.createElement("div");
      strip.style.cssText = "display:flex;gap:10px;overflow-x:auto;padding-top:8px";
      box.append(label, strip);
      anchor.after(box);
      const send = message => window.webkit.messageHandlers.familyTimeline.postMessage(message);
      function mark() {
        const match = /^(\d+)w/.exec(ga?.textContent.trim() || "");
        for (const item of strip.children) {
          item.style.outline = match && item.dataset.week === match[1] ? "2px solid currentColor" : "none";
        }
      }
      send({ operation: "scans" }).then(list => {
        if (!Array.isArray(list) || !list.length) return;
        box.style.display = "";
        for (const scan of list) {
          const item = document.createElement("button");
          item.type = "button";
          item.dataset.week = scan.week == null ? "" : String(scan.week);
          item.style.cssText = "border:none;background:none;padding:2px;flex:0 0 auto;text-align:center;color:inherit;font:inherit;border-radius:12px";
          const img = document.createElement("img");
          if (scan.thumb) img.src = scan.thumb;
          img.alt = (scan.video ? "Ultrasound clip " : "Ultrasound image ") + scan.label;
          img.style.cssText = "width:96px;height:96px;object-fit:cover;border-radius:10px;display:block;background:#000";
          const caption = document.createElement("span");
          caption.className = "n";
          caption.style.display = "block";
          caption.textContent = (scan.video ? "▶︎ " : "") + scan.label;
          item.append(img, caption);
          item.addEventListener("click", () => send({ operation: "openScan", id: scan.id }));
          strip.append(item);
        }
        mark();
      }).catch(() => {});
      if (ga) new MutationObserver(mark).observe(ga, { childList: true, characterData: true, subtree: true });
    })();
    """#

    /// The page's scan list, newest first, with small JPEG thumbnails as data URLs (the page allows only data: images).
    static func payload() async -> [[String: Any]] {
        guard let url = try? Persistence.fileURL(), let family = try? Persistence.read(url).family else { return [] }
        var list: [[String: Any]] = []
        for scan in family.scansNewestFirst {
            let day = FamilyPregnancy.date(scan.date)
            let age = family.gestationLabel(for: scan)
            var entry: [String: Any] = [
                "id": scan.id, "video": scan.video,
                "label": [age, day?.formatted(.dateTime.day().month())].compactMap { $0 }.joined(separator: " · ")
            ]
            if age != nil, let day, let status = family.status(on: day) { entry["week"] = status.week }
            if let jpeg = await ScanLibrary.thumbnail(scan)?.jpegData(compressionQuality: 0.7) {
                entry["thumb"] = "data:image/jpeg;base64," + jpeg.base64EncodedString()
            }
            list.append(entry)
        }
        return list
    }
}
