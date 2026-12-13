package com.webvideoplayer.player.standalone;

import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.io.FileSystemResource;
import org.springframework.core.io.Resource;
import org.springframework.web.servlet.config.annotation.ResourceHandlerRegistry;
import org.springframework.web.servlet.config.annotation.ViewControllerRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;
import org.springframework.web.servlet.resource.PathResourceResolver;

/**
 * Serves the built CineBox web UI from the standalone exe.
 *
 * <p>Only active when {@code cinebox.standalone.ui-dir} is set (the exe
 * launcher sets it), so it has no effect on normal development runs.
 *
 * <p>The UI uses browser-history routing, so a refresh on a page such as
 * {@code /collections/<id>} must return {@code index.html}. Requests for
 * missing files (anything with an extension) and for {@code /api/**} still
 * get a normal 404.
 */
@Configuration
@ConditionalOnProperty(name = "cinebox.standalone.ui-dir")
public class StandaloneUiConfig implements WebMvcConfigurer {

    private final Path uiDir;

    public StandaloneUiConfig(
            @Value("${cinebox.standalone.ui-dir}") String uiDir) {
        this.uiDir = Paths.get(uiDir).toAbsolutePath().normalize();
    }

    /**
     * Spring never offers an empty path to resource resolvers, so "/" is
     * forwarded to the page explicitly.
     */
    @Override
    public void addViewControllers(ViewControllerRegistry registry) {
        registry.addViewController("/").setViewName("forward:/index.html");
    }

    @Override
    public void addResourceHandlers(ResourceHandlerRegistry registry) {
        registry.addResourceHandler("/**")
                .addResourceLocations(uiDir.toUri().toString())
                .resourceChain(false)
                .addResolver(new SpaFallbackResolver(uiDir));
    }

    private static final class SpaFallbackResolver
            extends PathResourceResolver {

        private final Path indexFile;

        SpaFallbackResolver(Path uiDir) {
            this.indexFile = uiDir.resolve("index.html");
        }

        @Override
        protected Resource getResource(String resourcePath, Resource location)
                throws IOException {
            String path = resourcePath == null ? "" : resourcePath;
            Resource found = super.getResource(path, location);

            // "/" (or any folder) resolves to the directory itself, which
            // cannot be served: treat it like any other page route.
            if (found != null && !path.isEmpty() && !path.endsWith("/")
                    && !isDirectory(found)) {
                return found;
            }

            int lastSlash = path.lastIndexOf('/');
            String lastSegment = path.substring(lastSlash + 1);

            boolean isApi = path.equals("api") || path.startsWith("api/");
            boolean looksLikeFile = lastSegment.contains(".");

            if (isApi || looksLikeFile) {
                return null;
            }

            Resource index = new FileSystemResource(indexFile);

            return index.exists() && index.isReadable() ? index : null;
        }

        private static boolean isDirectory(Resource resource) {
            try {
                return resource.getFile().isDirectory();
            } catch (IOException notAFile) {
                return false;
            }
        }
    }
}
