package app.vinyl.tv;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.app.usage.UsageEvents;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.PowerManager;
import android.util.Log;

/**
 * Runs in the background and opens Vinyl when music starts playing on a speaker on the home
 * network (AirPlay to the soundbar):
 *   - TV on, showing the home screen (or screensaver over it): bring Vinyl to the front.
 *   - TV on, showing anything else (live TV, a film): leave it alone.
 *   - TV in standby: switch it on and open Vinyl (if allowed in prefs, on by default).
 * Opens at most once per listening session, so pressing Back keeps it closed until the music
 * stops for a couple of minutes and starts again.
 *
 * Needs, granted once over adb (see README): "display over other apps" (to open from the
 * background) and "usage access" (to see what's on screen).
 */
public final class WatchService extends Service {
    private static final String TAG = "VinylWatch";
    private static final String CHANNEL = "watch";
    private static final long POLL_MS = 4000;
    /** Music stopped this long ⇒ the next play is a new session. */
    private static final long NEW_SESSION_MS = 2 * 60_000;
    private static final String[] HOME_PACKAGES = {"com.amazon.tv.launcher", "com.amazon.ftv.screensaver"};

    private final Renderers renderers = new Renderers();
    private HandlerThread thread;
    private Handler handler;
    private PowerManager.WakeLock cpuLock;

    private long lastPlayingAt;
    private boolean openedThisSession;

    static void start(Context c) {
        c.startForegroundService(new Intent(c, WatchService.class));
    }

    @Override
    public void onCreate() {
        super.onCreate();
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Vinyl", NotificationManager.IMPORTANCE_MIN));
        Notification n = new Notification.Builder(this, CHANNEL)
                .setContentTitle("Vinyl")
                .setContentText("Opens when music plays on the soundbar")
                .setSmallIcon(R.drawable.icon)
                .build();
        startForeground(1, n);

        // Keep polling while the TV is in standby, or the music would go unnoticed.
        PowerManager pm = getSystemService(PowerManager.class);
        cpuLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "vinyl:watch");
        cpuLock.acquire();

        thread = new HandlerThread("vinyl-watch");
        thread.start();
        handler = new Handler(thread.getLooper());
        handler.post(poll);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        thread.quitSafely();
        if (cpuLock.isHeld()) cpuLock.release();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    private final Runnable poll = new Runnable() {
        @Override public void run() {
            try {
                Spotify.NowPlaying np = renderers.poll();
                long now = System.currentTimeMillis();
                if (np != null && np.playing) {
                    if (now - lastPlayingAt > NEW_SESSION_MS) openedThisSession = false;
                    lastPlayingAt = now;
                    if (!openedThisSession) maybeOpen();
                }
            } catch (RuntimeException e) {
                Log.w(TAG, "poll", e);
            }
            handler.postDelayed(this, POLL_MS);
        }
    };

    private void maybeOpen() {
        if (MainActivity.visible) { openedThisSession = true; return; }
        PowerManager pm = getSystemService(PowerManager.class);
        boolean screenOn = pm.isInteractive();
        if (!screenOn) {
            if (!getSharedPreferences("vinyl", MODE_PRIVATE).getBoolean("wakeTv", true)) return;
            Log.i(TAG, "music started, TV in standby: waking it");
            @SuppressWarnings("deprecation")
            PowerManager.WakeLock wake = pm.newWakeLock(PowerManager.SCREEN_BRIGHT_WAKE_LOCK
                    | PowerManager.ACQUIRE_CAUSES_WAKEUP | PowerManager.ON_AFTER_RELEASE, "vinyl:wake");
            wake.acquire(10_000);
            open(true);
            return;
        }
        String front = foregroundPackage();
        boolean home = front == null;
        for (String p : HOME_PACKAGES) home |= p.equals(front);
        Log.i(TAG, "music started, on screen: " + front + (home ? " → opening" : " → leaving it"));
        if (home) open(false);
    }

    private void open(boolean wake) {
        openedThisSession = true;
        Intent i = new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                .putExtra(MainActivity.EXTRA_WAKE, wake);
        startActivity(i);
    }

    /** Package of the app last brought to the front (needs usage access), or null if unknown. */
    private String foregroundPackage() {
        UsageStatsManager usm = getSystemService(UsageStatsManager.class);
        long now = System.currentTimeMillis();
        UsageEvents events = usm.queryEvents(now - 6 * 60 * 60_000L, now);
        if (events == null) return null;
        UsageEvents.Event e = new UsageEvents.Event();
        String last = null;
        while (events.hasNextEvent()) {
            events.getNextEvent(e);
            if (e.getEventType() == UsageEvents.Event.ACTIVITY_RESUMED) last = e.getPackageName();
        }
        return last;
    }
}
