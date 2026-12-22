package com.cinebox.standalone;

import com.webvideoplayer.player.auth.PasswordReset;
import com.webvideoplayer.player.lan.LanMode;
import com.webvideoplayer.player.standalone.StandaloneAccounts;
import com.webvideoplayer.player.standalone.StandaloneLan;
import java.awt.AWTException;
import java.awt.Color;
import java.awt.Desktop;
import java.awt.Dimension;
import java.awt.Font;
import java.awt.GradientPaint;
import java.awt.Graphics;
import java.awt.Graphics2D;
import java.awt.Image;
import java.awt.Point;
import java.awt.RenderingHints;
import java.awt.SystemTray;
import java.awt.TrayIcon;
import java.io.IOException;
import java.io.PrintWriter;
import java.lang.reflect.InvocationTargetException;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.time.Instant;
import javax.swing.BorderFactory;
import javax.swing.JLabel;
import javax.swing.JOptionPane;
import javax.swing.JPanel;
import javax.swing.JWindow;
import javax.swing.SwingConstants;
import javax.swing.SwingUtilities;
import javax.swing.BoxLayout;

/**
 * Entry point of the standalone CineBox exe.
 *
 * <p>Starts the Spring Boot backend (which also serves the built UI),
 * keeps all user data in a per-user folder outside the install folder,
 * opens the browser and offers a tray icon to reopen, share on the local
 * network (LAN mode, always off at start-up) or quit.
 *
 * <p>Data location: {@code %LOCALAPPDATA%\CineBox}, or the folder named by
 * the {@code CINEBOX_DATA_DIR} environment variable. The database and the
 * profile-image folder are always placed there. An inherited
 * {@code CINEBOX_DB_PATH} or {@code CINEBOX_PROFILE_STORAGE_PATH} is
 * deliberately overridden, so this exe can never be pointed at another
 * installation's database by accident.
 */
public final class Launcher {

    private static final int FIRST_PORT = 8765;
    private static final int LAST_PORT = 8785;
    private static final String PROFILE_MARKER = ".cinebox-profile-storage";
    private static final String MAIN_CLASS =
            "com.webvideoplayer.player.CineBoxApplication";

    private Launcher() {
    }

    public static void main(String[] args) {
        System.setProperty("java.awt.headless", "false");

        Path dataDir = null;
        JWindow splash = null;

        try {
            dataDir = resolveDataDir();

            Path dbDir = dataDir.resolve("data");
            Path logsDir = dataDir.resolve("logs");
            Files.createDirectories(dbDir);
            Files.createDirectories(logsDir);

            Path portFile = dataDir.resolve("instance.port");
            Integer running = runningInstancePort(portFile);

            if (running != null) {
                // Same data folder already has a running instance.
                openOnStart(running);
                return;
            }

            Path appDir = appDir();
            Path uiDir = appDir.resolve("ui");

            if (!Files.isRegularFile(uiDir.resolve("index.html"))) {
                throw new IllegalStateException(
                        "The bundled web UI is missing (" + uiDir + ").");
            }

            splash = showSplash();

            int port = pickPort();

            prepareProfileStorage(dbDir.resolve("person-profiles"));

            System.setProperty("CINEBOX_DB_PATH",
                    slash(dbDir.resolve("cinebox.db")));
            System.setProperty("CINEBOX_PROFILE_STORAGE_PATH",
                    slash(dbDir.resolve("person-profiles")));
            System.setProperty("server.port", String.valueOf(port));
            // Always this computer only; LAN mode is turned on from the tray menu.
            System.setProperty("server.address", "127.0.0.1");
            System.setProperty("cinebox.standalone.ui-dir", slash(uiDir));

            // Use the FFmpeg tools shipped inside the app folder, when present.
            Path ffmpegDir = appDir.resolve("ffmpeg");
            if (Files.isRegularFile(ffmpegDir.resolve("ffmpeg.exe"))
                    && Files.isRegularFile(ffmpegDir.resolve("ffprobe.exe"))) {
                System.setProperty("CINEBOX_FFMPEG_DIR", slash(ffmpegDir));
            }
            System.setProperty("logging.file.name",
                    slash(logsDir.resolve("cinebox.log")));
            System.setProperty("spring.main.banner-mode", "off");

            startBackend(args);

            Files.writeString(portFile, String.valueOf(port),
                    StandardCharsets.UTF_8);
            final Path portFileToDelete = portFile;
            Runtime.getRuntime().addShutdownHook(new Thread(() -> {
                try {
                    Files.deleteIfExists(portFileToDelete);
                } catch (IOException ignored) {
                    // Nothing useful to do while shutting down.
                }
            }));

            closeSplash(splash);
            splash = null;

            addTrayIcon(port, dataDir, logsDir.resolve("cinebox.log"));

            openOnStart(port);
        } catch (Throwable error) {
            closeSplash(splash);
            fatal(error, dataDir);
        }
    }

    // ---------------------------------------------------------------
    // Folders and ports
    // ---------------------------------------------------------------

    private static Path resolveDataDir() {
        String override = System.getenv("CINEBOX_DATA_DIR");

        if (override != null && !override.isBlank()) {
            return Paths.get(override.trim()).toAbsolutePath();
        }

        String localAppData = System.getenv("LOCALAPPDATA");

        if (localAppData != null && !localAppData.isBlank()) {
            return Paths.get(localAppData, "CineBox");
        }

        return Paths.get(System.getProperty("user.home"), ".cinebox");
    }

    /** The folder that holds the jars (the exe's "app" folder). */
    private static Path appDir() throws Exception {
        URI location = Launcher.class.getProtectionDomain()
                .getCodeSource().getLocation().toURI();

        return Paths.get(location).toAbsolutePath().getParent();
    }

    /**
     * On a fresh install the profile-image folder and its marker file are
     * created. The backend refuses to use storage without the marker, so a
     * folder that already exists but has lost its marker is left alone.
     */
    private static void prepareProfileStorage(Path root) throws IOException {
        if (Files.exists(root)) {
            return;
        }

        Files.createDirectories(root);
        Files.writeString(root.resolve(PROFILE_MARKER),
                "CineBox person profile storage\n", StandardCharsets.UTF_8);
    }

    private static int pickPort() throws IOException {
        for (int port = FIRST_PORT; port <= LAST_PORT; port++) {
            try (ServerSocket socket = new ServerSocket(
                    port, 0, InetAddress.getByName("127.0.0.1"))) {
                return port;
            } catch (IOException busy) {
                // Try the next one.
            }
        }

        throw new IOException("No free port between " + FIRST_PORT
                + " and " + LAST_PORT + ".");
    }

    /** Port of a live instance using this data folder, or null. */
    private static Integer runningInstancePort(Path portFile) {
        try {
            if (!Files.isRegularFile(portFile)) {
                return null;
            }

            int port = Integer.parseInt(
                    Files.readString(portFile, StandardCharsets.UTF_8).trim());

            HttpURLConnection connection = (HttpURLConnection) new URL(
                    "http://127.0.0.1:" + port + "/api/v1/auth/status")
                    .openConnection();
            connection.setConnectTimeout(1500);
            connection.setReadTimeout(2500);

            return connection.getResponseCode() == 200 ? port : null;
        } catch (Exception stale) {
            return null;
        }
    }

    private static String slash(Path path) {
        return path.toAbsolutePath().toString().replace('\\', '/');
    }

    // ---------------------------------------------------------------
    // Backend
    // ---------------------------------------------------------------

    private static void startBackend(String[] args) throws Throwable {
        try {
            Class.forName(MAIN_CLASS)
                    .getMethod("main", String[].class)
                    .invoke(null, (Object) args);
        } catch (InvocationTargetException wrapped) {
            throw wrapped.getCause() != null ? wrapped.getCause() : wrapped;
        }
    }

    // ---------------------------------------------------------------
    // Desktop integration
    // ---------------------------------------------------------------

    /** Opens the browser at start-up unless CINEBOX_NO_BROWSER=1 (tests). */
    private static void openOnStart(int port) {
        if (!"1".equals(System.getenv("CINEBOX_NO_BROWSER"))) {
            openBrowser(port);
        }
    }

    private static void openBrowser(int port) {
        String url = "http://localhost:" + port + "/";

        try {
            if (Desktop.isDesktopSupported()
                    && Desktop.getDesktop().isSupported(Desktop.Action.BROWSE)) {
                Desktop.getDesktop().browse(URI.create(url));
                return;
            }

            new ProcessBuilder("rundll32", "url.dll,FileProtocolHandler", url)
                    .start();
        } catch (Exception ignored) {
            // The tray menu offers "Open CineBox" as a second chance.
        }
    }

    private static void addTrayIcon(int port, Path dataDir, Path logFile) {
        if (!SystemTray.isSupported()) {
            return;
        }

        LanMode lan = StandaloneLan.lanMode();
        LanWindow[] window = new LanWindow[1];
        Runnable turnOff = () -> {
            window[0].hide();
            inBackground(lan::turnOff);
        };

        TrayIcon tray = new TrayIcon(Brand.icon(64),
                "CineBox - running on port " + port);
        tray.addMouseListener(new java.awt.event.MouseAdapter() {
            @Override
            public void mouseReleased(java.awt.event.MouseEvent event) {
                if (event.isPopupTrigger()
                        || javax.swing.SwingUtilities.isRightMouseButton(event)) {
                    Point at = new Point(event.getXOnScreen(), event.getYOnScreen());
                    SwingUtilities.invokeLater(() -> {
                        if (window[0] == null) {
                            window[0] = new LanWindow(lan, turnOff);
                        }
                        // Built on every click, so it always shows the current LAN state.
                        TrayMenu.show(TrayMenu.build(port,
                                () -> openBrowser(port),
                                () -> openPath(dataDir),
                                () -> openPath(logFile),
                                () -> System.exit(0),
                                lan.status(),
                                () -> inBackground(() -> turnOnLan(lan, window[0])),
                                turnOff,
                                window[0]::show,
                                Launcher::resetAdminPassword), at);
                    });
                }
            }
        });
        tray.setImageAutoSize(true);
        tray.addActionListener(event -> openBrowser(port));

        try {
            SystemTray.getSystemTray().add(tray);
        } catch (AWTException ignored) {
            // Without a tray icon the app still runs; quit from Task Manager.
        }
    }

    private static void turnOnLan(LanMode lan, LanWindow window) {
        try {
            lan.turnOn();
            SwingUtilities.invokeLater(window::show);
        } catch (IllegalStateException problem) {
            SwingUtilities.invokeLater(() -> JOptionPane.showMessageDialog(null,
                    "LAN mode could not be turned on.\n\n" + problem.getMessage(),
                    "CineBox", JOptionPane.WARNING_MESSAGE));
        }
    }

    /**
     * The way back in when the administrator's password is forgotten. Only the person at this
     * computer can reach the tray menu.
     */
    private static void resetAdminPassword() {
        int answer = JOptionPane.showConfirmDialog(null,
                "Give the administrator a temporary password?\n\n"
                        + "The current password stops working and the administrator is signed out.",
                "CineBox", JOptionPane.OK_CANCEL_OPTION, JOptionPane.WARNING_MESSAGE);
        if (answer != JOptionPane.OK_OPTION) {
            return;
        }
        inBackground(() -> {
            PasswordReset.Temporary temporary;
            try {
                temporary = StandaloneAccounts.passwordReset().resetAdmin().orElse(null);
            } catch (RuntimeException problem) {
                showLater("The password could not be reset. See the log file.");
                return;
            }
            if (temporary == null) {
                showLater("CineBox is not set up yet. Open it and create the admin account.");
                return;
            }
            SwingUtilities.invokeLater(() -> {
                // A field, not a label, so the password can be selected and copied.
                javax.swing.JTextField password = new javax.swing.JTextField(temporary.password());
                password.setEditable(false);
                JOptionPane.showMessageDialog(null, new Object[]{
                        "Sign in as \"" + temporary.username() + "\" with this temporary password.",
                        password,
                        "You will be asked to choose your own."
                }, "CineBox", JOptionPane.INFORMATION_MESSAGE);
            });
        });
    }

    private static void showLater(String message) {
        SwingUtilities.invokeLater(() -> JOptionPane.showMessageDialog(null, message,
                "CineBox", JOptionPane.WARNING_MESSAGE));
    }

    /** Opening and closing the network listener can take a moment; keep the menu responsive. */
    private static void inBackground(Runnable work) {
        Thread thread = new Thread(work, "cinebox-lan");
        thread.setDaemon(true);
        thread.start();
    }

    private static void openPath(Path path) {
        try {
            if (Desktop.isDesktopSupported()) {
                Desktop.getDesktop().open(path.toFile());
            }
        } catch (Exception ignored) {
            // Nothing else to try.
        }
    }

    // ---------------------------------------------------------------
    // Splash and errors
    // ---------------------------------------------------------------

    /**
     * The start-up window: the real CineBox artwork (splash.png, built by
     * prepare-brand.ps1 from the logo, wordmark and hero photo) at 640x400,
     * with a status line and a slim animated gold bar painted on top.
     */
    private static JWindow showSplash() {
        JWindow[] holder = new JWindow[1];

        try {
            SwingUtilities.invokeAndWait(() -> {
                Color gold = new Color(0xC4, 0xA6, 0x6A);
                Image art = Brand.splash();
                long started = System.nanoTime();

                final int barW = 240;
                final int barH = 4;
                final int barBottom = 36;            // distance from the window bottom

                JPanel panel = new JPanel() {
                    // The 1280x800 art is scaled once per display scale, not on every frame.
                    private java.awt.image.BufferedImage cache;
                    private int cacheW;
                    private int cacheH;

                    private java.awt.image.BufferedImage scaled(int pw, int ph) {
                        if (art == null) {
                            return null;
                        }
                        if (cache == null || cacheW != pw || cacheH != ph) {
                            java.awt.image.BufferedImage step = new java.awt.image.BufferedImage(
                                    pw, ph, java.awt.image.BufferedImage.TYPE_INT_RGB);
                            Graphics2D sg = step.createGraphics();
                            sg.setRenderingHint(RenderingHints.KEY_INTERPOLATION,
                                    RenderingHints.VALUE_INTERPOLATION_BICUBIC);
                            sg.setRenderingHint(RenderingHints.KEY_RENDERING,
                                    RenderingHints.VALUE_RENDER_QUALITY);
                            sg.drawImage(art, 0, 0, pw, ph, null);
                            sg.dispose();
                            cache = step;
                            cacheW = pw;
                            cacheH = ph;
                        }
                        return cache;
                    }

                    @Override
                    protected void paintComponent(Graphics graphics) {
                        Graphics2D g = (Graphics2D) graphics.create();
                        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING,
                                RenderingHints.VALUE_ANTIALIAS_ON);
                        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING,
                                RenderingHints.VALUE_TEXT_ANTIALIAS_LCD_HRGB);
                        g.setRenderingHint(RenderingHints.KEY_RENDERING,
                                RenderingHints.VALUE_RENDER_QUALITY);
                        int w = getWidth();
                        int h = getHeight();
                        double scale = g.getTransform().getScaleX();

                        g.setColor(new Color(0x0E, 0x0E, 0x0D));
                        g.fillRect(0, 0, w, h);
                        java.awt.image.BufferedImage image = scaled(
                                (int) Math.round(w * scale), (int) Math.round(h * scale));
                        if (image != null) {
                            // drawn 1:1 in device pixels, so no per-frame resampling
                            java.awt.geom.AffineTransform saved = g.getTransform();
                            g.scale(1 / scale, 1 / scale);
                            g.drawImage(image, 0, 0, null);
                            g.setTransform(saved);
                        }

                        g.setFont(new Font("Segoe UI", Font.PLAIN, 14));
                        g.setColor(new Color(0xD8, 0xD3, 0xC6));
                        String text = "Starting your server...";
                        int tw = g.getFontMetrics().stringWidth(text);
                        g.drawString(text, (w - tw) / 2, h - 62);

                        // The installed version; jpackage sets this from --app-version.
                        String version = System.getProperty("jpackage.app-version");
                        if (version != null && !version.isBlank()) {
                            String label = "Version " + version;
                            g.setFont(new Font("Segoe UI", Font.PLAIN, 11));
                            g.setColor(new Color(0xC4, 0xA6, 0x6A, 190));
                            int vw = g.getFontMetrics().stringWidth(label);
                            g.drawString(label, w - vw - 16, h - 14);
                        }

                        // Indeterminate bar: a soft gold glint easing along a hairline track.
                        float barX = (w - barW) / 2f;
                        float barY = h - barBottom - barH;
                        g.setColor(new Color(0xC4, 0xA6, 0x6A, 55));
                        g.fill(new java.awt.geom.RoundRectangle2D.Float(
                                barX, barY, barW, barH, barH, barH));

                        double seconds = (System.nanoTime() - started) / 1_000_000_000.0;
                        double phase = (seconds / 1.8) % 1.0;
                        double eased = 0.5 - 0.5 * Math.cos(phase * Math.PI);   // ease in and out
                        float glint = 110f;
                        float centre = barX - glint / 2f + (barW + glint) * (float) eased;
                        java.awt.Shape track = new java.awt.geom.RoundRectangle2D.Float(
                                barX, barY, barW, barH, barH, barH);
                        g.setClip(track);
                        g.setPaint(new java.awt.LinearGradientPaint(
                                centre - glint / 2f, 0, centre + glint / 2f, 0,
                                new float[] {0f, 0.5f, 1f},
                                new Color[] {new Color(0xC4, 0xA6, 0x6A, 0),
                                             new Color(0xEB, 0xD2, 0x95),
                                             new Color(0xC4, 0xA6, 0x6A, 0)}));
                        g.fillRect((int) Math.floor(barX), (int) Math.floor(barY), barW + 1, barH + 1);
                        g.setClip(null);

                        g.setColor(gold);
                        g.drawRect(0, 0, w - 1, h - 1);
                        g.dispose();
                    }
                };
                panel.setPreferredSize(new Dimension(640, 400));

                JWindow window = new JWindow();
                window.setContentPane(panel);
                window.pack();
                window.setLocationRelativeTo(null);
                window.setAlwaysOnTop(true);
                window.setVisible(true);

                // Repaint only the strip holding the bar, on a steady ~60 fps clock.
                java.awt.Rectangle strip = new java.awt.Rectangle(
                        (640 - barW) / 2 - 2, 400 - barBottom - barH - 4, barW + 4, barH + 8);
                javax.swing.Timer animation = new javax.swing.Timer(15, event -> {
                    panel.repaint(strip);
                    java.awt.Toolkit.getDefaultToolkit().sync();
                });
                animation.setCoalesce(false);
                animation.start();
                window.getRootPane().putClientProperty("cinebox.animation", animation);
                holder[0] = window;
            });
        } catch (Exception ignored) {
            return null;
        }

        return holder[0];
    }

    private static void closeSplash(JWindow splash) {
        if (splash == null) {
            return;
        }

        SwingUtilities.invokeLater(() -> {
            Object animation = splash.getRootPane().getClientProperty("cinebox.animation");
            if (animation instanceof javax.swing.Timer timer) {
                timer.stop();
            }
            splash.setVisible(false);
            splash.dispose();
        });
    }

    private static void fatal(Throwable error, Path dataDir) {
        Throwable root = error;
        while (root.getCause() != null && root.getCause() != root) {
            root = root.getCause();
        }

        String where = dataDir == null ? "" : "\n\nDetails: "
                + dataDir.resolve("logs");

        if (dataDir != null) {
            try {
                Files.createDirectories(dataDir.resolve("logs"));
                try (PrintWriter writer = new PrintWriter(
                        Files.newBufferedWriter(
                                dataDir.resolve("logs")
                                        .resolve("launcher-error.log"),
                                StandardCharsets.UTF_8))) {
                    writer.println(Instant.now());
                    error.printStackTrace(writer);
                }
            } catch (IOException ignored) {
                // The dialog below still tells the user what happened.
            }
        }

        error.printStackTrace();

        if (!"1".equals(System.getenv("CINEBOX_NO_BROWSER"))) {
            JOptionPane.showMessageDialog(null,
                    "CineBox could not start.\n\n" + root.getClass().getSimpleName()
                            + ": " + root.getMessage() + where,
                    "CineBox", JOptionPane.ERROR_MESSAGE);
        }

        System.exit(1);
    }
}
