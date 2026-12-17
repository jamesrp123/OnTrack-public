import SwiftUI
import UIKit

enum HomeRoute: Hashable { case lights, tv, spotify }

/// House apps for both profiles. Settings and secrets are per phone (app group file + Keychain);
/// nothing here goes through the checkoff relay or the family mirror.
struct HomeView: View {
    @Binding var path: [HomeRoute]
    @State private var settings = HomeStore.loadSettings()
    @State private var editing = false
    @State private var launchError: String?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(HomeTileKind.allCases) { kind in tile(kind) }
                }
                .padding()
                Text("Lights use Govee's cloud; TVs and the Echo are controlled on your home Wi-Fi or through Spotify. Keys and pairings stay on this phone.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            .navigationTitle("Home")
            .toolbar { Button("Edit") { editing = true } }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .lights: GoveeView()
                case .tv: TVRemotesView(settings: $settings, openApp: { launch(.tvRemote) })
                case .spotify: SpotifyView(openApp: { launch(.spotify) })
                }
            }
            .sheet(isPresented: $editing) { HomeEditSheet(settings: $settings) }
            .alert("Could not open the app", isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(launchError ?? "") }
            .onAppear { settings = HomeStore.loadSettings() }
        }
    }

    @ViewBuilder
    private func tile(_ kind: HomeTileKind) -> some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            Image(systemName: kind.symbol).font(.title2).foregroundStyle(tint(kind))
            Spacer(minLength: 0)
            Text(kind.title).font(.headline).foregroundStyle(.primary)
            Text(kind.subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        switch kind {
        case .govee: NavigationLink(value: HomeRoute.lights) { content }.buttonStyle(.plain)
        case .tvRemote: NavigationLink(value: HomeRoute.tv) { content }.buttonStyle(.plain)
        case .spotify: NavigationLink(value: HomeRoute.spotify) { content }.buttonStyle(.plain)
        case .smartRent, .amazon:
            Button { launch(kind) } label: { content }.buttonStyle(.plain)
        }
    }

    private func tint(_ kind: HomeTileKind) -> Color {
        switch kind {
        case .govee: return .yellow
        case .tvRemote: return .indigo
        case .spotify: return .green
        case .smartRent: return .orange
        case .amazon: return .brown
        }
    }

    private func launch(_ kind: HomeTileKind) {
        let steps = HomeLaunch.steps(for: settings.config(for: kind))
        HomeAppOpener.open(steps) { launchError = "Set a URL or a Shortcuts shortcut for \(kind.title) in Edit." }
    }
}

/// Tries each launch step in order until one opens.
enum HomeAppOpener {
    static func open(_ steps: [HomeLaunchStep], failed: @escaping @MainActor () -> Void = {}) {
        Task { @MainActor in
            for step in steps {
                switch step.mode {
                case .ifInstalled:
                    guard UIApplication.shared.canOpenURL(step.url) else { continue }
                    if await UIApplication.shared.open(step.url) { return }
                case .universalLinkOnly:
                    if await UIApplication.shared.open(step.url, options: [.universalLinksOnly: true]) { return }
                case .open:
                    if await UIApplication.shared.open(step.url) { return }
                }
            }
            failed()
        }
    }
}

struct HomeEditSheet: View {
    @Binding var settings: HomeSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach([HomeTileKind.govee, .tvRemote, .smartRent, .spotify, .amazon]) { kind in
                    Section(kind == .tvRemote ? "TV Remote app (fallback)" : kind == .govee ? "Govee Home app (widget room name)" : kind.title) {
                        TextField("App URL (optional)", text: binding(kind, \.customURL))
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        TextField(kind.defaultShortcutName.map { "Shortcut name (default: \($0))" } ?? "Shortcut name (optional)",
                                  text: binding(kind, \.shortcutName))
                        if let name = kind.defaultShortcutName {
                            Text("In Shortcuts, make a shortcut named “\(name)” with the Open App action, or enter the app's URL above.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Text("These settings, the Govee key, TV pairings and the Spotify sign-in are kept on this phone only. Each phone sets up its own.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Edit Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { HomeStore.saveSettings(settings); dismiss() } }
        }
    }

    private func binding(_ kind: HomeTileKind, _ field: WritableKeyPath<HomeTileConfig, String?>) -> Binding<String> {
        Binding(get: { settings.config(for: kind)[keyPath: field] ?? "" },
                set: { var c = settings.config(for: kind); c[keyPath: field] = $0; settings.set(c) })
    }
}

/// A small secret entry sheet (Govee key, Spotify client ID).
struct HomeSecretSheet: View {
    var title: String
    var label: String
    var help: [String]
    var current: String?
    /// Not a secret (Spotify Client ID): show and prefill the saved value in a plain field.
    var showsCurrent = false
    var onSave: (String?) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if showsCurrent {
                        TextField(label, text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(.callout.monospaced())
                    } else {
                        SecureField(current == nil ? label : "\(label) (saved, type to replace)", text: $text)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(help, id: \.self) { Text($0) }
                        Text("Kept in this phone's Keychain only. It is never synced or written to a file.")
                    }
                }
                if current != nil {
                    Section { Button("Remove from this phone", role: .destructive) { onSave(nil); dismiss() } }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if showsCurrent, text.isEmpty { text = current ?? "" } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(text.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
