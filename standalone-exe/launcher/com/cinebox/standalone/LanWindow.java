package com.cinebox.standalone;

import com.webvideoplayer.player.lan.DeviceAccess;
import com.webvideoplayer.player.lan.LanMode;
import java.awt.BasicStroke;
import java.awt.Color;
import java.awt.Dimension;
import java.awt.Font;
import java.awt.GradientPaint;
import java.awt.Graphics;
import java.awt.Graphics2D;
import java.awt.Image;
import java.awt.Point;
import java.awt.RenderingHints;
import java.awt.Toolkit;
import java.awt.datatransfer.StringSelection;
import java.awt.event.ComponentAdapter;
import java.awt.event.ComponentEvent;
import java.awt.event.KeyEvent;
import java.awt.event.MouseAdapter;
import java.awt.event.MouseEvent;
import java.awt.font.TextAttribute;
import java.awt.geom.RoundRectangle2D;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import javax.swing.BoxLayout;
import javax.swing.JButton;
import javax.swing.JComponent;
import javax.swing.JFrame;
import javax.swing.JPanel;
import javax.swing.JScrollPane;
import javax.swing.KeyStroke;
import javax.swing.SwingUtilities;
import javax.swing.Timer;

/**
 * Shows the address to open on another device and the code that device must
 * enter, and says so when Windows Firewall would keep the device out. A second
 * view lists the verified devices and disconnects them. The code changes by
 * itself, so the window refreshes while it is open.
 */
final class LanWindow {

    private static final int WINDOW_WIDTH = 460;
    private static final int PAD = 30;
    private static final int INNER = WINDOW_WIDTH - 2 * PAD;
    private static final int WINDOW_HEIGHT = 418;
    private static final int NOTICE_HEIGHT = 108;

    private static final Color SURFACE = new Color(0x1C, 0x1B, 0x19);
    private static final Color WELL = new Color(0x0B, 0x0B, 0x0B);
    private static final Color EDGE = new Color(0x35, 0x33, 0x2E);
    private static final Color GOLD_LIGHT = new Color(0xDE, 0xC5, 0x8E);
    private static final Color GOLD_BUTTON = new Color(0xD3, 0xB9, 0x8B);
    private static final Color ON_GOLD = new Color(0x17, 0x14, 0x0E);

    private final LanMode lan;
    private final JFrame frame = new JFrame("CineBox - LAN mode");
    private final Content content = new Content();
    private final PaintedButton close = new PaintedButton("", Style.CLOSE);
    private final PaintedButton copy = new PaintedButton("Copy", Style.OUTLINE);
    private final PaintedButton turnOff = new PaintedButton("Turn off LAN mode", Style.OUTLINE);
    private final PaintedButton allow = new PaintedButton("Allow", Style.GOLD);
    private final PaintedButton showDevices = new PaintedButton("", Style.LINK);
    private final PaintedButton back = new PaintedButton("Back", Style.OUTLINE);
    private final PaintedButton disconnectAll = new PaintedButton("Disconnect all", Style.OUTLINE);
    private final JPanel rows = new JPanel();
    private final JScrollPane list = new JScrollPane(rows,
            JScrollPane.VERTICAL_SCROLLBAR_AS_NEEDED, JScrollPane.HORIZONTAL_SCROLLBAR_NEVER);
    private final Timer refresh = new Timer(500, event -> refresh());

    private LanMode.Status status;
    private WindowsFirewall.State firewall = WindowsFirewall.State.ALLOWED;
    private boolean checkingFirewall;
    private long nextFirewallCheck;
    private boolean devicesView;
    private List<Long> listed = List.of();

    /** @param onTurnOff runs when the user turns LAN mode off here */
    LanWindow(LanMode lan, Runnable onTurnOff) {
        this.lan = lan;

        close.getAccessibleContext().setAccessibleName("Close");
        close.addActionListener(event -> hide());
        turnOff.addActionListener(event -> onTurnOff.run());
        copy.addActionListener(event -> copyAddress());
        allow.addActionListener(event -> allowInFirewall());
        showDevices.addActionListener(event -> switchView(true));
        back.addActionListener(event -> switchView(false));
        disconnectAll.addActionListener(event -> {
            lan.disconnectAll();
            refresh();
        });
        rows.setLayout(new BoxLayout(rows, BoxLayout.Y_AXIS));
        rows.setOpaque(false);
        list.setBorder(null);
        list.setOpaque(false);
        list.getViewport().setOpaque(false);
        list.getVerticalScrollBar().setUnitIncrement(16);
        list.getVerticalScrollBar().setOpaque(false);
        list.getVerticalScrollBar().setPreferredSize(new Dimension(8, 0));
        list.getVerticalScrollBar().setUI(new SlimScrollBar());

        content.setLayout(null);
        content.add(list);
        content.add(showDevices);
        content.add(back);
        content.add(disconnectAll);
        content.add(copy);
        content.add(allow);
        content.add(turnOff);
        content.add(close);
        content.getInputMap(JComponent.WHEN_IN_FOCUSED_WINDOW)
                .put(KeyStroke.getKeyStroke(KeyEvent.VK_ESCAPE, 0), "close");
        content.getActionMap().put("close", new javax.swing.AbstractAction() {
            @Override
            public void actionPerformed(java.awt.event.ActionEvent event) {
                if (devicesView) {
                    switchView(false);
                } else {
                    hide();
                }
            }
        });

        frame.setUndecorated(true);
        frame.setBackground(new Color(0, 0, 0, 0));   // lets the rounded corners be smooth
        frame.setIconImage(Brand.icon(64));
        frame.setContentPane(content);
        frame.setDefaultCloseOperation(JFrame.HIDE_ON_CLOSE);
        frame.addComponentListener(new ComponentAdapter() {
            @Override
            public void componentHidden(ComponentEvent event) {
                refresh.stop();
            }
        });
        place();
    }

    void show() {
        nextFirewallCheck = 0;
        if (devicesView && !frame.isVisible()) {
            switchView(false);
        }
        refresh();
        if (!status.on()) {
            return;
        }
        if (!frame.isVisible()) {
            frame.setLocationRelativeTo(null);
        }
        frame.setVisible(true);
        frame.setExtendedState(JFrame.NORMAL);
        frame.toFront();
        refresh.start();
    }

    void hide() {
        frame.setVisible(false);
    }

    private void refresh() {
        status = lan.status();
        if (!status.on()) {
            hide();
            return;
        }
        int count = status.devices().size();
        showDevices.setText(count == 0 ? "No devices yet"
                : count == 1 ? "1 device verified" : count + " devices verified");
        showDevices.setEnabled(count > 0);
        disconnectAll.setEnabled(count > 0);
        listDevices();
        copy.setEnabled(status.url() != null);
        content.getAccessibleContext().setAccessibleDescription(
                "Address " + status.url() + ", code " + status.code().digits());
        content.repaint();
        checkFirewall();
    }

    private void switchView(boolean toDevices) {
        devicesView = toDevices;
        place();
        (toDevices ? back : showDevices).requestFocusInWindow();
    }

    /** Rows are rebuilt only when a device comes or goes, so focus and scrolling survive a refresh. */
    private void listDevices() {
        List<Long> now = status.devices().stream().map(DeviceAccess.DeviceInfo::id).toList();
        if (!now.equals(listed)) {
            listed = now;
            rows.removeAll();
            status.devices().forEach(device -> rows.add(new DeviceRow(device.id())));
            rows.revalidate();
        }
    }

    private void checkFirewall() {
        if (checkingFirewall || System.currentTimeMillis() < nextFirewallCheck) {
            return;
        }
        inBackground(() -> { });
    }

    private void allowInFirewall() {
        allow.setEnabled(false);
        allow.setText("Waiting...");
        inBackground(WindowsFirewall::allow);
    }

    /** Does the work, then looks at the firewall again, without holding up the window. */
    private void inBackground(Runnable work) {
        checkingFirewall = true;
        Thread thread = new Thread(() -> {
            work.run();
            WindowsFirewall.State found = WindowsFirewall.check();
            SwingUtilities.invokeLater(() -> {
                checkingFirewall = false;
                nextFirewallCheck = System.currentTimeMillis() + 3000;
                allow.setEnabled(true);
                allow.setText("Allow");
                showFirewall(found);
            });
        }, "cinebox-firewall");
        thread.setDaemon(true);
        thread.start();
    }

    private void showFirewall(WindowsFirewall.State found) {
        if (firewall != found) {
            firewall = found;
            place();
        }
    }

    private void copyAddress() {
        Toolkit.getDefaultToolkit().getSystemClipboard()
                .setContents(new StringSelection(status.url()), null);
        copy.setText("Copied");
        Timer restore = new Timer(1500, event -> copy.setText("Copy"));
        restore.setRepeats(false);
        restore.start();
    }

    private boolean notice() {
        return firewall != WindowsFirewall.State.ALLOWED && !devicesView;
    }

    private void place() {
        int height = WINDOW_HEIGHT + (notice() ? NOTICE_HEIGHT : 0);
        content.setPreferredSize(new Dimension(WINDOW_WIDTH, height));
        close.setBounds(WINDOW_WIDTH - PAD - 24, 22, 32, 32);
        copy.setVisible(!devicesView);
        turnOff.setVisible(!devicesView);
        showDevices.setVisible(!devicesView);
        list.setVisible(devicesView);
        back.setVisible(devicesView);
        disconnectAll.setVisible(devicesView);
        showDevices.setBounds(PAD - 8, height - 60, 196, 38);
        list.setBounds(PAD, 108, INNER, height - 78 - 108 - 10);
        back.setBounds(PAD, height - 60, 84, 38);
        disconnectAll.setBounds(WINDOW_WIDTH - PAD - 134, height - 60, 134, 38);
        copy.setBounds(WINDOW_WIDTH - PAD - 84, 115, 74, 36);
        allow.setVisible(notice());
        allow.setBounds(WINDOW_WIDTH - PAD - 106, 368, 92, 36);
        turnOff.setBounds(WINDOW_WIDTH - PAD - 156, height - 60, 156, 38);
        frame.pack();
        content.repaint();
    }

    private static Font font(int style, float size) {
        return new Font("Segoe UI", style, 1).deriveFont(size);
    }

    private static Font spaced(Font font, double tracking) {
        return font.deriveFont(Map.of(TextAttribute.TRACKING, tracking));
    }

    private static Graphics2D smooth(Graphics graphics) {
        Graphics2D g = (Graphics2D) graphics.create();
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
        g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
        return g;
    }

    private static void box(Graphics2D g, double x, double y, double w, double h, double arc,
                            Color fill, Color edge) {
        var shape = new RoundRectangle2D.Double(x + 0.5, y + 0.5, w - 1, h - 1, arc, arc);
        if (fill != null) {
            g.setColor(fill);
            g.fill(shape);
        }
        if (edge != null) {
            g.setColor(edge);
            g.draw(shape);
        }
    }

    /** Everything except the buttons. Dragging it moves the window, which has no title bar. */
    private final class Content extends JPanel {
        private final Image mark = Brand.icon(96);
        private Point grabbed;

        Content() {
            setOpaque(false);
            MouseAdapter drag = new MouseAdapter() {
                @Override
                public void mousePressed(MouseEvent event) {
                    grabbed = event.getPoint();
                }

                @Override
                public void mouseDragged(MouseEvent event) {
                    frame.setLocation(event.getXOnScreen() - grabbed.x, event.getYOnScreen() - grabbed.y);
                }
            };
            addMouseListener(drag);
            addMouseMotionListener(drag);
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = smooth(graphics);
            int h = getHeight();
            var body = new RoundRectangle2D.Double(0.5, 0.5, WINDOW_WIDTH - 1, h - 1, 24, 24);
            g.setPaint(new GradientPaint(0, 0, SURFACE, 0, h, TrayMenu.BACKGROUND));
            g.fill(body);
            g.setPaint(new GradientPaint(0, 0, new Color(0xC4, 0xA6, 0x6A, 150), 0, h, EDGE));
            g.draw(body);

            g.drawImage(mark, PAD, 22, 32, 32, null);
            g.setColor(TrayMenu.TEXT);
            g.setFont(font(Font.BOLD, 17));
            g.drawString("LAN mode", PAD + 44, 44);

            if (status != null && status.on()) {
                if (devicesView) {
                    paintDevices(g);
                } else {
                    paintStatus(g);
                }
                g.setColor(new Color(0x30, 0x2E, 0x29));
                g.setStroke(new BasicStroke(1));
                g.drawLine(PAD, h - 78, PAD + INNER, h - 78);
            }
            g.dispose();
        }

        private void paintDevices(Graphics2D g) {
            heading(g, "VERIFIED DEVICES", 96);
            if (status.devices().isEmpty()) {
                g.setFont(font(Font.PLAIN, 14));
                g.setColor(TrayMenu.MUTED);
                String none = "No devices are connected";
                g.drawString(none, PAD + (INNER - g.getFontMetrics().stringWidth(none)) / 2, 222);
            }
        }

        private void paintStatus(Graphics2D g) {
            heading(g, "OPEN ON YOUR PHONE, TV OR OTHER PC", 96);
            box(g, PAD, 106, INNER, 54, 16, WELL, EDGE);
            g.setFont(font(Font.BOLD, status.url() == null ? 15 : 19));
            g.setColor(status.url() == null ? TrayMenu.MUTED : GOLD_LIGHT);
            g.drawString(status.url() == null ? "Waiting for the network..." : status.url(), PAD + 18, 140);

            heading(g, "THEN ENTER THIS CODE", 196);
            DeviceAccess.Code code = status.code();
            double tile = (INNER - 4 * 8 - 22) / 6.0;
            double x = PAD;
            g.setFont(font(Font.BOLD, 34));
            for (int i = 0; i < 6; i++) {
                box(g, x, 206, tile, 70, 16, WELL, EDGE);
                String digit = code.digits().substring(i, i + 1);
                double width = g.getFontMetrics().getStringBounds(digit, g).getWidth();
                g.setColor(TrayMenu.TEXT);
                g.drawString(digit, (float) (x + (tile - width) / 2), 253);
                x += tile + (i == 2 ? 22 : 8);
            }

            double left = Math.max(0, Duration.between(Instant.now(), code.expiresAt()).toMillis() / 1000.0);
            double share = Math.min(1, left / DeviceAccess.CODE_LIFETIME.toSeconds());
            g.setColor(EDGE);
            g.fill(new RoundRectangle2D.Double(PAD, 292, INNER, 3, 3, 3));
            g.setColor(TrayMenu.GOLD);
            g.fill(new RoundRectangle2D.Double(PAD, 292, INNER * share, 3, 3, 3));
            g.setFont(font(Font.PLAIN, 12.5f));
            g.setColor(TrayMenu.MUTED);
            g.drawString("Each code works for one device", PAD, 319);
            String timer = String.format("New code in %d:%02d", (int) left / 60, (int) left % 60);
            g.drawString(timer, PAD + INNER - g.getFontMetrics().stringWidth(timer), 319);

            if (notice()) {
                boolean blocked = firewall == WindowsFirewall.State.BLOCKED;
                box(g, PAD, 344, INNER, 84, 16, TrayMenu.HOVER, new Color(0xC4, 0xA6, 0x6A, 120));
                g.setFont(font(Font.BOLD, 13.5f));
                g.setColor(GOLD_LIGHT);
                g.drawString(blocked ? "Windows Firewall is blocking CineBox"
                        : "Windows Firewall may block CineBox", PAD + 16, 370);
                g.setFont(font(Font.PLAIN, 12.5f));
                g.setColor(TrayMenu.MUTED);
                g.drawString("Other devices cannot open the address", PAD + 16, 391);
                g.drawString("until you allow it. Windows will ask you.", PAD + 16, 409);
            }
        }

        private void heading(Graphics2D g, String text, int y) {
            g.setFont(spaced(font(Font.BOLD, 11), 0.08));
            g.setColor(TrayMenu.MUTED);
            g.drawString(text, PAD, y);
        }
    }

    /** One device: what it is, where it is, when it last did something, and a way to remove it. */
    private final class DeviceRow extends JPanel {
        private static final int ROW = 56;
        private final long id;

        DeviceRow(long id) {
            this.id = id;
            PaintedButton disconnect = new PaintedButton("Disconnect", Style.OUTLINE);
            device().ifPresent(device -> disconnect.getAccessibleContext()
                    .setAccessibleName("Disconnect " + device.name() + ", " + device.address()));
            disconnect.addActionListener(event -> {
                lan.disconnect(id);
                refresh();
            });
            setLayout(null);
            setOpaque(false);
            setPreferredSize(new Dimension(INNER, ROW));
            setMinimumSize(new Dimension(INNER, ROW));
            setMaximumSize(new Dimension(INNER, ROW));
            setAlignmentX(LEFT_ALIGNMENT);
            disconnect.setBounds(INNER - 12 - 104, 10, 104, 34);
            add(disconnect);
        }

        private Optional<DeviceAccess.DeviceInfo> device() {
            return status.devices().stream().filter(device -> device.id() == id).findFirst();
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = smooth(graphics);
            device().ifPresent(device -> {
                long idle = Math.max(0, Duration.between(device.lastActive(), Instant.now()).toSeconds());
                g.setColor(idle < 60 ? TrayMenu.GOLD : EDGE.brighter());
                g.fillOval(2, 16, 8, 8);
                g.setFont(font(Font.BOLD, 14));
                g.setColor(TrayMenu.TEXT);
                g.drawString(device.name(), 22, 25);
                g.setFont(font(Font.PLAIN, 12.5f));
                g.setColor(TrayMenu.MUTED);
                g.drawString(device.address() + "  \u00B7  " + ago(idle), 22, 44);
            });
            g.dispose();
        }

        private static String ago(long seconds) {
            return seconds < 60 ? "active now"
                    : seconds < 3600 ? "active " + seconds / 60 + " min ago"
                    : seconds < 86400 ? "active " + seconds / 3600 + " h ago"
                    : "active " + seconds / 86400 + " d ago";
        }
    }

    private static final class SlimScrollBar extends javax.swing.plaf.basic.BasicScrollBarUI {
        @Override
        protected void paintTrack(Graphics graphics, JComponent bar, java.awt.Rectangle area) {
            // only the thumb is drawn
        }

        @Override
        protected void paintThumb(Graphics graphics, JComponent bar, java.awt.Rectangle area) {
            Graphics2D g = smooth(graphics);
            box(g, area.x + 2, area.y, 5, area.height, 5, EDGE.brighter(), null);
            g.dispose();
        }

        @Override
        protected JButton createDecreaseButton(int orientation) {
            return noButton();
        }

        @Override
        protected JButton createIncreaseButton(int orientation) {
            return noButton();
        }

        private static JButton noButton() {
            JButton none = new JButton();
            none.setPreferredSize(new Dimension(0, 0));
            return none;
        }
    }

    private enum Style { GOLD, OUTLINE, CLOSE, LINK }

    private static final class PaintedButton extends JButton {
        private final Style style;

        /** A status dot, the text, and an arrow when there is something to open. */
        private void paintLink(Graphics2D g, boolean lit, int h) {
            g.setColor(isEnabled() ? TrayMenu.GOLD : EDGE.brighter());
            g.fillOval(9, h / 2 - 4, 8, 8);
            g.setFont(font(Font.PLAIN, 13.5f));
            g.setColor(!isEnabled() ? TrayMenu.MUTED : lit ? GOLD_LIGHT : TrayMenu.TEXT);
            g.drawString(getText(), 26, h / 2 + 5);
            if (isEnabled()) {
                int x = 26 + g.getFontMetrics().stringWidth(getText()) + 10;
                g.setStroke(new BasicStroke(1.6f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
                g.drawPolyline(new int[] {x, x + 4, x}, new int[] {h / 2 - 4, h / 2, h / 2 + 4}, 3);
            }
        }

        PaintedButton(String text, Style style) {
            super(text);
            this.style = style;
            setFont(font(Font.BOLD, 13));
            setOpaque(false);
            setContentAreaFilled(false);
            setBorderPainted(false);
            setFocusPainted(false);
            setCursor(java.awt.Cursor.getPredefinedCursor(java.awt.Cursor.HAND_CURSOR));
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = smooth(graphics);
            boolean lit = isEnabled() && getModel().isRollover();
            double w = getWidth();
            double h = getHeight();
            if (style == Style.GOLD) {
                box(g, 0, 0, w, h, 14, !isEnabled() ? EDGE : lit ? new Color(0xE2, 0xCC, 0xA4) : GOLD_BUTTON, null);
            } else if (style == Style.OUTLINE) {
                box(g, 0, 0, w, h, 14, lit ? TrayMenu.HOVER : SURFACE, lit ? TrayMenu.GOLD : EDGE);
            } else if (lit) {
                box(g, 0, 0, w, h, 14, TrayMenu.HOVER, null);
            }
            if (isFocusOwner()) {
                box(g, 2, 2, w - 4, h - 4, 11, null, style == Style.GOLD ? ON_GOLD : TrayMenu.GOLD);
            }
            if (style == Style.LINK) {
                paintLink(g, lit, (int) h);
                g.dispose();
                return;
            }
            g.setColor(!isEnabled() ? TrayMenu.MUTED : style == Style.GOLD ? ON_GOLD
                    : lit ? GOLD_LIGHT : style == Style.CLOSE ? TrayMenu.MUTED : TrayMenu.TEXT);
            if (style == Style.CLOSE) {
                g.setStroke(new BasicStroke(1.6f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
                g.draw(new java.awt.geom.Line2D.Double(w / 2 - 5, h / 2 - 5, w / 2 + 5, h / 2 + 5));
                g.draw(new java.awt.geom.Line2D.Double(w / 2 + 5, h / 2 - 5, w / 2 - 5, h / 2 + 5));
            } else {
                g.setFont(getFont());
                var metrics = g.getFontMetrics();
                g.drawString(getText(), (float) ((w - metrics.stringWidth(getText())) / 2),
                        (float) ((h + metrics.getAscent() - metrics.getDescent()) / 2));
            }
            g.dispose();
        }
    }
}
