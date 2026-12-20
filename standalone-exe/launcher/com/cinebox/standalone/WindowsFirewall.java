package com.cinebox.standalone;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Locale;

/**
 * Finds out whether Windows Firewall lets other devices reach CineBox.
 *
 * <p>Windows asks once, when CineBox first listens on the network. If that
 * question is dismissed it silently adds a Block rule and never asks again, so
 * the user is left with an address that does not open.
 */
final class WindowsFirewall {

    enum State { ALLOWED, BLOCKED, NOT_ALLOWED }

    private static final String RULES = "HKLM\\SYSTEM\\CurrentControlSet\\Services"
            + "\\SharedAccess\\Parameters\\FirewallPolicy\\FirewallRules";

    private WindowsFirewall() {
    }

    /** Reads the rules, which needs no administrator rights. Assumes the best if it cannot. */
    static State check() {
        String exe = ProcessHandle.current().info().command().orElse(null);
        if (exe == null) {
            return State.ALLOWED;
        }
        try {
            Process process = new ProcessBuilder("reg", "query", RULES)
                    .redirectErrorStream(true).start();
            String rules = new String(process.getInputStream().readAllBytes(), StandardCharsets.ISO_8859_1);
            return process.waitFor() == 0 ? evaluate(rules, exe) : State.ALLOWED;
        } catch (IOException unavailable) {
            return State.ALLOWED;
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
            return State.ALLOWED;
        }
    }

    /** A Block rule always wins. Allow counts once it covers private and public networks. */
    static State evaluate(String rules, String exe) {
        String app = "|app=" + plain(exe) + "|";
        boolean onPrivate = false;
        boolean onPublic = false;
        for (String line : rules.split("\\R")) {
            String rule = plain(line);
            if (!rule.contains(app) || !rule.contains("|active=true|") || !rule.contains("|dir=in|")
                    || rule.contains("|protocol=17|")) {
                continue;
            }
            if (rule.contains("|action=block|")) {
                return State.BLOCKED;
            }
            boolean everywhere = !rule.contains("|profile=");
            onPrivate |= everywhere || rule.contains("|profile=private|");
            onPublic |= everywhere || rule.contains("|profile=public|");
        }
        return onPrivate && onPublic ? State.ALLOWED : State.NOT_ALLOWED;
    }

    /** Console encodings differ, so letters outside ASCII are left out of the comparison. */
    private static String plain(String text) {
        return text.replaceAll("[^\\x20-\\x7e]", "").toLowerCase(Locale.ROOT);
    }

    /**
     * Replaces CineBox's own inbound rules with one that allows devices on the
     * same local network only. Windows asks the user for administrator approval.
     */
    static void allow() {
        String exe = ProcessHandle.current().info().command().orElse(null);
        if (exe == null) {
            return;
        }
        String script = "$exe = '" + exe.replace("'", "''") + "'\n"
                + "netsh advfirewall firewall delete rule name=all dir=in program=\"$exe\"\n"
                + "netsh advfirewall firewall add rule name=CineBox dir=in action=allow program=\"$exe\""
                + " protocol=TCP remoteip=localsubnet profile=any\n";
        String encoded = Base64.getEncoder().encodeToString(script.getBytes(StandardCharsets.UTF_16LE));
        try {
            new ProcessBuilder("powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command",
                    "Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList"
                            + " '-NoProfile','-EncodedCommand','" + encoded + "'")
                    .redirectErrorStream(true)
                    .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                    .start().waitFor();
        } catch (IOException ignored) {
            // The window keeps showing that the firewall is in the way.
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
        }
    }
}
