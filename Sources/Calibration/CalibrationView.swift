import SwiftUI
import AppKit
import VinylCore

/// "Edit scene geometry…": the scene rendered live with draggable handles for the
/// sleeve corners, record ellipse, stack quads and focal point. Saves scene.json to
/// ~/Library/Application Support/Vinyl/Scenes/<scene>/.
final class CalibrationWindowController: NSObject, NSWindowDelegate {
    static let shared = CalibrationWindowController()
    private var window: NSWindow?

    func show(scene: SceneID) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        SceneAssets.ensureUserDirs()
        let model = CalibrationModel(scene: scene)
        let host = NSHostingController(rootView: CalibrationView(model: model))
        let w = NSWindow(contentViewController: host)
        w.title = "Scene Geometry"
        w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        w.setContentSize(NSSize(width: 1280, height: 720 + CalibrationView.barHeight))
        w.contentMinSize = NSSize(width: 800, height: 450 + CalibrationView.barHeight)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

final class CalibrationModel: ObservableObject {
    @Published var scene: SceneID { didSet { if scene != oldValue { reload() } } }
    @Published var config: SceneConfig
    @Published var dirty = false
    @Published var message = ""
    /// Bumped to force the preview to rebuild plates (files changed).
    @Published var platesVersion = 0

    init(scene: SceneID) {
        self.scene = scene
        config = SceneConfig.load(scene)
        updateMessage()
    }

    func reload() {
        config = SceneConfig.load(scene)
        dirty = false
        updateMessage()
    }

    func edit(_ change: (inout SceneConfig) -> Void) {
        change(&config)
        dirty = true
    }

    func save() {
        do {
            try SceneAssets.save(config, for: scene)
            dirty = false
            message = "Saved to \(scene.rawValue)/scene.json"
            NotificationCenter.default.post(name: SceneAssets.changed, object: nil)
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }

    func resetToDefault() {
        SceneAssets.resetGeometry(for: scene)
        reload()
        message = "Reset to the built-in geometry"
        NotificationCenter.default.post(name: SceneAssets.changed, object: nil)
    }

    func reloadFiles() {
        PlaceholderPlates.invalidate()
        platesVersion += 1
        if !dirty { config = SceneConfig.load(scene) }
        updateMessage()
        NotificationCenter.default.post(name: SceneAssets.changed, object: nil)
    }

    func openFolder() {
        SceneAssets.ensureUserDirs()
        NSWorkspace.shared.activateFileViewerSelecting([SceneAssets.userDir(scene)])
    }

    private func updateMessage() {
        let photo = SceneAssets.url(scene, "background.png") != nil
        message = photo ? "Using your photo plates"
                        : "Placeholder art — drop background.png into the scene folder, then Reload Files"
    }
}

struct CalibrationView: View {
    static let barHeight: CGFloat = 52
    @ObservedObject var model: CalibrationModel
    @ObservedObject private var nowPlaying = NowPlayingService.shared

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let aspect = model.config.aspect ?? 16.0 / 9.0
                let fit = fitted(geo.size, aspect: aspect)
                ZStack(alignment: .topLeading) {
                    ScenePreview(scene: model.scene, config: model.config, platesVersion: model.platesVersion,
                                 artworkID: nowPlaying.state.artworkID, historyCount: nowPlaying.history.count)
                    HandlesOverlay(model: model, size: fit.size)
                }
                .frame(width: fit.width, height: fit.height)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .background(Color.black)

            bar
        }
    }

    private func fitted(_ s: CGSize, aspect: Double) -> CGRect {
        let a = CGFloat(aspect)
        let w = min(s.width, s.height * a)
        return CGRect(x: 0, y: 0, width: w, height: w / a)
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $model.scene) {
                ForEach(SceneID.allCases) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)

            Text((model.dirty ? "● Unsaved · " : "") + model.message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Button("Open Scene Folder") { model.openFolder() }
            Button("Reload Files") { model.reloadFiles() }
            Button("Reset") { model.resetToDefault() }
                .help("Delete your scene.json for this scene and use the built-in geometry")
            Button("Revert") { model.reload() }
                .disabled(!model.dirty)
            Button("Save") { model.save() }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent)
                .disabled(!model.dirty)
        }
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .frame(height: Self.barHeight)
    }
}

/// The real SceneView with the album art currently playing.
private struct ScenePreview: NSViewRepresentable {
    let scene: SceneID
    let config: SceneConfig
    let platesVersion: Int
    let artworkID: Int
    let historyCount: Int

    final class Coordinator {
        var platesVersion = -1
        var artworkID: Int?
        var historyCount = -1
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SceneView { SceneView(frame: .zero) }

    func updateNSView(_ v: SceneView, context: Context) {
        let np = NowPlayingService.shared
        if context.coordinator.artworkID != artworkID {
            context.coordinator.artworkID = artworkID
            v.setArtwork(np.state.artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil), animated: false)
        }
        if context.coordinator.historyCount != historyCount {
            context.coordinator.historyCount = historyCount
            v.setHistory(np.history.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) },
                         animated: false)
        }
        if context.coordinator.platesVersion != platesVersion {
            context.coordinator.platesVersion = platesVersion
            v.load(scene: scene)            // fresh plates
        }
        v.load(scene: scene, config: config)
    }

    static func dismantleNSView(_ v: SceneView, coordinator: Coordinator) { v.teardown() }
}

// MARK: - Handles

private struct HandlesOverlay: View {
    @ObservedObject var model: CalibrationModel
    let size: CGSize

    @State private var dragStart: [[Double]]?
    @State private var showHelp = true

    private var c: SceneConfig { model.config }

    var body: some View {
        ZStack(alignment: .topLeading) {
            cropGuide

            // Stack quads (bottom-most first so the top one is grabbed first).
            if let stack = c.stack {
                ForEach(Array(stack.enumerated()).reversed(), id: \.offset) { i, q in
                    quad(q.corners, color: .orange, label: "Stack \(i + 1)") { new in
                        model.edit { $0.stack?[i].corners = new }
                    }
                }
            }
            if let s = c.sleeve {
                quad(s.corners, color: .cyan, label: "Sleeve") { new in
                    model.edit { $0.sleeve?.corners = new }
                }
            }
            recordHandles
            focalHandle

            if showHelp { help }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: "plate")
    }

    // Normalized (y down) <-> view points.
    private func pt(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * size.width, y: p[1] * size.height) }
    private func norm(_ p: CGPoint) -> [Double] {
        [min(1.2, max(-0.2, Double(p.x / size.width))), min(1.2, max(-0.2, Double(p.y / size.height)))]
    }

    /// A quad you can reshape by its corners or move by dragging inside it.
    @ViewBuilder
    private func quad(_ corners: [[Double]], color: Color, label: String,
                      set: @escaping ([[Double]]) -> Void) -> some View {
        let pts = corners.map(pt)
        let path = Path { p in p.addLines(pts); p.closeSubpath() }
        path.fill(color.opacity(0.08))
            .overlay(path.stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .contentShape(path)
            .gesture(DragGesture(coordinateSpace: .named("plate"))
                .onChanged { g in
                    if dragStart == nil { dragStart = corners }
                    let dx = Double(g.translation.width / size.width), dy = Double(g.translation.height / size.height)
                    set(dragStart!.map { [$0[0] + dx, $0[1] + dy] })
                }
                .onEnded { _ in dragStart = nil })
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 3))
            .position(x: pts[0].x + 24, y: pts[0].y - 10)
            .allowsHitTesting(false)
        ForEach(0..<pts.count, id: \.self) { k in
            handle(at: pts[k], color: color) { p in
                var new = corners; new[k] = norm(p); set(new)
            }
        }
    }

    private var recordHandles: some View {
        let r = c.record
        let center = pt(r.center)
        let rx = r.radiusX * size.width, ry = r.radiusY * size.height
        let labelR = rx * (r.labelRatio ?? 0.33)
        let ellipse = Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: 2 * rx, height: 2 * ry))
        let labelEllipse = Path(ellipseIn: CGRect(x: center.x - labelR, y: center.y - labelR * ry / rx,
                                                  width: 2 * labelR, height: 2 * labelR * ry / rx))
        let tilt = Angle(degrees: r.tiltDeg ?? 0)
        return ZStack(alignment: .topLeading) {
            ZStack {
                ellipse.stroke(Color.green, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                labelEllipse.stroke(Color.green.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .rotationEffect(tilt, anchor: UnitPoint(x: center.x / size.width, y: center.y / size.height))
            .allowsHitTesting(false)

            // Center: moves the record.
            handle(at: center, color: .green, size: 14) { p in
                model.edit { $0.record.center = norm(p) }
            }
            // Width.
            handle(at: CGPoint(x: center.x + rx, y: center.y), color: .green) { p in
                model.edit { $0.record.radiusX = max(0.01, abs(Double(p.x - center.x) / size.width)) }
            }
            // Height (squash = perspective).
            handle(at: CGPoint(x: center.x, y: center.y + ry), color: .green) { p in
                model.edit { $0.record.radiusY = max(0.005, abs(Double(p.y - center.y) / size.height)) }
            }
            // Label size.
            handle(at: CGPoint(x: center.x - labelR, y: center.y), color: .mint, size: 8) { p in
                model.edit {
                    $0.record.labelRatio = min(0.6, max(0.1, abs(Double(center.x - p.x)) / max(1, rx)))
                }
            }
        }
    }

    private var focalHandle: some View {
        let f = pt(c.focalPoint ?? [0.5, 0.5])
        return ZStack {
            Path { p in
                p.move(to: CGPoint(x: f.x - 12, y: f.y)); p.addLine(to: CGPoint(x: f.x + 12, y: f.y))
                p.move(to: CGPoint(x: f.x, y: f.y - 12)); p.addLine(to: CGPoint(x: f.x, y: f.y + 12))
            }
            .stroke(Color.yellow, lineWidth: 1.5)
            .allowsHitTesting(false)
            handle(at: f, color: .yellow, size: 9) { p in model.edit { $0.focalPoint = norm(p) } }
        }
    }

    /// What the main display shows of the plate (aspect-fill around the focal point).
    private var cropGuide: some View {
        let screen = NSScreen.screens.first?.frame.size ?? CGSize(width: 16, height: 9)
        let plateAspect = size.width / max(1, size.height)
        let screenAspect = screen.width / max(1, screen.height)
        let f = c.focalPoint ?? [0.5, 0.5]
        var rect = CGRect(origin: .zero, size: size)
        if screenAspect < plateAspect {
            let w = size.height * screenAspect
            rect.size.width = w
            rect.origin.x = min(size.width - w, max(0, CGFloat(f[0]) * size.width - w / 2))
        } else if screenAspect > plateAspect {
            let h = size.width / screenAspect
            rect.size.height = h
            rect.origin.y = min(size.height - h, max(0, CGFloat(f[1]) * size.height - h / 2))
        }
        return Path { p in
            p.addRect(CGRect(origin: .zero, size: size))
            p.addRect(rect)
        }
        .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
    }

    private func handle(at p: CGPoint, color: Color, size s: CGFloat = 11,
                        moved: @escaping (CGPoint) -> Void) -> some View {
        Circle()
            .fill(color)
            .overlay(Circle().stroke(Color.black.opacity(0.7), lineWidth: 1))
            .frame(width: s, height: s)
            .contentShape(Circle().inset(by: -6))
            .position(p)
            .gesture(DragGesture(coordinateSpace: .named("plate")).onChanged { g in moved(g.location) })
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Drag the dots to line the live layers up with your photo.").bold()
            Text("Cyan: sleeve corners · Orange: stack sleeves · Green: record (center, width, height) · Mint: label size")
            Text("Yellow: focal point, kept on screen; the shaded area is what your main display crops off.")
            Text("Drag inside a quad to move it. ⌘S saves.")
        }
        .font(.system(size: 11))
        .foregroundStyle(.white)
        .padding(8)
        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .padding(10)
        .onTapGesture { showHelp = false }
        .help("Click to hide")
    }
}
