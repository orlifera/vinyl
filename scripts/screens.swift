// Draws the app's main screens with invented data and compares them with the pictures in Tests/Screens.
//
//   swift -O scripts/screens.swift            draw and compare
//   swift -O scripts/screens.swift accept     take the pictures GitHub drew for this commit as the new references
//
// The list of screens is Tests/Screens/shots.json. Text is drawn differently by each macOS, so the references
// come from GitHub's machine. Another macOS draws the pictures to look at, and says that it cannot compare them.
import CoreGraphics
import Foundation
import ImageIO

struct Shot: Decodable {
    var name: String
    /// Files for the app's data folder: JSON or text written here, or copies of files next to shots.json.
    var files: [String: JSON]?, copies: [String: String]?
    var env: [String: String]?
    /// Settings that the app keeps in macOS's own store, for this run only.
    var settings: [String: String]?
    /// How far a colour channel may be off, out of 255, before a pixel counts as changed. Only for pictures from the graphics chip.
    var slack: Int?
}
/// `env` and `settings` here are for every screen.
struct List: Decodable { var app: String, env: [String: String], settings: [String: String]?, shots: [Shot] }
/// Any JSON, kept so that it can be written out again.
enum JSON: Codable {
    case object([String: JSON]), array([JSON]), string(String), bool(Bool), number(Double), null
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null } else if let v = try? c.decode(Bool.self) { self = .bool(v) } else if let v = try? c.decode(Double.self) { self = .number(v) } else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) } else { self = .object(try c.decode([String: JSON].self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self { case .object(let v): try c.encode(v); case .array(let v): try c.encode(v); case .string(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .number(let v): try c.encode(v); case .null: try c.encodeNil() }
    }
}
/// A picture as plain sRGB bytes, so that two files are compared by what they show.
struct Picture {
    let width: Int, height: Int; var bytes: [UInt8]
    static let info = CGImageAlphaInfo.premultipliedLast.rawValue, space = CGColorSpace(name: CGColorSpace.sRGB)!
    init?(_ u: URL) {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        let w = i.width, h = i.height; width = w; height = h; bytes = [UInt8](repeating: 0, count: w * h * 4)
        let done = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Self.space, bitmapInfo: Self.info) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }
        if !done { return nil }
    }
    /// One colour all over: something was not drawn.
    var isBlank: Bool {
        for i in stride(from: 4, to: bytes.count, by: 4) { for c in 0..<4 where bytes[i + c] != bytes[c] { return false } }
        return true
    }
    func write(_ u: URL) {
        var b = bytes
        b.withUnsafeMutableBytes { p in
            guard let i = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: Self.space, bitmapInfo: Self.info)?.makeImage(), let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d)
        }
    }
    /// The changed pixels in red over a faded copy, how many there are, the largest step and the box around them.
    func difference(from o: Picture, slack: Int) -> (picture: Picture, count: Int, most: Int, box: (Int, Int, Int, Int)) {
        var out = self, count = 0, most = 0, x0 = width, y0 = height, x1 = 0, y1 = 0
        for i in 0..<width * height {
            var d = 0; for c in 0..<4 { d = max(d, abs(Int(bytes[i * 4 + c]) - Int(o.bytes[i * 4 + c]))) }
            most = max(most, d)
            if d > slack { count += 1; let x = i % width, y = i / width; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y); out.bytes.replaceSubrange(i * 4..<i * 4 + 4, with: [255, 0, 60, 255]) }
            else { for c in 0..<3 { out.bytes[i * 4 + c] = UInt8(190 + Int(bytes[i * 4 + c]) / 4) }; out.bytes[i * 4 + 3] = 255 }
        }
        return (out, count, most, (x0, y0, x1 - x0 + 1, y1 - y0 + 1))
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath), home = root.appendingPathComponent("Tests/Screens"), out = root.appendingPathComponent("build/screens")
let onGitHub = ProcessInfo.processInfo.environment["CI"] != nil
func stop(_ s: String) -> Never { print("✗ \(s)"); exit(1) }
func shell(_ a: [String]) -> String? {
    let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = a; p.standardOutput = o
    guard (try? p.run()) != nil else { return nil }; let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
}
let list: List
do { list = try JSONDecoder().decode(List.self, from: Data(contentsOf: home.appendingPathComponent("shots.json"))) } catch { stop("Tests/Screens/shots.json cannot be read: \(error)") }
if list.shots.isEmpty || Set(list.shots.map(\.name)).count != list.shots.count { stop("shots.json needs at least one screen, each with its own name") }
let recorded = home.appendingPathComponent("macos.txt")
let extra = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).filter { f in f.hasSuffix(".png") && !list.shots.contains { $0.name + ".png" == f } }.sorted()

if CommandLine.arguments.dropFirst().first == "accept" {
    guard let commit = shell(["git", "rev-parse", "HEAD"]), let run = shell(["gh", "run", "list", "--commit", commit, "--json", "databaseId,status,workflowName", "-q", "[.[] | select(.workflowName == \"Screens\" and .status == \"completed\")][0].databaseId // \"\""]), !run.isEmpty else { stop("GitHub has no finished run of screens.yml for this commit") }
    let d = root.appendingPathComponent("build/screens-from-github"); try? fm.removeItem(at: d)
    guard shell(["gh", "run", "download", run, "--name", "screens", "--dir", d.path]) != nil else { stop("The pictures of run \(run) could not be downloaded") }
    // All or nothing: a run in which a screen could not be drawn is no reference.
    for s in list.shots where Picture(d.appendingPathComponent("drawn/\(s.name).png")) == nil { stop("Run \(run) did not draw \(s.name)") }
    for f in extra { try? fm.removeItem(at: home.appendingPathComponent(f)); print("- \(f)") }
    func take(_ from: String, _ to: String) {
        let t = home.appendingPathComponent(to); try? fm.removeItem(at: t)
        do { try fm.copyItem(at: d.appendingPathComponent(from), to: t); print("+ \(to)") } catch { stop("\(to): \(error.localizedDescription)") }
    }
    for s in list.shots { take("drawn/\(s.name).png", "\(s.name).png") }
    take("macos.txt", "macos.txt")
    print("Look at the pictures in Tests/Screens before you commit them."); exit(0)
}

let v = ProcessInfo.processInfo.operatingSystemVersion, system = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
let wanted = (try? String(contentsOf: recorded, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
let comparable = wanted == nil || wanted!.split(separator: ".").first == system.split(separator: ".").first
try? fm.removeItem(at: out)
for d in ["drawn", "difference"] { try! fm.createDirectory(at: out.appendingPathComponent(d), withIntermediateDirectories: true) }
try! system.write(to: out.appendingPathComponent("macos.txt"), atomically: true, encoding: .utf8)
let app = root.appendingPathComponent(list.app); guard fm.isExecutableFile(atPath: app.path) else { stop("Build the app first: \(list.app) is not there") }

/// Starts the app with a data folder of its own and waits for the picture. Returns what went wrong.
func draw(_ s: Shot, to png: URL) throws -> String? {
    let data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("screens-\(UUID().uuidString)"); defer { try? fm.removeItem(at: data) }
    let user = data.appendingPathComponent("user"); try fm.createDirectory(at: user, withIntermediateDirectories: true)
    func fill(_ t: String) -> String { t.replacingOccurrences(of: "$DATA", with: data.path).replacingOccurrences(of: "$OUT", with: png.path) }
    func place(_ f: String) throws -> URL { let u = data.appendingPathComponent(f); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); return u }
    let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes
    for (f, j) in s.files ?? [:] {
        var text = String(decoding: try e.encode(j), as: UTF8.self); if case .string(let t) = j { text = t }
        try fill(text).write(to: place(f), atomically: true, encoding: .utf8)
    }
    for (f, from) in s.copies ?? [:] { try fm.copyItem(at: home.appendingPathComponent(from), to: place(f)) }
    let p = Process(), mine = ProcessInfo.processInfo.environment
    p.executableURL = app; p.currentDirectoryURL = data
    // Nothing of the person or the machine: another home, English, one time zone.
    var env: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": user.path, "CFFIXED_USER_HOME": user.path, "TZ": "Europe/Rome", "LANG": "en_US.UTF-8"]
    for k in ["USER", "TMPDIR"] { env[k] = mine[k] }
    for (k, v) in list.env { env[k] = fill(v) }
    for (k, v) in s.env ?? [:] { env[k] = fill(v) }
    p.environment = env
    var settings: [String: String] = ["AppleLocale": "en_US", "AppleLanguages": "(en)", "AppleShowScrollBars": "WhenScrolling"]
    for (k, v) in list.settings ?? [:] { settings[k] = v }
    for (k, v) in s.settings ?? [:] { settings[k] = v }
    p.arguments = settings.sorted { $0.key < $1.key }.flatMap { ["-" + $0.key, fill($0.value)] }
    let done = DispatchSemaphore(value: 0); p.terminationHandler = { _ in done.signal() }
    try p.run()
    if done.wait(timeout: .now() + 60) == .timedOut { kill(p.processIdentifier, SIGKILL); done.wait(); return "the app gave no picture in a minute" }
    if p.terminationReason == .uncaughtSignal { return "the app crashed (signal \(p.terminationStatus))" }
    if p.terminationStatus == 3 { return "the screen never stopped moving" }
    if p.terminationStatus != 0 { return "the app ended with code \(p.terminationStatus)" }
    return fm.fileExists(atPath: png.path) ? nil : "the app ended without a picture"
}

var bad = 0, compared = 0
func fail(_ s: String) { bad += 1; print("✗ \(s)") }
for s in list.shots {
    let png = out.appendingPathComponent("drawn/\(s.name).png")
    do { if let problem = try draw(s, to: png) { fail("\(s.name): \(problem)"); continue } } catch { fail("\(s.name): \(error.localizedDescription)"); continue }
    guard let new = Picture(png) else { fail("\(s.name): the picture cannot be read"); continue }
    if new.isBlank { fail("\(s.name): the picture is empty"); continue }
    if !comparable { print("· \(s.name): drawn, not compared"); continue }
    let file = home.appendingPathComponent("\(s.name).png")
    guard fm.fileExists(atPath: file.path) else { fail("\(s.name): there is no reference picture yet"); continue }
    guard let old = Picture(file) else { fail("\(s.name): the reference picture cannot be read"); continue }
    compared += 1
    guard old.width == new.width, old.height == new.height else { fail("\(s.name): \(new.width) × \(new.height) pixels, it was \(old.width) × \(old.height)"); continue }
    if old.bytes == new.bytes { print("✓ \(s.name)"); continue }
    let d = new.difference(from: old, slack: s.slack ?? 0)
    if d.count == 0 { print("✓ \(s.name) (colours up to \(d.most) apart)"); continue }
    d.picture.write(out.appendingPathComponent("difference/\(s.name).png"))
    fail("\(s.name): \(d.count) pixels changed, by up to \(d.most) of 255, in \(d.box.2) × \(d.box.3) at \(d.box.0), \(d.box.1)")
}
for f in extra { fail("\(f): no screen in shots.json goes with this reference") }
print("Drawn on macOS \(system)" + (wanted == nil ? "" : ", references from macOS \(wanted!)") + ". Pictures: build/screens")
if !comparable {
    print("Text is drawn differently by another macOS, so nothing was compared.")
    if onGitHub { print("Accept the new pictures: swift -O scripts/screens.swift accept"); exit(1) } // never green without a comparison
} else if bad == 0, compared != list.shots.count { stop("only \(compared) of \(list.shots.count) screens were compared") }
if bad > 0 { print("\(bad) to look at. If the change is wanted: swift -O scripts/screens.swift accept"); exit(1) }
