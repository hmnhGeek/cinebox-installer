package com.cinebox.standalone;

import com.webvideoplayer.player.lan.LanMode;
import java.awt.AlphaComposite;
import java.awt.Color;
import java.awt.Dimension;
import java.awt.Font;
import java.awt.Graphics;
import java.awt.Graphics2D;
import java.awt.GraphicsConfiguration;
import java.awt.GraphicsEnvironment;
import java.awt.Insets;
import java.awt.Point;
import java.awt.Rectangle;
import java.awt.RenderingHints;
import java.awt.Toolkit;
import java.awt.event.WindowAdapter;
import java.awt.event.WindowEvent;
import javax.swing.BorderFactory;
import javax.swing.JComponent;
import javax.swing.JDialog;
import javax.swing.JMenuItem;
import javax.swing.JPopupMenu;
import javax.swing.event.PopupMenuEvent;
import javax.swing.event.PopupMenuListener;

/**
 * The tray icon's right-click menu, in CineBox's black and gold style
 * (the plain AWT popup menu is the grey Windows 95 look).
 */
final class TrayMenu {

    static final Color BACKGROUND = new Color(0x14, 0x14, 0x13);
    static final Color HOVER = new Color(0x2A, 0x25, 0x1A);
    static final Color GOLD = new Color(0xC4, 0xA6, 0x6A);
    static final Color TEXT = new Color(0xF0, 0xEE, 0xE8);
    static final Color MUTED = new Color(0xA5, 0xA1, 0x97);
    static final Color DANGER = new Color(0xD9, 0x84, 0x7C);

    private TrayMenu() {
    }

    static JPopupMenu build(int port, Runnable open, Runnable data,
                            Runnable log, Runnable quit, LanMode.Status lan,
                            Runnable turnOnLan, Runnable turnOffLan, Runnable showLan,
                            Runnable resetPassword) {
        JPopupMenu menu = new JPopupMenu();
        menu.setBackground(BACKGROUND);
        menu.setBorder(BorderFactory.createCompoundBorder(
                BorderFactory.createLineBorder(GOLD, 1),
                BorderFactory.createEmptyBorder(6, 6, 6, 6)));

        menu.add(new Header(port, lan));
        menu.add(new Rule());
        menu.add(new Item("Open CineBox", false, open));
        menu.add(new Item("Open data folder", false, data));
        menu.add(new Item("Open log file", false, log));
        menu.add(new Rule());
        if (lan.on()) {
            int devices = lan.devices().size();
            menu.add(new Item("Show address and code" + (devices == 0 ? ""
                    : devices == 1 ? " (1 device)" : " (" + devices + " devices)"), false, showLan));
            menu.add(new Item("Turn off LAN mode", false, turnOffLan));
        } else {
            menu.add(new Item("Turn on LAN mode", false, turnOnLan));
        }
        menu.add(new Item("Reset admin password", false, resetPassword));
        menu.add(new Rule());
        menu.add(new Item("Quit CineBox", true, quit));
        return menu;
    }

    /** Shows the menu next to the tray click, kept fully on screen. */
    static void show(JPopupMenu menu, Point click) {
        JDialog owner = new JDialog();
        owner.setUndecorated(true);
        owner.setType(java.awt.Window.Type.UTILITY);
        owner.setAlwaysOnTop(true);
        owner.setFocusableWindowState(true);
        owner.setSize(1, 1);
        owner.setLocation(click);
        owner.setVisible(true);
        owner.toFront();
        owner.requestFocus();

        // Closing the popup, or clicking elsewhere, removes the helper window.
        menu.addPopupMenuListener(new PopupMenuListener() {
            @Override
            public void popupMenuWillBecomeVisible(PopupMenuEvent e) {
            }

            @Override
            public void popupMenuWillBecomeInvisible(PopupMenuEvent e) {
                menu.removePopupMenuListener(this);
                owner.dispose();
            }

            @Override
            public void popupMenuCanceled(PopupMenuEvent e) {
            }
        });
        owner.addWindowFocusListener(new WindowAdapter() {
            @Override
            public void windowLostFocus(WindowEvent e) {
                menu.setVisible(false);
            }
        });

        Dimension size = menu.getPreferredSize();
        GraphicsConfiguration screen = GraphicsEnvironment
                .getLocalGraphicsEnvironment().getDefaultScreenDevice()
                .getDefaultConfiguration();
        for (var device : GraphicsEnvironment.getLocalGraphicsEnvironment()
                .getScreenDevices()) {
            if (device.getDefaultConfiguration().getBounds().contains(click)) {
                screen = device.getDefaultConfiguration();
            }
        }
        Rectangle bounds = screen.getBounds();
        Insets insets = Toolkit.getDefaultToolkit().getScreenInsets(screen);
        int left = bounds.x + insets.left;
        int top = bounds.y + insets.top;
        int right = bounds.x + bounds.width - insets.right;
        int bottom = bounds.y + bounds.height - insets.bottom;

        int x = Math.min(click.x, right - size.width - 8);
        x = Math.max(left + 8, x);
        int y = click.y - size.height - 8;       // taskbar at the bottom: open upwards
        if (y < top) {
            y = Math.min(click.y + 8, bottom - size.height - 8);
        }
        menu.show(owner, x - click.x, y - click.y);
    }

    private static void quality(Graphics2D g) {
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING,
                RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING,
                RenderingHints.VALUE_TEXT_ANTIALIAS_LCD_HRGB);
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,
                RenderingHints.VALUE_INTERPOLATION_BICUBIC);
    }

    /** The CineBox mark, name and the address it is running on. */
    private static final class Header extends JComponent {
        private final String address;
        private final String network;
        private final Color networkColor;

        Header(int port, LanMode.Status lan) {
            this.address = "Running on localhost:" + port;
            this.network = !lan.on() ? "LAN mode is off"
                    : lan.url() == null ? "LAN mode: no network" : "LAN: " + lan.url();
            this.networkColor = lan.on() ? GOLD : MUTED;
            setPreferredSize(new Dimension(264, 76));
            setOpaque(false);
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = (Graphics2D) graphics.create();
            quality(g);
            g.drawImage(Brand.icon(64), 10, 9, 40, 40, null);
            g.setFont(new Font("Segoe UI", Font.BOLD, 15));
            g.setColor(GOLD);
            g.drawString("CineBox", 60, 26);
            g.setFont(new Font("Segoe UI", Font.PLAIN, 12));
            g.setColor(MUTED);
            g.drawString(address, 60, 44);
            g.setFont(new Font("Segoe UI", Font.PLAIN, 11));
            g.setColor(networkColor);
            g.drawString(network, 60, 62);
            g.dispose();
        }
    }

    private static final class Rule extends JComponent {
        Rule() {
            setPreferredSize(new Dimension(264, 9));
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = (Graphics2D) graphics.create();
            g.setComposite(AlphaComposite.SrcOver.derive(0.45f));
            g.setColor(GOLD);
            g.fillRect(8, 4, getWidth() - 16, 1);
            g.dispose();
        }
    }

    /** A menu row that lights up gold when hovered or keyboard-selected. */
    private static final class Item extends JMenuItem {
        private final boolean danger;

        Item(String text, boolean danger, Runnable action) {
            super(text);
            this.danger = danger;
            setOpaque(false);
            setBorderPainted(false);
            setFocusPainted(false);
            setPreferredSize(new Dimension(264, 36));
            setFont(new Font("Segoe UI", Font.PLAIN, 14));
            addActionListener(event -> action.run());
        }

        @Override
        protected void paintComponent(Graphics graphics) {
            Graphics2D g = (Graphics2D) graphics.create();
            quality(g);
            boolean lit = getModel().isArmed() || getModel().isRollover();
            if (lit) {
                g.setColor(HOVER);
                g.fillRoundRect(0, 0, getWidth(), getHeight(), 8, 8);
                g.setColor(danger ? DANGER : GOLD);
                g.fillRoundRect(0, 8, 3, getHeight() - 16, 3, 3);
            }
            g.setFont(getFont());
            g.setColor(danger ? DANGER : (lit ? GOLD : TEXT));
            int baseline = (getHeight() + g.getFontMetrics().getAscent()
                    - g.getFontMetrics().getDescent()) / 2;
            g.drawString(getText(), 16, baseline);
            g.dispose();
        }
    }
}
