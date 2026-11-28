package app.vinyl.tv;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.Calendar;

/** Preferences, shared by the activity and WatchService. Changed from the ☰ settings panel. */
final class Settings {
    static final String WAKE_TV = "wakeTv", QUIET_HOURS = "quietHours", SUBTITLE = "subtitle",
            PROGRESS = "progress", LYRICS = "lyrics", WALL = "wall";
    /** No waking the TV between these hours (when QUIET_HOURS is on). */
    static final int QUIET_FROM = 23, QUIET_TO = 8;

    private final SharedPreferences prefs;

    Settings(Context c) { prefs = c.getSharedPreferences("vinyl", Context.MODE_PRIVATE); }

    boolean get(String key) {
        // Everything defaults to on.
        return prefs.getBoolean(key, true);
    }

    void toggle(String key) { prefs.edit().putBoolean(key, !get(key)).apply(); }

    /** Scene colours: green (default) or the original warm ones. */
    boolean green() { return prefs.getBoolean("green", true); }

    void setGreen(boolean on) { prefs.edit().putBoolean("green", on).apply(); }

    String sceneRoot() { return green() ? "scenes-green" : "scenes"; }

    /** May WatchService switch the TV on right now? */
    boolean mayWakeTv() {
        if (!get(WAKE_TV)) return false;
        if (!get(QUIET_HOURS)) return true;
        int h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY);
        return !(h >= QUIET_FROM || h < QUIET_TO);
    }
}
