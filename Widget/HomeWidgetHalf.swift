import SwiftUI
import WidgetKit
import AppIntents

/// The Home half of the medium widget: four quick actions. Lights and Spotify run in the
/// background when set up on this phone; otherwise they open the matching screen in On Track.
struct HomeWidgetHalf: View {
    let date: Date

    private var settings: HomeSettings { HomeStore.loadSettings() }
    private var lights: GoveeCache { HomeStore.loadLights() }
    private var goveeReady: Bool { HomeKeychain.string(HomeKeychain.goveeKey) != nil && !lights.devices.isEmpty }
    private var spotifyReady: Bool { HomeKeychain.string(HomeKeychain.spotifyClientID) != nil && SpotifyClient.tokens != nil }

    var body: some View {
        let target = lights.widgetTargets(settings)
        let room: String? = target.title == "All lights" ? nil : target.title.replacingOccurrences(of: " · nearest", with: "")
        let on = target.devices.contains { lights.power[$0.device] == true }
        VStack(alignment: .leading, spacing: 6) {
            Text("Home").font(.caption.weight(.bold))
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    if goveeReady {
                        Button(intent: HomeLightsIntent()) {
                            tile(on ? "lightbulb.fill" : "lightbulb", room ?? "Lights", on ? "Turn off" : "Turn on", .yellow)
                        }
                        .accessibilityLabel("\(on ? "Turn off" : "Turn on") \(room ?? "all lights")")
                    } else {
                        Link(destination: HomeLink.lights) { tile("lightbulb", "Lights", "Set up", .yellow) }
                    }
                    Link(destination: HomeLink.tv) { tile("tv", "TV", "Remote", .indigo) }
                }
                GridRow {
                    if spotifyReady {
                        Button(intent: HomeSpotifyIntent()) { tile("playpause.fill", "Spotify", "Play/pause", .green) }
                            .accessibilityLabel("Play or pause Spotify")
                    } else {
                        Link(destination: HomeLink.spotify) { tile("hifispeaker", "Spotify", "Set up", .green) }
                    }
                    Link(destination: HomeLink.home) { tile("square.grid.2x2", "Apps", "Home tab", .orange) }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func tile(_ symbol: String, _ title: String, _ detail: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Image(systemName: symbol).font(.callout).foregroundStyle(tint).widgetAccentable()
            Spacer(minLength: 0)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            Text(detail).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Large widget Home panel: the nearest lights (on, off, three brightness levels, up to three chosen
/// scenes and up to four single lights), then TV and Spotify once set up. Opens the app to set up lights when there is no key.
struct HomeWidgetLightsPanel: View {
    private var settings: HomeSettings { HomeStore.loadSettings() }
    private var lights: GoveeCache { HomeStore.loadLights() }
    private var goveeReady: Bool { HomeKeychain.string(HomeKeychain.goveeKey) != nil && !lights.devices.isEmpty }
    private var spotifyReady: Bool { HomeKeychain.string(HomeKeychain.spotifyClientID) != nil && SpotifyClient.tokens != nil }
    private var tvReady: Bool { settings.tvList.contains { $0.cleanHost != nil && HomeKeychain.data($0.secretAccount) != nil } }

    var body: some View {
        let cache = lights
        let target = cache.widgetTargets(settings)
        let devices = target.devices
        let scenes = cache.widgetScenes(settings, for: devices)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                // The room name opens the Govee Home app (James, 2026-12-16).
                Link(destination: goveeReady ? HomeLink.goveeApp : HomeLink.lights) {
                    Label(target.title, systemImage: devices.contains { cache.power[$0.device] == true } ? "lightbulb.fill" : "lightbulb")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                // These open their screens in On Track (the play button is no background play/pause here).
                if tvReady { Link(destination: HomeLink.tv) { chip(Label("TV", systemImage: "tv"), .indigo) }.accessibilityLabel("Open TV remote") }
                if spotifyReady {
                    Link(destination: HomeLink.spotify) { chip(Label("Spotify", systemImage: "hifispeaker.fill"), .green) }
                        .accessibilityLabel("Open Spotify")
                }
            }
            if goveeReady {
                HStack(spacing: 4) {
                    Button(intent: HomeRoomPowerIntent(on: true)) { chip(Text("On"), .yellow, wide: true) }
                    Button(intent: HomeRoomPowerIntent(on: false)) { chip(Text("Off"), .secondary, wide: true) }
                    ForEach([(25, "sun.min"), (60, "sun.max"), (100, "sun.max.fill")], id: \.0) { level in
                        Button(intent: HomeRoomBrightnessIntent(percent: level.0)) { chip(Image(systemName: level.1), .orange, wide: true) }
                            .accessibilityLabel("Brightness \(level.0) percent")
                    }
                }
                let presets = Govee.presets(for: target.title.components(separatedBy: " · ").first)
                if !scenes.isEmpty || !presets.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(presets.prefix(4), id: \.name) { preset in
                            Button(intent: HomePresetIntent(name: preset.name, room: preset.room)) {
                                chip(Label(preset.name, systemImage: preset.symbol).lineLimit(1), .indigo, wide: true)
                            }
                            .accessibilityLabel("\(preset.name) lights")
                        }
                        ForEach(Array(scenes.prefix(max(0, 3 - presets.count))), id: \.self) { name in
                            Button(intent: HomeSceneIntent(name: name)) {
                                chip(Label(name, systemImage: "sparkles").lineLimit(1), .purple, wide: true)
                            }
                            .accessibilityLabel("Scene \(name)")
                        }
                    }
                }
                if devices.count > 1 {
                    HStack(spacing: 4) {
                        ForEach(devices.prefix(4)) { d in
                            let on = cache.power[d.device] == true
                            Button(intent: HomeLightToggleIntent(deviceID: d.device)) {
                                chip(Text(Govee.room(of: d, assigned: settings.roomAssignments ?? [:]).short).lineLimit(1), on ? .yellow : .secondary, wide: true)
                            }
                            .accessibilityLabel("\(on ? "Turn off" : "Turn on") \(d.name)")
                        }
                    }
                }
            } else {
                Link(destination: HomeLink.lights) { chip(Text("Set up lights"), .yellow, wide: true) }
            }
        }
        .buttonStyle(.plain)
    }

    private func chip(_ content: some View, _ tint: Color, wide: Bool = false) -> some View {
        content
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .widgetAccentable()
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 24)
            .padding(.horizontal, wide ? 2 : 8)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
