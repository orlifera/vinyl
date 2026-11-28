package app.vinyl.tv;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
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
import java.util.LinkedHashMap;
import java.util.Map;

import io.nayuki.qrcodegen.QrCode;

/**
 * Full-screen turntable. Remote: ◀ ▶ change scene, OK shows the song, ☰ (menu) connects
 * or switches the Spotify account.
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
    /** Screen care: the subtitle wanders this far (dp) around its spot, very slowly. */
    private static final float CAPTION_DRIFT_DP = 10;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private HandlerThread worker;
    private Handler bg;
    private SharedPreferences prefs;
    private Spotify spotify;
    private LoginServer loginServer;
    private final Renderers renderers = new Renderers();

    private SceneView sceneView;
    private LinearLayout caption, panel;
    private TextView captionTitle, captionDetail, panelTitle, panelText, panelHint, sceneLabel;
    private ImageView qrView;

    private int sceneIndex;
    private boolean started;
    private String shownTrackKey = "", shownArtUrl;
    private boolean playing;
    private final Map<String, Bitmap> artCache = new LinkedHashMap<String, Bitmap>(8, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, Bitmap> e) { return size() > 8; }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setTurnScreenOn(true);       // only takes effect when launched to wake the TV
        setShowWhenLocked(true);
        prefs = getSharedPreferences("vinyl", MODE_PRIVATE);
        WatchService.start(this);
        spotify = new Spotify(this, getString(R.string.spotify_client_id).trim());
        loginServer = new LoginServer(spotify, this);
        buildViews();
        sceneIndex = Scene.indexOf(prefs.getString("scene", Scene.IDS[0]));
        loadScene(false);
    }

    @Override
    protected void onStart() {
        super.onStart();
        started = true;
        worker = new HandlerThread("vinyl-poll");
        worker.start();
        bg = new Handler(worker.getLooper());
        // Spotify is optional (the soundbar covers AirPlay), so the QR panel only comes up
        // by itself until someone closes it once.
        if (!spotify.isLinked() && !prefs.getBoolean("panelDismissed", false)) showPanel();
        else hidePanel();
        bg.post(poll);
        ui.post(driftCaption);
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
        sceneView.setSpinning(false);
        playing = false;      // so reopening re-applies keep-awake
        shownTrackKey = "";   // and re-shows the subtitle
        ui.removeCallbacks(driftCaption);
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

        caption = new LinearLayout(this);
        caption.setOrientation(LinearLayout.VERTICAL);
        captionTitle = text(30, Color.WHITE, true);
        captionDetail = text(19, Color.argb(220, 243, 234, 219), false);
        caption.addView(captionTitle, wrap());
        caption.addView(captionDetail, wrap());
        caption.setAlpha(0);
        FrameLayout.LayoutParams clp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.START);
        clp.setMargins(dp(56), 0, dp(56), dp(44));
        root.addView(caption, clp);

        sceneLabel = text(18, Color.WHITE, true);
        sceneLabel.setAlpha(0);
        FrameLayout.LayoutParams slp = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.START);
        slp.setMargins(dp(56), dp(40), 0, 0);
        root.addView(sceneLabel, slp);

        panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setGravity(Gravity.CENTER_HORIZONTAL);
        panel.setPadding(dp(40), dp(32), dp(40), dp(32));
        GradientDrawable bgd = new GradientDrawable();
        bgd.setColor(Color.argb(235, 23, 19, 15));
        bgd.setCornerRadius(dp(20));
        panel.setBackground(bgd);
        panelTitle = text(26, Color.WHITE, true);
        panelTitle.setGravity(Gravity.CENTER);
        qrView = new ImageView(this);
        qrView.setScaleType(ImageView.ScaleType.FIT_CENTER);
        panelText = text(17, Color.argb(230, 243, 234, 219), false);
        panelText.setGravity(Gravity.CENTER);
        panelText.setMaxWidth(dp(380));
        panelHint = text(13, Color.argb(150, 243, 234, 219), false);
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

    // MARK: - Scenes

    private void loadScene(boolean announce) {
        try {
            sceneView.setScene(new Scene(getAssets(), Scene.IDS[sceneIndex]));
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
            Spotify.NowPlaying np;
            // The speaker in this room wins: what's playing here beats the Spotify account
            // playing elsewhere. (Spotify Connect to the speaker shows up via the speaker too.)
            if (bar != null && bar.playing) np = bar;
            else if (sp != null && sp.playing) np = sp;
            else np = bar != null ? bar : sp;
            if (np == null) next = 6000;
            Bitmap art = np != null && np.artUrl != null ? artwork(np.artUrl) : null;
            final Spotify.NowPlaying fnp = np;
            ui.post(() -> show(fnp, art));
            Handler h = bg;
            if (h != null) h.postDelayed(this, next);
        }
    };

    private long spotifyPausedUntil;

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
        lastNowPlaying = np;
    }

    private Spotify.NowPlaying lastNowPlaying;

    /** Subtitle: song and artist, shown while music plays. A new song crossfades in. */
    private void showCaption(Spotify.NowPlaying np) {
        ui.removeCallbacks(hideCaption);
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

    private final Runnable hideCaption = () -> caption.animate().alpha(0).setDuration(1500).start();

    /** Moves the subtitle to a new nearby spot over two minutes, then again. */
    private final Runnable driftCaption = new Runnable() {
        @Override public void run() {
            double t = System.currentTimeMillis() / 1000.0;
            float d = dp(CAPTION_DRIFT_DP);
            caption.animate().translationX((float) (d * Math.sin(t / 97)))
                    .translationY((float) (d * Math.sin(t / 131))).setDuration(120_000)
                    .setInterpolator(new android.view.animation.LinearInterpolator()).start();
            ui.postDelayed(this, 120_000);
        }
    };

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
        switch (keyCode) {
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
                else showPanel();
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
