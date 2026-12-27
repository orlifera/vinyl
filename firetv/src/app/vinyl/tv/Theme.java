package app.vinyl.tv;

import android.graphics.Color;

/** Colour themes: which scene art to load and the colours of the panels around it. */
enum Theme {
    GREEN("Green", "scenes-green", Color.rgb(13, 24, 18), Color.rgb(228, 240, 226), Color.rgb(170, 228, 160),
            Color.rgb(190, 235, 190), Color.rgb(214, 240, 200), Color.rgb(10, 17, 13)),
    WINE("Wine", "scenes-wine", Color.rgb(28, 11, 15), Color.rgb(244, 228, 230), Color.rgb(240, 168, 178),
            Color.rgb(235, 175, 185), Color.rgb(246, 212, 216), Color.rgb(20, 8, 11)),
    GRAY("Gray", "scenes-gray", Color.rgb(20, 21, 23), Color.rgb(232, 234, 238), Color.rgb(205, 210, 220),
            Color.rgb(200, 205, 215), Color.rgb(226, 229, 235), Color.rgb(14, 15, 17)),
    WARM("Warm", "scenes", Color.rgb(23, 19, 15), Color.rgb(243, 234, 219), Color.rgb(255, 214, 150),
            Color.rgb(255, 236, 200), Color.rgb(255, 236, 205), Color.rgb(16, 13, 11));

    final String label, sceneRoot;
    /** Panel background, body text, highlighted value, focused-row highlight, progress fill, wall background. */
    final int panel, text, accent, focus, progress, wall;

    Theme(String label, String sceneRoot, int panel, int text, int accent, int focus, int progress, int wall) {
        this.label = label; this.sceneRoot = sceneRoot; this.panel = panel; this.text = text;
        this.accent = accent; this.focus = focus; this.progress = progress; this.wall = wall;
    }

    int text(int alpha) { return Color.argb(alpha, Color.red(text), Color.green(text), Color.blue(text)); }

    int panel(int alpha) { return Color.argb(alpha, Color.red(panel), Color.green(panel), Color.blue(panel)); }

    Theme next(int dir) {
        Theme[] all = values();
        return all[(ordinal() + (dir < 0 ? all.length - 1 : 1)) % all.length];
    }

    static Theme named(String name) {
        for (Theme t : values()) if (t.name().equalsIgnoreCase(name)) return t;
        return GREEN;
    }
}
