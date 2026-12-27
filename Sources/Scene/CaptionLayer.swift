import AppKit
import QuartzCore

/// Text on the wallpaper (screen space): song title and artist with a progress line, bottom
/// left; the current lyric line and the next one, bottom right. Kept inside the screen's visible
/// area (clear of the Dock and menu bar). Sized from the screen height, like the TV's.
final class CaptionLayer: CALayer {
    private let title = CATextLayer(), artist = CATextLayer(), lyricNow = CATextLayer(), lyricNext = CATextLayer()
    private let track = CALayer(), fill = CALayer()
    private var titleText: String?, artistText: String?, nowText: String?, nextText: String?
    private var progress: (fraction: Double, perSecond: Double)?
    private var insets = NSEdgeInsetsZero

    override init() {
        super.init()
        actions = RecordLayer.noActions
        for t in [title, artist, lyricNow, lyricNext] {
            t.isWrapped = true
            t.truncationMode = .end
            t.shadowOpacity = 0.85
            t.shadowRadius = 5
            t.shadowOffset = CGSize(width: 0, height: -1)
            t.opacity = 0
            addSublayer(t)
        }
        for t in [lyricNow, lyricNext] { t.alignmentMode = .right }
        track.backgroundColor = NSColor(white: 1, alpha: 0.28).cgColor
        fill.backgroundColor = NSColor(white: 1, alpha: 0.9).cgColor
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        track.addSublayer(fill)
        track.opacity = 0
        addSublayer(track)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Content

    /// nil hides (fades out).
    func setSong(title t: String?, artist a: String?) {
        guard t != titleText || a != artistText else { return }
        titleText = t
        artistText = a
        layoutText()
    }

    /// `fraction` 0…1 now, moving at `perSecond` (0 when paused); nil hides the line.
    func setProgress(_ p: (fraction: Double, perSecond: Double)?) {
        let shownBefore = progress != nil
        progress = p
        if shownBefore != (p != nil) { layoutText() }   // the song title sits above the line
        layoutProgress()
    }

    func setLyric(now: String?, next: String?) {
        guard now != nowText || next != nextText else { return }
        nowText = now
        nextText = next
        layoutText()
    }

    /// The part of the layer clear of the Dock and menu bar.
    func setInsets(_ i: NSEdgeInsets) {
        insets = i
        layoutText()
        layoutProgress()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        layoutText()
        layoutProgress()
    }

    // MARK: - Layout

    private var unit: CGFloat { max(0.5, bounds.height / 1080) }
    private var left: CGFloat { insets.left + bounds.width * 0.045 }
    private var right: CGFloat { bounds.width - insets.right - bounds.width * 0.045 }
    private var bottom: CGFloat { insets.bottom + bounds.height * 0.045 }
    private var column: CGFloat { bounds.width * 0.40 }

    private func attributed(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: NSColor(white: 1, alpha: alpha)])
    }

    /// Height for the text wrapped to `width`, at most `lines` lines.
    private func height(_ s: NSAttributedString, width: CGFloat, lines: Int) -> CGFloat {
        let font = s.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let lineH = ceil((font?.ascender ?? 12) - (font?.descender ?? -4) + (font?.leading ?? 0)) + 1
        let needed = s.boundingRect(with: CGSize(width: width - 4, height: 1e6), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        let n = max(1, min(lines, Int(ceil(needed / lineH - 0.2))))
        return lineH * CGFloat(n) + 2
    }

    private func place(_ layer: CATextLayer, _ s: NSAttributedString?, x: CGFloat, y: CGFloat, width: CGFloat, lines: Int) -> CGFloat {
        guard let s else {
            layer.opacity = 0
            return 0
        }
        let h = height(s, width: width, lines: lines)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(x: x, y: y, width: width, height: h)
        layer.contentsScale = contentsScale
        CATransaction.commit()
        if (layer.string as? NSAttributedString)?.string != s.string { layer.string = s }
        layer.opacity = 1
        return h
    }

    private func layoutText() {
        let u = unit, w = column
        // Bottom left: progress line, artist, title (growing upward).
        var y = bottom + (progress == nil ? 0 : u * 12)
        y += place(artist, artistText.map { attributed($0, size: 19 * u * 1.25, weight: .regular, alpha: 0.86) },
                   x: left, y: y, width: w, lines: 1)
        _ = place(title, titleText.map { attributed($0, size: 30 * u * 1.25, weight: .bold, alpha: 1) },
                  x: left, y: y + u * 2, width: w, lines: 2)
        // Bottom right: next line (dim), current line above it.
        let ly = bottom + place(lyricNext, nextText.map { attributed($0, size: 19 * u * 1.25, weight: .regular, alpha: 0.6) },
                    x: right - w, y: bottom, width: w, lines: 2)
        _ = place(lyricNow, nowText.map { attributed($0.isEmpty ? "♪" : $0, size: 26 * u * 1.25, weight: .bold, alpha: 1) },
                  x: right - w, y: ly + u * 4, width: w, lines: 2)
    }

    private func layoutProgress() {
        let u = unit, width = min(column, 360 * u)
        guard let p = progress else { track.opacity = 0; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: left, y: bottom, width: width, height: max(2, u * 0.25))
        track.cornerRadius = track.bounds.height / 2
        fill.cornerRadius = track.cornerRadius
        fill.position = CGPoint(x: 0, y: track.bounds.midY)
        let now = CGFloat(min(1, max(0, p.fraction))) * width
        fill.bounds = CGRect(x: 0, y: 0, width: now, height: track.bounds.height)
        fill.removeAnimation(forKey: "run")
        track.opacity = 1
        CATransaction.commit()
        // While playing: one animation to the end of the song (no per-frame work in the app).
        if p.perSecond > 0 {
            let remaining = (1 - p.fraction) / p.perSecond
            guard remaining > 0.5 else { return }
            let a = CABasicAnimation(keyPath: "bounds.size.width")
            a.fromValue = now
            a.toValue = width
            a.duration = remaining
            a.isRemovedOnCompletion = false
            a.fillMode = .forwards
            fill.add(a, forKey: "run")
        }
    }
}
