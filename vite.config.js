import { defineConfig } from "vite";

export default defineConfig({
  server: {
    host: true,
    port: 5173,
    proxy: {
      "/api/glm": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/health": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/auth": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/state": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/price": {
        target: "http://localhost:3000",
        changeOrigin: true,
        rewrite: (p) => p.replace(/^\/api\/price/, "")
      }
    }
  },
  build: {
    outDir: "dist",
    target: "es2020"
  }
});