import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

// Atelier seulement (atelier/compose.yml) : serveur de dev de Vite, rechargement à chaud de
// l'îlot, /api relayé vers le back (même origine : cookies de session et contrôle de l'origine
// valent comme en production). Le build de production reste vite.config.mjs, inchangé.
export default defineConfig({
  plugins: [svelte()],
  server: {
    host: '0.0.0.0',
    port: 4321,
    strictPort: true,
    // Sauvegardes faites depuis un autre conteneur (l'agent) ou depuis WSL : inotify ne les voit pas.
    watch: { usePolling: true, interval: 300 },
    proxy: {
      '/api': { target: process.env.ATELIER_API || 'http://back:8080', changeOrigin: false },
    },
  },
});
