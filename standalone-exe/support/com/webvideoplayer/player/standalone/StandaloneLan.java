package com.webvideoplayer.player.standalone;

import com.webvideoplayer.player.lan.LanMode;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * Hands the running server's LAN mode to the tray menu. Both live in the same
 * process, so LAN mode needs no web endpoint that a page could call.
 */
@Component
@ConditionalOnProperty(name = "cinebox.standalone.ui-dir")
public class StandaloneLan {

    private static volatile LanMode lanMode;

    public StandaloneLan(LanMode running) {
        lanMode = running;
    }

    /** Available once the backend has started. */
    public static LanMode lanMode() {
        return lanMode;
    }
}
