// Build configuration used only by the standalone-exe tool.
//
// It is copied into a temporary checkout of the UI and never into the
// project itself. Two things differ from the normal build:
//   * the API base URL is empty, so the UI calls the same server that
//     served it (the exe serves UI and API on one port);
//   * .env files are ignored, so the development value
//     (http://localhost:8080) can never end up in the bundle.
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  envDir: false,
  define: {
    "import.meta.env.VITE_API_BASE_URL": JSON.stringify(""),
  },
  build: {
    outDir: process.env.CINEBOX_UI_OUT,
    emptyOutDir: true,
  },
});
