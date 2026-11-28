package app.vinyl.tv;

import android.util.Log;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Collections;

/**
 * A tiny web server on the home network, only while the QR code is on screen:
 *   GET /login     → redirects the phone to Spotify's consent page
 *   GET /callback  → the phone arrives here (via the https callback page) with the code
 */
final class LoginServer {
    static final int PORT = 8766;
    private static final String TAG = "VinylLogin";

    interface Listener {
        /** Called on a background thread. `error` is null on success. */
        void onLoginFinished(String error);
    }

    private final Spotify spotify;
    private final Listener listener;
    private ServerSocket server;
    private Thread thread;
    /** Random token in the QR code's URL; only someone who scanned the TV can start a sign-in. */
    private volatile String token;

    LoginServer(Spotify spotify, Listener listener) {
        this.spotify = spotify;
        this.listener = listener;
    }

    /** "192.168.1.35:8766", or null without a usable network. */
    static String address() {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (a instanceof Inet4Address && a.isSiteLocalAddress()) return a.getHostAddress() + ":" + PORT;
                }
            }
        } catch (IOException e) {
            Log.w(TAG, "no address", e);
        }
        return null;
    }

    /** Starts listening (if needed) and returns the URL for the QR code, with a fresh token. */
    synchronized String start(String address) {
        byte[] b = new byte[16];
        new java.security.SecureRandom().nextBytes(b);
        token = android.util.Base64.encodeToString(b, android.util.Base64.URL_SAFE | android.util.Base64.NO_PADDING | android.util.Base64.NO_WRAP);
        listen();
        return "http://" + address + "/login?t=" + token;
    }

    private void listen() {
        if (server != null) return;
        try {
            server = new ServerSocket(PORT);
        } catch (IOException e) {
            Log.w(TAG, "can't listen", e);
            return;
        }
        final ServerSocket s = server;
        thread = new Thread(() -> {
            while (!s.isClosed()) {
                try (Socket sock = s.accept()) {
                    sock.setSoTimeout(15000);
                    handle(sock);
                } catch (IOException e) {
                    if (!s.isClosed()) Log.w(TAG, "request failed", e);
                }
            }
        }, "vinyl-login");
        thread.start();
    }

    synchronized void stop() {
        token = null;
        if (server == null) return;
        try { server.close(); } catch (IOException ignored) { }
        server = null;
    }

    private void handle(Socket sock) throws IOException {
        BufferedReader in = new BufferedReader(new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
        String line = in.readLine();
        if (line == null) return;
        String[] parts = line.split(" ");
        String path = parts.length > 1 ? parts[1] : "/";
        while ((line = in.readLine()) != null && !line.isEmpty()) { /* skip headers */ }
        OutputStream out = sock.getOutputStream();

        if (path.equals("/login") || path.startsWith("/login?")) {
            String t = token;
            if (t == null || !t.equals(Spotify.query("http://tv" + path, "t"))) {
                page(out, 403, "Link expired", "Scan the QR code on the TV again.");
                return;
            }
            String addr = address();
            if (addr == null) { page(out, 500, "No network", "The TV isn't on Wi-Fi."); return; }
            String url = spotify.authorizeUrl(addr);
            out.write(("HTTP/1.1 302 Found\r\nLocation: " + url + "\r\nCache-Control: no-store\r\n"
                    + "Content-Length: 0\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.UTF_8));
            return;
        }
        if (path.startsWith("/callback")) {
            String full = "http://tv" + path;
            String error = Spotify.query(full, "error");
            String code = Spotify.query(full, "code");
            String state = Spotify.query(full, "state");
            if (error != null || code == null) {
                page(out, 200, "Not connected", error != null && error.equals("access_denied")
                        ? "You didn't allow access. Scan the QR code again whenever you like."
                        : "Something went wrong. Scan the QR code on the TV again.");
                return;
            }
            try {
                spotify.completeLogin(code, state);
                page(out, 200, "Connected", "Spotify is connected. You can close this page and look at the TV.");
                listener.onLoginFinished(null);
            } catch (IOException e) {
                Log.w(TAG, "login failed", e);
                String msg = e instanceof Spotify.AuthException ? e.getMessage()
                        : "Couldn't reach Spotify. Scan the QR code on the TV again.";
                page(out, 200, "Not connected", msg);
                listener.onLoginFinished(msg);
            }
            return;
        }
        page(out, 404, "Vinyl", "Scan the QR code on the TV to connect Spotify.");
    }

    private static void page(OutputStream out, int status, String title, String text) throws IOException {
        String html = "<!doctype html><html><head><meta charset=utf-8>"
                + "<meta name=viewport content='width=device-width,initial-scale=1'><title>Vinyl · " + esc(title) + "</title>"
                + "<style>body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px;box-sizing:border-box;"
                + "background:#0d1812;color:#e4f0e2;text-align:center;font:17px/1.5 -apple-system,system-ui,sans-serif}"
                + "h1{font-size:22px;font-weight:600;margin:0 0 8px}p{margin:0;color:#b4c8b2;max-width:32ch}</style></head>"
                + "<body><main><h1>" + esc(title) + "</h1><p>" + esc(text) + "</p></main></body></html>";
        byte[] body = html.getBytes(StandardCharsets.UTF_8);
        out.write(("HTTP/1.1 " + status + (status == 200 ? " OK" : status == 302 ? " Found" : " Error")
                + "\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: "
                + body.length + "\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.UTF_8));
        out.write(body);
        out.flush();
    }

    private static String esc(String s) {
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
    }
}
