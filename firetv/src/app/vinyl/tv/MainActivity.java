package app.vinyl.tv;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import io.nayuki.qrcodegen.QrCode;

/**
 * Full-screen turntable. Remote: ◀ ▶ change scene, OK shows the song, ☰ (menu) opens settings
 * (including Spotify). When nothing has played for a while, a wall of recent albums drifts by.
 */
public final class MainActivity extends Activity implements LoginServer.Listener {
    /** Set by WatchService when it opens Vinyl from standby: switch the screen on. */
    static final String EXTRA_WAKE = "wake";
    /** On screen right now (WatchService doesn't reopen it). */
    static volatile boolean visible;
    private static final String TAG = "Vinyl";
    /** After this long paused, let the TV's screensaver / sleep take over (OLED care). */
    private static final long AWAKE_AFTER_PAUSE_MS = 5 * 60_000;
    /** The subtitle fades out this long after the music pauses or stops. */
    private static final long CAPTION_AFTER_PAUSE_MS = 60_000;
    /** Nothing playing this long: show the wall of recent albums. */
    private static final long WALL_AFTER_MS = 2 * 60_000;
    /** Screen care: the subtitle wanders this far (dp) around its spot, very slowly. */
    private static final float CAPTION_DRIFT_DP = 10;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private HandlerThread worker, artWorker;
    private Handler bg, art;   // now playing / paintings (separate, so a slow download never delays the music)
    private SharedPreferences prefs;
    private Settings settings;
    private Spotify spotify;
    private LoginServer loginServer;
    private final Renderers renderers = new Renderers();
    private final Lyrics lyrics = new Lyrics();
    private History history;
    private Paintings paintings;
    /** A new painting on the wall this often. */
    private static final long PAINTING_MS = 30_000;

    private SceneView sceneView;
    private WallView wall;
    private LinearLayout caption, lyricBox, panel;
    private SettingsPanel settingsPanel;
    private ProgressLine progress;
    private TextView captionTitle, captionDetail, lyricNow, lyricNext, panelTitle, panelText, panelHint, sceneLabel;
    private ImageView qrView;

    private int sceneIndex;
    private boolean started;
    private String shownTrackKey = "", shownArtUrl, lyricsKey, historyUrl;
    private boolean playing;
    private Spotify.NowPlaying lastNowPlaying;
    private List<Lyrics.Line> lyricLines;
    private int lyricIndex = -2;
    private long idleSince;
    private long spotifyPausedUntil;
    private final Map<String, Bitmap> artCache = new LinkedHashMap<String, Bitmap>(8, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, Bitmap> e) { return size() > 8; }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setTurnScreenOn(true);       // only takes effect when launched to wake the TV
        setShowWhenLocked(true);
        prefs = getSharedPreferences("vinyl", MODE_PRIVATE);
        settings = new Settings(this);
        history = new History(this);
        paintings = new Paintings(this);
        WatchService.start(this);
        spotify = new Spotify(this, getString(R.string.spotify_client_id).trim());
        loginServer = new LoginServer(spotify, this);
        buildViews();
        sceneView.setZoom(Settings.SIZE_ZOOM[settings.size()]);
        sceneIndex = Scene.indexOf(prefs.getString("scene", Scene.IDS[0]));
        loadScene(false);
        applyTheme();
    }

    /** Panels, text and progress line in the colour theme's tones. */
    private void applyTheme() {
        Theme t = settings.theme();
        GradientDrawable bgd = new GradientDrawable();
        bgd.setColor(t.panel(235));
        bgd.setCornerRadius(dp(20));
        panel.setBackground(bgd);
        captionDetail.setTextColor(t.text(220));
        lyricNext.setTextColor(t.text(150));
        panelText.setTextColor(t.text(230));
        panelHint.setTextColor(t.text(150));
        progress.setFill(t.progress);
        settingsPanel.setTheme(t);
        wall.setBackgroundTone(t.wall);
    }

    @Override
    protected void onStart() {
        super.onStart();
        started = true;
        worker = new HandlerThread("vinyl-poll");
        worker.start();
        bg = new Handler(worker.getLooper());
        artWorker = new HandlerThread("vinyl-paintings");
        artWorker.start();
        art = new Handler(artWorker.getLooper());
        // Spotify is optional (the soundbar covers AirPlay), so the QR panel only comes up
        // by itself until someone closes it once.
        if (!spotify.isLinked() && !prefs.getBoolean("panelDismissed", false)) showPanel();
        else hidePanel();
        idleSince = SystemClock.uptimeMillis();
        bg.post(poll);
        art.post(nextPainting);
        ui.post(driftCaption);
        ui.post(tick);
        handleDebug(getIntent());
    }

    @Override
    protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleDebug(intent);
    }

    /** Debug builds only: am start -n app.vinyl.tv/.MainActivity --es demo_art URL --ez demo_playing true */
    private void handleDebug(android.content.Intent intent) {
        // Off in release builds: any app on the TV could send this intent.
        if ((getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0) return;
        final String url = intent.getStringExtra("demo_art");
        if (url == null || !url.startsWith("https://") || bg == null) return;
        final boolean play = intent.getBooleanExtra("demo_playing", true);
        bg.post(() -> {
            Spotify.NowPlaying np = new Spotify.NowPlaying();
            np.title = "Demo track"; np.artist = "Vinyl"; np.album = "Test cover";
            np.trackKey = url; np.artUrl = url; np.playing = play;
            Bitmap art = artwork(url);
            ui.post(() -> { hidePanel(); show(np, art); });
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
    }

    @Override
    protected void onPause() {
        super.onPause();
        visible = false;
    }

    @Override
    protected void onStop() {
        super.onStop();
        started = false;
        loginServer.stop();
        worker.quitSafely();
        worker = null;
        bg = null;
        artWorker.quitSafely();
        artWorker = null;
        art = null;
        sceneView.setSpinning(false);
        playing = false;      // so reopening re-applies keep-awake
        shownTrackKey = "";   // and re-shows the subtitle
        ui.removeCallbacks(driftCaption);
        ui.removeCallbacks(tick);
        hideWall();
        setAwake(false);
    }

    // MARK: - Views

    private int dp(float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics()));
    }

    private void buildViews() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        sceneView = new SceneView(this);
        root.addView(sceneView, new FrameLayout.LayoutParams(-1, -1));

        // Subtitle (bottom left): song, artist, progress line.
        caption = new LinearLayout(this);
        caption.setOrientation(LinearLayout.VERTICAL);
        captionTitle = text(30, Color.WHITE, true);
        captionDetail = text(19, Color.argb(220, 228, 240, 226), false);
        progress = new ProgressLine(this);
        // Title and lyrics each get their own half of the bottom edge, so they never overlap.
        for (TextView t : new TextView[]{captionTitle, captionDetail}) {
            t.setMaxWidth(dp(400));
            t.setMaxLines(2);
            t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        }
        caption.addView(captionTitle, wrap());
        caption.addView(captionDetail, wrap());
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(dp(300), dp(10));
        plp.setMargins(0, dp(10), 0, 0);
        caption.addView(progress, plp);
        caption.setAlpha(0);
        FrameLayout.LayoutParams clp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.START);
        clp.setMargins(dp(56), 0, dp(56), dp(40));
        root.addView(caption, clp);

        // Lyrics (bottom right): the current line, and the next one dimmed.
        lyricBox = new LinearLayout(this);
        lyricBox.setOrientation(LinearLayout.VERTICAL);
        lyricBox.setGravity(Gravity.END);
        lyricNow = text(26, Color.WHITE, true);
        lyricNext = text(19, Color.argb(150, 228, 240, 226), false);
        for (TextView t : new TextView[]{lyricNow, lyricNext}) {
            t.setGravity(Gravity.END);
            t.setMaxWidth(dp(400));
        }
        lyricBox.addView(lyricNow, wrap());
        LinearLayout.LayoutParams nlp = wrap();
        nlp.setMargins(0, dp(6), 0, 0);
        lyricBox.addView(lyricNext, nlp);
        lyricBox.setAlpha(0);
        FrameLayout.LayoutParams llp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.END);
        llp.setMargins(dp(56), 0, dp(56), dp(44));
        root.addView(lyricBox, llp);

        // Wall of recent albums, over the scene, under the panels.
        wall = new WallView(this);
        wall.setVisibility(View.GONE);
        root.addView(wall, new FrameLayout.LayoutParams(-1, -1));

        sceneLabel = text(18, Color.WHITE, true);
        sceneLabel.setAlpha(0);
        FrameLayout.LayoutParams slp = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.START);
        slp.setMargins(dp(56), dp(40), 0, 0);
        root.addView(sceneLabel, slp);

        settingsPanel = new SettingsPanel(this);
        settingsPanel.setVisibility(View.GONE);
        root.addView(settingsPanel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

        panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setGravity(Gravity.CENTER_HORIZONTAL);
        panel.setPadding(dp(40), dp(32), dp(40), dp(32));
        GradientDrawable bgd = new GradientDrawable();
        bgd.setColor(Color.argb(235, 13, 24, 18));
        bgd.setCornerRadius(dp(20));
        panel.setBackground(bgd);
        panelTitle = text(26, Color.WHITE, true);
        panelTitle.setGravity(Gravity.CENTER);
        qrView = new ImageView(this);
        qrView.setScaleType(ImageView.ScaleType.FIT_CENTER);
        panelText = text(17, Color.argb(230, 228, 240, 226), false);
        panelText.setGravity(Gravity.CENTER);
        panelText.setMaxWidth(dp(380));
        panelHint = text(13, Color.argb(150, 228, 240, 226), false);
        panelHint.setGravity(Gravity.CENTER);
        panel.addView(panelTitle, wrap());
        LinearLayout.LayoutParams qlp = new LinearLayout.LayoutParams(dp(240), dp(240));
        qlp.setMargins(0, dp(20), 0, dp(20));
        panel.addView(qrView, qlp);
        panel.addView(panelText, wrap());
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(-2, -2);
        hlp.setMargins(0, dp(14), 0, 0);
        panel.addView(panelHint, hlp);
        panel.setVisibility(View.GONE);
        root.addView(panel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

        setContentView(root);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    private static LinearLayout.LayoutParams wrap() { return new LinearLayout.LayoutParams(-2, -2); }

    private TextView text(float sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setTypeface(bold ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
        t.setShadowLayer(dp(6), 0, dp(1), Color.argb(200, 0, 0, 0));
        return t;
    }

    /** Thin progress line under the subtitle. */
    private static final class ProgressLine extends View {
        float fraction = -1;
        private final Paint track = new Paint(Paint.ANTI_ALIAS_FLAG), fill = new Paint(Paint.ANTI_ALIAS_FLAG);

        ProgressLine(android.content.Context c) {
            super(c);
            track.setColor(Color.argb(70, 255, 255, 255));
        }

        void setFill(int color) {
            fill.setColor(Color.argb(230, Color.red(color), Color.green(color), Color.blue(color)));
            invalidate();
        }

        void set(float f) {
            if (Math.abs(f - fraction) < 0.0005f) return;
            fraction = f;
            invalidate();
        }

        @Override
        protected void onDraw(Canvas c) {
            if (fraction < 0) return;
            float h = Math.max(2, getHeight() * 0.3f), y = (getHeight() - h) / 2, r = h / 2;
            fill.setShadowLayer(4, 0, 1, Color.argb(160, 0, 0, 0));
            c.drawRoundRect(0, y, getWidth(), y + h, r, r, track);
            c.drawRoundRect(0, y, Math.max(h, getWidth() * fraction), y + h, r, r, fill);
        }
    }

    // MARK: - Scenes

    private void loadScene(boolean announce) {
        try {
            sceneView.setScene(new Scene(getAssets(), settings.theme().sceneRoot, Scene.IDS[sceneIndex]));
        } catch (IOException e) {
            Log.e(TAG, "scene", e);
        }
        prefs.edit().putString("scene", Scene.IDS[sceneIndex]).apply();
        if (announce) {
            sceneLabel.setText(Scene.NAMES[sceneIndex]);
            flash(sceneLabel, 2500);
        }
    }

    private void flash(View v, long ms) {
        v.animate().cancel();
        v.animate().alpha(1).setDuration(250).withEndAction(() ->
                v.animate().alpha(0).setStartDelay(ms).setDuration(600).start()).start();
    }

    // MARK: - Settings (☰)

    private void showSettings() {
        hidePanel();
        List<SettingsPanel.Row> rows = new ArrayList<>();
        rows.add(row("Scene", () -> Scene.NAMES[sceneIndex], dir -> {
            sceneIndex = (sceneIndex + (dir < 0 ? Scene.IDS.length - 1 : 1)) % Scene.IDS.length;
            loadScene(false);
        }));
        rows.add(row("Turntable size", () -> Settings.SIZE_NAMES[settings.size()], dir -> {
            settings.setSize(settings.size() + (dir < 0 ? -1 : 1));
            sceneView.setZoom(Settings.SIZE_ZOOM[settings.size()]);
        }));
        rows.add(row("Colours", () -> settings.theme().label, dir -> {
            settings.setTheme(settings.theme().next(dir));
            loadScene(false);
            applyTheme();
        }));
        rows.add(toggle("Turn the TV on when music starts", Settings.WAKE_TV));
        rows.add(toggle("…but not at night (23:00–8:00)", Settings.QUIET_HOURS));
        rows.add(toggle("Song and artist", Settings.SUBTITLE, this::applyVisibility));
        rows.add(toggle("Progress bar", Settings.PROGRESS, this::applyVisibility));
        rows.add(toggle("Lyrics", Settings.LYRICS, () -> { lyricsKey = null; lyricLines = null; applyVisibility(); }));
        rows.add(toggle("Recently played when idle", Settings.WALL, () -> { if (!settings.get(Settings.WALL)) hideWall(); }));
        rows.add(toggle("Paintings on the wall (▲ ▼ next)", Settings.PAINTINGS, () -> {
            if (settings.get(Settings.PAINTINGS)) skipPainting(); else sceneView.setPainting(null, null, null);
        }));
        rows.add(row("Spotify", () -> spotify.isLinked() ? "Connected" : "Not connected",
                dir -> { settingsPanel.setVisibility(View.GONE); showPanel(); }));
        settingsPanel.setRows(rows);
        settingsPanel.setVisibility(View.VISIBLE);
    }

    private interface Value { String get(); }
    private interface Change { void apply(int dir); }

    private SettingsPanel.Row row(String label, Value value, Change change) {
        return new SettingsPanel.Row() {
            @Override public String label() { return label; }
            @Override public String value() { return value.get(); }
            @Override public void change(int dir) { change.apply(dir); }
        };
    }

    private SettingsPanel.Row toggle(String label, String key) { return toggle(label, key, null); }

    private SettingsPanel.Row toggle(String label, String key, Runnable after) {
        return row(label, () -> settings.get(key) ? "On" : "Off", dir -> {
            settings.toggle(key);
            if (after != null) after.run();
        });
    }

    /** Shows or hides the subtitle parts and lyrics per settings. */
    private void applyVisibility() {
        boolean sub = settings.get(Settings.SUBTITLE);
        captionTitle.setVisibility(sub ? View.VISIBLE : View.GONE);
        captionDetail.setVisibility(sub ? View.VISIBLE : View.GONE);
        progress.setVisibility(settings.get(Settings.PROGRESS) ? View.VISIBLE : View.GONE);
        if (!settings.get(Settings.LYRICS)) lyricBox.animate().alpha(0).setDuration(300).start();
    }

    // MARK: - Spotify link panel

    private void showPanel() {
        panel.setVisibility(View.VISIBLE);
        if (!spotify.hasClientId()) {
            panelTitle.setText("Spotify isn't set up");
            panelText.setText("This build has no Spotify Client ID. See firetv/README.md.");
            qrView.setVisibility(View.GONE);
            panelHint.setText("");
            return;
        }
        String addr = LoginServer.address();
        if (addr == null) {
            panelTitle.setText("Not connected to Wi-Fi");
            panelText.setText("Connect the TV to your home Wi-Fi, then open Vinyl again.");
            qrView.setVisibility(View.GONE);
            panelHint.setText("");
            return;
        }
        String url = loginServer.start(addr);
        panelTitle.setText(spotify.isLinked() ? "Switch Spotify account" : "Connect Spotify");
        panelText.setText("Scan with your phone's camera and tap Agree.\nYour phone needs to be on the same Wi-Fi.");
        panelHint.setText(spotify.isLinked()
                ? "OK to disconnect Spotify   ·   Back to close"
                : "Back to close (AirPlay to the soundbar works without Spotify)");
        qrView.setImageBitmap(qrBitmap(url));
        qrView.setVisibility(View.VISIBLE);
    }

    private void hidePanel() {
        panel.setVisibility(View.GONE);
        loginServer.stop();
    }

    private static Bitmap qrBitmap(String text) {
        QrCode qr = QrCode.encodeText(text, QrCode.Ecc.MEDIUM);
        int border = 2, n = qr.size + 2 * border, scale = 8;
        Bitmap b = Bitmap.createBitmap(n * scale, n * scale, Bitmap.Config.ARGB_8888);
        b.eraseColor(Color.WHITE);
        for (int y = 0; y < qr.size; y++)
            for (int x = 0; x < qr.size; x++)
                if (qr.getModule(x, y))
                    for (int dy = 0; dy < scale; dy++)
                        for (int dx = 0; dx < scale; dx++)
                            b.setPixel((x + border) * scale + dx, (y + border) * scale + dy, Color.BLACK);
        return b;
    }

    @Override
    public void onLoginFinished(String error) {
        ui.post(() -> {
            if (error == null) {
                hidePanel();
                shownTrackKey = "";
                spotifyPausedUntil = 0;
                if (bg != null) { bg.removeCallbacks(poll); bg.post(poll); }
            } else if (panel.getVisibility() == View.VISIBLE) {
                panelText.setText(error);
            }
        });
    }

    // MARK: - Polling

    private final Runnable poll = new Runnable() {
        @Override public void run() {
            try {
                pollOnce();
            } catch (RuntimeException e) {
                Log.w(TAG, "poll", e);   // bad data from a speaker or a server: try again next time
                Handler h = bg;
                if (h != null) h.postDelayed(this, 6000);
            }
        }

        private void pollOnce() {
            // Spotify (if connected) knows what plays on the account anywhere; the soundbar
            // knows what it's playing over AirPlay (e.g. Apple Music from an iPhone).
            Spotify.NowPlaying sp = null;
            long next = 3000;
            if (spotify.isLinked() && System.currentTimeMillis() >= spotifyPausedUntil) {
                try {
                    sp = spotify.currentlyPlaying();
                } catch (Spotify.AuthException e) {
                    Log.w(TAG, "auth: " + e.getMessage());
                    if (!spotify.isLinked()) ui.post(() -> showPanel());
                    spotifyPausedUntil = System.currentTimeMillis() + 60_000;
                } catch (IOException e) {
                    Log.w(TAG, "spotify: " + e.getMessage());
                    long wait = spotify.retryAfter > 0 ? spotify.retryAfter * 1000L : 15_000;
                    spotify.retryAfter = 0;
                    spotifyPausedUntil = System.currentTimeMillis() + wait;
                }
            }
            Spotify.NowPlaying bar = renderers.poll();
            final int volume = renderers.volume;
            ui.post(() -> sceneView.setVolume(volume));
            Spotify.NowPlaying np;
            // The speaker in this room wins: what's playing here beats the Spotify account
            // playing elsewhere. (Spotify Connect to the speaker shows up via the speaker too.)
            if (bar != null && bar.playing) np = bar;
            else if (sp != null && sp.playing) np = sp;
            else np = bar != null ? bar : sp;
            if (np == null) next = 6000;
            Bitmap art = np != null && np.artUrl != null ? artwork(np.artUrl) : null;
            if (np != null && np.playing && art != null && !np.artUrl.equals(historyUrl)) {
                historyUrl = np.artUrl;
                history.add(np, art);
            }
            // Lyrics, once per track.
            if (np != null && settings.get(Settings.LYRICS) && !np.trackKey.equals(lyricsKey)) {
                List<Lyrics.Line> l = lyrics.get(np);
                if (l != null) {
                    final String key = np.trackKey;
                    ui.post(() -> { lyricsKey = key; lyricLines = l; lyricIndex = -2; });
                }
            }
            final Spotify.NowPlaying fnp = np;
            ui.post(() -> show(fnp, art));
            Handler h = bg;
            if (h != null) h.postDelayed(this, next);
        }
    };

    private Bitmap artwork(String url) {
        synchronized (artCache) {
            Bitmap b = artCache.get(url);
            if (b != null) return b;
        }
        try {
            Bitmap b = Spotify.downloadImage(url);
            synchronized (artCache) { artCache.put(url, b); }
            return b;
        } catch (IOException e) {
            Log.w(TAG, "art: " + e.getMessage());
            return null;
        }
    }

    private void show(Spotify.NowPlaying np, Bitmap art) {
        if (!started) return;
        boolean nowPlaying = np != null && np.playing;
        String artUrl = np != null ? np.artUrl : null;
        if (np == null || art != null || artUrl == null) {
            boolean changed = artUrl == null ? shownArtUrl != null : !artUrl.equals(shownArtUrl);
            if (changed) {
                sceneView.setArtwork(art, true);
                shownArtUrl = artUrl;
            }
        }
        sceneView.setSpinning(nowPlaying);
        String key = np != null ? np.trackKey + "|" + np.playing : "";
        if (!key.equals(shownTrackKey)) {
            shownTrackKey = key;
            if (np != null) showCaption(np);
            else { ui.removeCallbacks(hideCaption); hideCaption.run(); }
        }
        if (nowPlaying != playing) {
            playing = nowPlaying;
            setAwake(true);   // playing: stay on; paused: stay on a while, then release
        }
        if (nowPlaying) { idleSince = 0; hideWall(); }
        else if (idleSince == 0) idleSince = SystemClock.uptimeMillis();
        lastNowPlaying = np;
    }

    /** Subtitle: song and artist, shown while music plays. A new song crossfades in. */
    private void showCaption(Spotify.NowPlaying np) {
        ui.removeCallbacks(hideCaption);
        applyVisibility();
        boolean changed = !np.title.contentEquals(captionTitle.getText())
                || !np.artist.contentEquals(captionDetail.getText());
        caption.animate().cancel();
        if (changed && caption.getAlpha() > 0.05f) {
            caption.animate().alpha(0).setDuration(300).withEndAction(() -> {
                setCaptionText(np);
                caption.animate().alpha(1).setDuration(500).start();
            }).start();
        } else {
            if (changed) setCaptionText(np);
            caption.animate().alpha(1).setDuration(500).start();
        }
        if (!np.playing) ui.postDelayed(hideCaption, CAPTION_AFTER_PAUSE_MS);
    }

    private void setCaptionText(Spotify.NowPlaying np) {
        captionTitle.setText(np.title);
        captionDetail.setText(np.artist);
    }

    private final Runnable hideCaption = () -> {
        caption.animate().alpha(0).setDuration(1500).start();
        lyricBox.animate().alpha(0).setDuration(1500).start();
    };

    /** Moves the subtitle and lyrics to a new nearby spot over two minutes, then again. */
    private final Runnable driftCaption = new Runnable() {
        @Override public void run() {
            double t = System.currentTimeMillis() / 1000.0;
            float d = dp(CAPTION_DRIFT_DP);
            for (View v : new View[]{caption, lyricBox}) {
                v.animate().translationX((float) (d * Math.sin(t / 97)))
                        .translationY((float) (d * Math.sin(t / 131))).setDuration(120_000)
                        .setInterpolator(new android.view.animation.LinearInterpolator()).start();
                t += 40;
            }
            ui.postDelayed(this, 120_000);
        }
    };

    // MARK: - Progress, lyrics and the idle wall (4× a second)

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            Spotify.NowPlaying np = lastNowPlaying;
            long pos = np != null ? np.positionNow() : -1;
            float frac = np != null && pos >= 0 && np.durationMs > 0 ? pos / (float) np.durationMs : -1;
            progress.set(frac);
            sceneView.setArm(np != null && np.playing, frac);
            updateLyrics(np, pos);
            if (idleSince > 0 && settings.get(Settings.WALL) && wall.getVisibility() != View.VISIBLE
                    && SystemClock.uptimeMillis() - idleSince > WALL_AFTER_MS && !wallLoading) {
                showWall();
            }
            ui.postDelayed(this, 250);
        }
    };

    private void updateLyrics(Spotify.NowPlaying np, long pos) {
        boolean show = np != null && np.playing && pos >= 0 && settings.get(Settings.LYRICS)
                && lyricLines != null && !lyricLines.isEmpty() && np.trackKey.equals(lyricsKey);
        if (!show) {
            if (lyricBox.getAlpha() > 0 && (np == null || !np.trackKey.equals(lyricsKey) || !settings.get(Settings.LYRICS)))
                lyricBox.animate().alpha(0).setDuration(300).start();
            return;
        }
        int i = Lyrics.indexAt(lyricLines, pos);
        if (i == lyricIndex) return;
        lyricIndex = i;
        String now = i >= 0 ? lyricLines.get(i).text : "";
        String next = i + 1 < lyricLines.size() ? lyricLines.get(i + 1).text : "";
        if (now.isEmpty() && next.isEmpty()) { lyricBox.animate().alpha(0).setDuration(300).start(); return; }
        lyricBox.animate().cancel();
        lyricBox.animate().alpha(0).setDuration(140).withEndAction(() -> {
            lyricNow.setText(now.isEmpty() ? "♪" : now);
            lyricNext.setText(next);
            lyricBox.animate().alpha(1).setDuration(220).start();
        }).start();
    }

    /** Fetches the next painting (off the main thread) and hangs it, then schedules the one after. */
    private final Runnable nextPainting = new Runnable() {
        @Override public void run() {
            Handler h = art;
            if (h == null) return;
            h.removeCallbacks(this);
            if (settings.get(Settings.PAINTINGS)) {
                Object[] r = paintings.next();
                if (r != null) {
                    Paintings.Painting p = (Paintings.Painting) r[0];
                    Bitmap b = (Bitmap) r[1];
                    String caption = p.artist.isEmpty() ? null : p.caption();
                    Bitmap layer = SceneView.bakePainting(sceneView.scene(), b, caption, sceneView.bakeScale());
                    ui.post(() -> { if (started) sceneView.setPainting(b, caption, layer); });
                }
            }
            h.postDelayed(this, PAINTING_MS);
        }
    };

    private void skipPainting() {
        Handler h = art;
        if (h != null) { h.removeCallbacks(nextPainting); h.post(nextPainting); }
    }

    private boolean wallLoading;

    private void showWall() {
        Handler h = bg;
        if (h == null) return;
        wallLoading = true;
        h.post(() -> {
            List<Bitmap> covers = history.covers(30);
            ui.post(() -> {
                wallLoading = false;
                if (!started || idleSince == 0) return;
                wall.setCovers(covers);
                if (!wall.hasCovers()) { idleSince = SystemClock.uptimeMillis(); return; }   // try again later
                wall.setAlpha(0);
                wall.setVisibility(View.VISIBLE);
                wall.animate().alpha(1).setDuration(2000).start();
                hideCaption.run();
            });
        });
    }

    private void hideWall() {
        if (wall.getVisibility() != View.VISIBLE) return;
        wall.animate().cancel();
        wall.animate().alpha(0).setDuration(800).withEndAction(() -> wall.setVisibility(View.GONE)).start();
    }

    // MARK: - Screen

    private final Runnable release = () -> getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

    /** Keeps the TV awake while music plays, and for a few minutes after it stops. */
    private void setAwake(boolean on) {
        ui.removeCallbacks(release);
        if (!on) { release.run(); return; }
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if (!playing) ui.postDelayed(release, AWAKE_AFTER_PAUSE_MS);
    }

    // MARK: - Remote

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (settingsPanel.getVisibility() == View.VISIBLE) {
            if (keyCode == KeyEvent.KEYCODE_BACK || keyCode == KeyEvent.KEYCODE_MENU) {
                settingsPanel.setVisibility(View.GONE);
                return true;
            }
            if (settingsPanel.onKey(keyCode)) return true;
        }
        // Any key while the wall is up: back to the turntable (and start the idle clock over).
        if (wall.getVisibility() == View.VISIBLE && keyCode != KeyEvent.KEYCODE_BACK) {
            hideWall();
            idleSince = SystemClock.uptimeMillis();
            if (keyCode != KeyEvent.KEYCODE_MENU) return true;
        }
        switch (keyCode) {
            case KeyEvent.KEYCODE_DPAD_UP:
            case KeyEvent.KEYCODE_DPAD_DOWN:
                if (settings.get(Settings.PAINTINGS)) skipPainting();
                return true;
            case KeyEvent.KEYCODE_DPAD_LEFT:
                sceneIndex = (sceneIndex + Scene.IDS.length - 1) % Scene.IDS.length;
                loadScene(true);
                return true;
            case KeyEvent.KEYCODE_DPAD_RIGHT:
                sceneIndex = (sceneIndex + 1) % Scene.IDS.length;
                loadScene(true);
                return true;
            case KeyEvent.KEYCODE_DPAD_CENTER:
            case KeyEvent.KEYCODE_ENTER:
                if (panel.getVisibility() == View.VISIBLE && spotify.isLinked()) {
                    spotify.unlink();
                    showPanel();
                    panelTitle.setText("Spotify disconnected");
                    return true;
                }
                if (lastNowPlaying != null) showCaption(lastNowPlaying);
                return true;
            case KeyEvent.KEYCODE_MENU:
                if (panel.getVisibility() == View.VISIBLE) hidePanel();
                showSettings();
                return true;
            case KeyEvent.KEYCODE_BACK:
                if (panel.getVisibility() == View.VISIBLE) {
                    hidePanel();
                    prefs.edit().putBoolean("panelDismissed", true).apply();
                    return true;
                }
                break;
        }
        return super.onKeyDown(keyCode, event);
    }
}
