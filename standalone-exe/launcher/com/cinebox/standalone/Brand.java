package com.cinebox.standalone;

import java.awt.Image;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.io.InputStream;
import javax.imageio.ImageIO;

/**
 * The CineBox icon for the tray. It is the real CineBox app icon (the same
 * artwork as the web UI's logo), packed into the launcher jar as mark.png by
 * build-exe.ps1 / prepare-brand.ps1. Nothing is drawn in code.
 */
public final class Brand {

    private Brand() {
    }

    /** The start-up splash artwork (1280x800), or null if not packed. */
    public static Image splash() {
        try (InputStream in = Brand.class.getResourceAsStream("splash.png")) {
            return in == null ? null : ImageIO.read(in);
        } catch (IOException ignored) {
            return null;
        }
    }

    public static Image icon(int size) {
        try (InputStream in = Brand.class.getResourceAsStream("mark.png")) {
            if (in != null) {
                BufferedImage image = ImageIO.read(in);
                if (image != null) {
                    return image.getScaledInstance(
                            size, size, Image.SCALE_SMOOTH);
                }
            }
        } catch (IOException ignored) {
            // fall through to the plain placeholder below
        }
        return new BufferedImage(size, size, BufferedImage.TYPE_INT_ARGB);
    }
}
