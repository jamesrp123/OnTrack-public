import SafariServices
import SwiftUI
import WebKit

/// The one pregnancy entry on Today and in Week: today's week and size, opening the timeline,
/// where the scans, due date and visits also live.
struct PregnancyTimelineSection<Extra: View>: View {
    @EnvironmentObject var store: Store
    var on: Date? = nil
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        let showPrompt = store.state.owner == .partner && store.state.family?.due == nil
            && store.state.family?.promptDismissed != true
        if let status = store.state.family?.status(on: on ?? store.today) {
            Section("Twins") {
                NavigationLink { PregnancyTimelineView() } label: { PregnancyStatusRow(status: status) }
                if on == nil, let panorama = store.state.family?.entries.first(where: { $0.id == "panorama" }), !panorama.done {
                    NavigationLink { PrenatalEntryView(id: panorama.id) } label: { PanoramaRow(entry: panorama) }
                }
                extra()
            }
        } else if on == nil {
            Section {
                NavigationLink { PregnancyTimelineView() } label: {
                    Label("\(PersonalConfig.partnerName)’s pregnancy timeline", systemImage: "calendar.day.timeline.left")
                }
                extra()
                if showPrompt {
                    Button("Not now") {
                        store.edit {
                            if $0.family == nil { $0.family = FamilyPregnancy() }
                            $0.family?.promptDismissed = true
                        }
                    }
                }
            }
        }
    }
}

/// Today's reminder to ask the OB for Panorama, until it's checked off.
private struct PanoramaRow: View {
    let entry: PrenatalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Ask OB to order Panorama", systemImage: "drop")
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var caption: String {
        guard let day = FamilyPregnancy.date(entry.date) else { return "NIPT + zygosity · mark twins on the order" }
        return "Draw on or after \(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) (9 weeks) · mark twins"
    }
}

extension PregnancyTimelineSection where Extra == EmptyView {
    init(on: Date? = nil) { self.init(on: on) { EmptyView() } }
}

private struct OpenScan: Identifiable { let id: String }

private enum TimelineSheet: String, Identifiable { case scans, details; var id: String { rawValue } }

struct PregnancyTimelineView: View {
    @EnvironmentObject var store: Store
    @ViewState private var sheet: TimelineSheet?
    @ViewState private var openScan: OpenScan?
    @ViewState private var showingOriginal = false
    /// Hosted version of the timeline, if any (opened by "View original"; `PersonalConfig.timelineURL`).
    static var originalURL: URL? { PersonalConfig.shared.timelineURL.flatMap(URL.init(string:)) }
    @ViewState private var attempt = 0
    @ViewState private var loadError: String?

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView {
                    Label("Couldn’t open the timeline", systemImage: "calendar")
                } description: { Text(loadError) } actions: {
                    Button("Try again") { self.loadError = nil; attempt += 1 }
                }
            } else if FileManager.default.fileExists(atPath: LocalTimelineView.file.path) {
                LocalTimelineView(twinNote: PregnancyPolish.twinNote(store.state.family),
                                  onError: { loadError = $0 }, onOpenScan: { openScan = OpenScan(id: $0) })
                    .id("\(attempt)-\(store.state.family?.chorionicity ?? "")-\(store.state.family?.due ?? "")-\(store.state.family?.babies ?? 1)")
            } else {
                ContentUnavailableView {
                    Label("No saved timeline on this device", systemImage: "calendar")
                } actions: {
                    Button("Scan days") { sheet = .scans }
                    Button("Due date and visits") { sheet = .details }
                    if Self.originalURL != nil { Button("View original") { showingOriginal = true } }
                }
            }
        }
        .navigationTitle("\(PersonalConfig.partnerName)’s pregnancy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            Button { sheet = .scans } label: { Label("Scan days", systemImage: "photo.on.rectangle.angled") }
            Menu {
                Button("Due date and visits", systemImage: "calendar") { sheet = .details }
                if Self.originalURL != nil { Button("View original", systemImage: "safari") { showingOriginal = true } }
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
        .sheet(item: $sheet) { which in
            NavigationStack {
                Group {
                    switch which {
                    case .scans: PregnancyScansView()
                    case .details: FamilyPlanView()
                    }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { sheet = nil } } }
            }
            .environmentObject(store)
        }
        .sheet(item: $openScan) { scan in
            NavigationStack {
                ScanDetailView(id: scan.id)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { openScan = nil } } }
            }
            .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showingOriginal) {
            if let url = Self.originalURL { TimelineSafariView(url: url).ignoresSafeArea() }
        }
    }
}

private struct LocalTimelineView: UIViewRepresentable {
    static let file = URL.applicationSupportDirectory.appending(path: "FamilyTimeline/timeline.html")
    let twinNote: [String]?
    let onError: (String) -> Void
    let onOpenScan: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onError: onError, onOpenScan: onOpenScan) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: PregnancyDevelopment.script,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: PregnancyScanStrip.script,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: PregnancyPolish.script,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if let twinNote {
            config.userContentController.addUserScript(WKUserScript(source: PregnancyPolish.twinScript(twinNote),
                                                                   injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "familyTimeline")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.loadFileURL(Self.file, allowingReadAccessTo: Self.file)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "familyTimeline", contentWorld: .page)
        web.stopLoading()
    }

    final class Coordinator: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        let onError: (String) -> Void
        let onOpenScan: (String) -> Void
        init(onError: @escaping (String) -> Void, onOpenScan: @escaping (String) -> Void) {
            self.onError = onError
            self.onOpenScan = onOpenScan
        }

        private func isTimeline(_ url: URL?) -> Bool {
            url?.isFileURL == true && url?.standardizedFileURL.path == LocalTimelineView.file.standardizedFileURL.path
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.targetFrame?.isMainFrame == true && isTimeline(action.request.url) ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onError(error.localizedDescription) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onError(error.localizedDescription) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onError("Reopen the saved timeline.") }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame, isTimeline(message.frameInfo.request.url),
                  let body = message.body as? [String: Any] else { replyHandler(nil, "Invalid timeline request"); return }
            switch body["operation"] as? String {
            case "scans":
                Task { @MainActor in replyHandler(await PregnancyScanStrip.payload(), nil) }
                return
            case "openScan":
                guard let id = body["id"] as? String, id.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
                    replyHandler(nil, "Invalid scan"); return
                }
                onOpenScan(id)
                replyHandler(true, nil)
                return
            default: break
            }
            do {
                let url = try Persistence.fileURL()
                if body["operation"] as? String == "read" {
                    let records = try Persistence.read(url).family?.timelineEdits ?? [:]
                    let decoded = try records.mapValues { try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }
                    replyHandler(decoded, nil)
                    return
                }
                guard body["operation"] as? String == "write", let key = body["key"] as? String,
                      key.range(of: #"^(shared/(settings|design)|(checks|entries)/[A-Za-z0-9_-]+)$"#, options: .regularExpression) != nil,
                      let value = body["value"], value is NSNull || value is [String: Any] else {
                    replyHandler(nil, "Invalid timeline edit")
                    return
                }
                let bytes = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
                _ = try Persistence.update(at: url) { state in
                    if state.family == nil { state.family = FamilyPregnancy() }
                    if state.family?.timelineEdits == nil { state.family?.timelineEdits = [:] }
                    state.family?.timelineEdits?[key] = bytes
                }
                replyHandler(true, nil)
            } catch { replyHandler(nil, error.localizedDescription) }
        }
    }
}

private struct TimelineSafariView: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }

    func makeCoordinator() -> Coordinator { Coordinator(dismiss) }

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { dismiss() }
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
