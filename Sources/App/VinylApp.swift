import SwiftUI
import AppKit

@main
struct VinylApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Vinyl", systemImage: "record.circle") {
            MenuContent(settings: .shared, nowPlaying: .shared)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var desktop: DesktopWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Debug: write every scene's placeholder plates as PNGs, then quit.
        if let dir = ProcessInfo.processInfo.environment["VINYL_DUMP_PLATES"] {
            PlaceholderPlates.dump(to: URL(fileURLWithPath: dir))
            exit(0)
        }
        // Build step for the Fire TV app: write the scenes' static art, then quit.
        if let dir = ProcessInfo.processInfo.environment["VINYL_EXPORT_TV"] {
            SceneTheme.current = SceneTheme(rawValue: ProcessInfo.processInfo.environment["VINYL_THEME"] ?? "") ?? .warm
            SceneStyle.detailed = ProcessInfo.processInfo.environment["VINYL_DETAILED"] == "1"
            SceneStyle.paintings = SceneStyle.detailed   // the TV hangs paintings on the wall
            let scale = Double(ProcessInfo.processInfo.environment["VINYL_EXPORT_SCALE"] ?? "") ?? 1
            PlaceholderPlates.exportForTV(to: URL(fileURLWithPath: dir), pixelsPerPoint: CGFloat(scale))
            exit(0)
        }
        // Debug: render the menu panel to a PNG, then quit (checks layout without the menu bar).
        if let path = ProcessInfo.processInfo.environment["VINYL_RENDER_MENU"] {
            let renderer = ImageRenderer(content: MenuContent(settings: .shared, nowPlaying: .shared)
                .background(Color(nsColor: .windowBackgroundColor)))
            renderer.scale = 2
            if let cg = renderer.cgImage {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: path))
            }
            let host = NSHostingView(rootView: MenuContent(settings: .shared, nowPlaying: .shared))
            print("menu size: \(host.fittingSize)")
            exit(0)
        }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["VINYL_SHOT"] { Shots.take(to: path); return }
        #endif
        NowPlayingService.shared.start()
        desktop = DesktopWindowController(settings: .shared, nowPlaying: .shared)

        // Debug: snapshot the wallpaper windows to PNGs after a moment, then quit. Settings can be
        // overridden for the run with launch arguments (e.g. `-theme green -detailedDeck YES`).
        if let base = ProcessInfo.processInfo.environment["VINYL_SNAPSHOT"] {
            func shoot(_ tag: String) {
                for (i, w) in (desktop?.windowsForSnapshot ?? []).enumerated() {
                    if let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber),
                                                         [.boundsIgnoreFraming, .nominalResolution]) {
                        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(base)\(tag)-\(i).png"))
                    }
                }
            }
            // VINYL_SNAPSHOT_ARM=1: then pretend playback starts, and shoot mid-swing and after landing.
            let armDemo = ProcessInfo.processInfo.environment["VINYL_SNAPSHOT_ARM"] != nil
            // VINYL_SNAPSHOT_TEXT=1: sample text in the captions (layout check).
            if ProcessInfo.processInfo.environment["VINYL_SNAPSHOT_TEXT"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    self?.desktop?.viewsForSnapshot.forEach {
                        $0.captions.setSong(title: "A Rather Long Song Title That Should Wrap Onto Two Lines (Remastered)",
                                            artist: "Sample Artist")
                        $0.captions.setProgress((fraction: 0.4, perSecond: 0))
                        $0.captions.setLyric(now: "This is the line being sung right now on the record",
                                             next: "and this one comes next")
                    }
                }
            }
            let delay = Double(ProcessInfo.processInfo.environment["VINYL_SNAPSHOT_DELAY"] ?? "") ?? 3
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                shoot("")
                guard armDemo, let views = self?.desktop?.viewsForSnapshot else { exit(0) }
                // The desktop is usually covered by windows (suspended); animate anyway for the demo.
                views.forEach { $0.setSuspended(false); $0.setArm(playing: true, progress: 0.1) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { shoot("-mid") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { shoot("-play"); exit(0) }
            }
        }

        // Debug: open the calibration window at launch.
        if ProcessInfo.processInfo.environment["VINYL_CALIBRATE"] != nil {
            CalibrationWindowController.shared.show(scene: Settings.shared.scene)
        }

        // Debug: show the menu panel in a normal window (for screenshots).
        if ProcessInfo.processInfo.environment["VINYL_PREVIEW_MENU"] != nil {
            let host = NSHostingView(rootView: MenuContent(settings: .shared, nowPlaying: .shared))
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: 200, y: 400), size: host.fittingSize),
                             styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "Vinyl menu preview"
            w.contentView = host
            w.isReleasedWhenClosed = false
            w.orderFrontRegardless()
            previewWindow = w
        }
    }

    private var previewWindow: NSWindow?
}

// MARK: - Menu

struct MenuContent: View {
    @ObservedObject var settings: Settings
    @ObservedObject var nowPlaying: NowPlayingService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NowPlayingCard(nowPlaying: nowPlaying)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 10)

            ForEach(nowPlaying.deniedSources) { source in
                MenuRow(title: "Allow access to \(source.displayName)…",
                        systemImage: "exclamationmark.triangle") {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            }

            MenuDivider()
            MenuHeader(title: "Scene")
            ForEach(SceneID.allCases) { id in
                MenuRow(title: id.displayName, checked: settings.scene == id, enabled: id.isAvailable) {
                    settings.scene = id
                }
            }

            MenuDivider()
            MenuHeader(title: "Look")
            ChoiceRow(title: "Colours") { ThemeSwatches(selection: $settings.theme) }
            ChoiceRow(title: "Size") {
                Picker("", selection: $settings.turntableSize) {
                    ForEach(TurntableSize.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 170)
            }
            let extras = SceneFeatures.deckExtrasAvailable(scene: settings.scene, hideBackground: settings.hideBackground,
                                                           isPhoto: SceneFeatures.hasPhotoPlates(settings.scene))
            MenuRow(title: "Detailed turntable", checked: settings.detailedDeck, enabled: extras) {
                settings.detailedDeck.toggle()
            }
            .help(extras ? "Buttons, strobe dots, volume fader and a tonearm that moves" : "Listening Room and After Hours only")
            MenuRow(title: "Paintings on the wall", checked: settings.paintings, enabled: extras) {
                settings.paintings.toggle()
            }
            .help("Van Gogh, Monet and Klimt (public domain, from Wikimedia Commons); a new one every 30 seconds")
            MenuDivider()
            MenuHeader(title: "Text on the desktop")
            MenuRow(title: "Song and artist", checked: settings.showSubtitle) { settings.showSubtitle.toggle() }
            MenuRow(title: "Progress bar", checked: settings.showProgress) { settings.showProgress.toggle() }
            MenuRow(title: "Lyrics", checked: settings.showLyrics) { settings.showLyrics.toggle() }
                .help("Time-synced lyrics from lrclib.net (sends the song's title and artist there)")
            MenuDivider()
            MenuRow(title: "Hide background", checked: settings.hideBackground) {
                settings.hideBackground.toggle()
            }
            .help("Show only the turntable and sleeve over your own wallpaper")
            MenuRow(title: "Pause spinning in Low Power Mode", checked: settings.pauseInLowPower) {
                settings.pauseInLowPower.toggle()
            }
            .help("Applies to Listening Room and After Hours")

            MenuDivider()
            MenuHeader(title: "Show on")
            ForEach(DisplayMode.allCases) { mode in
                MenuRow(title: mode.displayName, checked: settings.displayMode == mode) {
                    settings.displayMode = mode
                }
            }

            MenuDivider()
            MenuRow(title: settings.loginItemNeedsApproval ? "Launch at login (approve in Settings…)" : "Launch at login",
                    checked: settings.launchAtLogin) {
                settings.setLaunchAtLogin(!settings.launchAtLogin)
            }
            MenuRow(title: "Edit scene geometry…") {
                CalibrationWindowController.shared.show(scene: settings.scene)
            }
            MenuRow(title: "About Vinyl") {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.orderFrontStandardAboutPanel(options: [
                    .credits: NSAttributedString(string: "A turntable on your desktop for whatever Spotify or Music is playing."),
                ])
            }
            MenuRow(title: "Quit Vinyl", trailing: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(.vertical, 6)
        .frame(width: 300)
        .onAppear {
            nowPlaying.menuVisible = true
            settings.refreshLoginItem()
        }
        .onDisappear { nowPlaying.menuVisible = false }
    }
}

struct NowPlayingCard: View {
    @ObservedObject var nowPlaying: NowPlayingService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let s = nowPlaying.state
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    cover(s.artwork)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.source == nil ? "Nothing playing" : s.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle(s))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let icon = s.source?.appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 18, height: 18)
                            .help(s.source?.displayName ?? "")
                    }
                }
                if s.source != nil, s.duration > 0 {
                    let elapsed = s.elapsed(at: context.date)
                    VStack(spacing: 3) {
                        ProgressBar(fraction: elapsed / s.duration)
                        HStack {
                            Text(Self.time(elapsed))
                            Spacer()
                            Text(Self.time(s.duration))
                        }
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func subtitle(_ s: NowPlayingState) -> String {
        guard s.source != nil else { return "Play something in Spotify or Music" }
        let who = s.artist.isEmpty ? s.album : s.artist
        return s.isPlaying ? who : "Paused · \(who)"
    }

    @ViewBuilder private func cover(_ image: NSImage?) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.16))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    static func time(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct ProgressBar: View {
    var fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(Color.primary.opacity(0.55))
                    .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
    }
}

/// A label on the left and a control on the right, aligned with the menu rows.
struct ChoiceRow<Control: View>: View {
    let title: String
    @ViewBuilder let control: () -> Control
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13))
            Spacer(minLength: 8)
            control()
        }
        .padding(.leading, 31)   // matches MenuRow: 5 outer + 8 inner + 12 checkmark + 6 spacing
        .padding(.trailing, 13)
        .padding(.vertical, 3)
    }
}

/// Four colour swatches for the scene themes.
struct ThemeSwatches: View {
    @Binding var selection: SceneTheme
    var body: some View {
        HStack(spacing: 7) {
            ForEach(SceneTheme.allCases, id: \.self) { t in
                Button { selection = t } label: {
                    Circle()
                        .fill(Self.color(t))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(selection == t ? 0.9 : 0.15),
                                                       lineWidth: selection == t ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help(t.rawValue.capitalized)
            }
        }
    }

    static func color(_ t: SceneTheme) -> Color {
        switch t {
        case .warm: return Color(red: 0.78, green: 0.56, blue: 0.36)
        case .green: return Color(red: 0.40, green: 0.58, blue: 0.46)
        case .wine: return Color(red: 0.56, green: 0.24, blue: 0.30)
        case .gray: return Color(red: 0.55, green: 0.56, blue: 0.59)
        }
    }
}

/// Native-looking menu row for the window-style menu bar panel.
struct MenuRow: View {
    let title: String
    var systemImage: String? = nil
    var checked = false
    var enabled = true
    var trailing: String? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(checked ? 1 : 0)
                    .frame(width: 12)
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 12))
                }
                Text(title)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing).foregroundStyle(highlighted ? Color.white.opacity(0.75) : .secondary)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(highlighted ? Color.white : (enabled ? Color.primary : Color.secondary.opacity(0.55)))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .padding(.horizontal, 5)
    }

    private var highlighted: Bool { hovering && enabled }
}

struct MenuHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 2)
    }
}

struct MenuDivider: View {
    var body: some View {
        Divider().padding(.horizontal, 14).padding(.vertical, 5)
    }
}
