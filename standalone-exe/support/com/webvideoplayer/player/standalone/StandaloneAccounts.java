package com.webvideoplayer.player.standalone;

import com.webvideoplayer.player.auth.PasswordReset;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * Hands the admin password reset to the tray menu. Both live in the same process, so the reset
 * needs no web endpoint that a page could call.
 */
@Component
@ConditionalOnProperty(name = "cinebox.standalone.ui-dir")
public class StandaloneAccounts {

    private static volatile PasswordReset passwordReset;

    public StandaloneAccounts(PasswordReset running) {
        passwordReset = running;
    }

    /** Available once the backend has started. */
    public static PasswordReset passwordReset() {
        return passwordReset;
    }
}
