// Roman 2.0 — page SANDPIT (provisoire) : banc de test RAG + GraphRAG.
//  - npm run build : compile l'application dans ../public/sandpit_assets (sandpit.js, sandpit.css),
//    chargée par la page Rails /sandpit (SandpitController), réservée aux utilisateurs connectés.
//  - npm run dev   : mode développement sur http://localhost:5173, l'API étant celle de Rails (port 3000).
//    Se connecter d'abord sur http://localhost:3000 : le cookie de session vaut aussi pour le port 5173.
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  base: "/sandpit_assets/",
  build: {
    outDir: "../public/sandpit_assets",
    emptyOutDir: true,
    rollupOptions: {
      input: "src/main.jsx", // pas de index.html généré : la page HTML est servie par Rails (/sandpit)
      output: {
        entryFileNames: "sandpit.js",
        chunkFileNames: "sandpit-[name].js",
        assetFileNames: "sandpit[extname]",
      },
    },
  },
  server: {
    port: 5173,
    proxy: { "/api": { target: "http://127.0.0.1:3000", changeOrigin: true } },
  },
});
