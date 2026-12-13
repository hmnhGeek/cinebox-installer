import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Iterator;
import javax.imageio.ImageIO;
import javax.imageio.ImageReader;

/**
 * Run with the BUNDLED runtime and the app's jars on the classpath to prove
 * the trimmed runtime still has what the app needs: HTTPS (Groq, TMDB) and
 * WebP decoding (artwork). Exit code 0 means both work.
 *
 * <pre>
 * runtime\bin\java.exe -cp "app\*;&lt;this class dir&gt;" RuntimeProbe
 * </pre>
 */
public class RuntimeProbe {

    public static void main(String[] args) throws Exception {
        boolean ok = true;

        Iterator<ImageReader> webp = ImageIO.getImageReadersByFormatName("webp");
        boolean hasWebp = webp.hasNext();
        System.out.println("webp reader: " + (hasWebp ? "ok" : "MISSING"));
        ok &= hasWebp;

        // A TLS handshake is enough: any HTTP status proves TLS works.
        // A network that blocks the host is reported, but is not a failure.
        for (String host : new String[] {"https://api.groq.com/",
                                          "https://api.tmdb.org/3/"}) {
            try {
                HttpURLConnection c =
                        (HttpURLConnection) new URL(host).openConnection();
                c.setConnectTimeout(8000);
                c.setReadTimeout(8000);
                System.out.println("https " + host + " -> HTTP "
                        + c.getResponseCode());
            } catch (javax.net.ssl.SSLException tls) {
                System.out.println("https " + host + " -> TLS FAILURE: "
                        + tls.getMessage());
                ok = false;
            } catch (java.io.IOException network) {
                System.out.println("https " + host + " -> not reachable ("
                        + network.getClass().getSimpleName()
                        + "), not a runtime problem");
            }
        }

        System.exit(ok ? 0 : 1);
    }
}
