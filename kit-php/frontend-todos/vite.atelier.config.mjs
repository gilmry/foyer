import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

// Atelier seulement (atelier/compose.yml) : serveur de dev de Vite, rechargement à chaud de
// l'îlot, /api relayé vers le back (même origine : cookies de session et contrôle de l'origine
// valent comme en production). Le build de production reste vite.config.mjs, inchangé.
//
// Mode maquette (ATELIER_MODE=maquette) : /api est relayé vers l'API simulée depuis le contrat
// (Prism), qui ne pose aucun cookie. Le relais tient donc une session de maquette, une seule :
// une connexion réussie l'ouvre, une déconnexion la ferme, et tant qu'elle est ouverte il ajoute
// un jeton porteur fictif, que le contrat accepte (bearerToken). L'îlot, lui, ne change pas.
const maquette = process.env.ATELIER_MODE === 'maquette';
let sessionMaquette = false;

function relaisMaquette(proxy) {
  proxy.on('proxyReq', (requete) => {
    if (sessionMaquette) requete.setHeader('Authorization', 'Bearer maquette');
  });
  proxy.on('proxyRes', (reponse, requete) => {
    const chemin = (requete.url ?? '').split('?')[0];
    if (requete.method === 'POST' && chemin.endsWith('/api/login') && reponse.statusCode === 200) sessionMaquette = true;
    if (requete.method === 'POST' && chemin.endsWith('/api/logout')) sessionMaquette = false;
  });
}

export default defineConfig({
  plugins: [svelte()],
  server: {
    host: '0.0.0.0',
    port: 4321,
    strictPort: true,
    // Sauvegardes faites depuis un autre conteneur (l'agent) ou depuis WSL : inotify ne les voit pas.
    watch: { usePolling: true, interval: 300 },
    proxy: {
      '/api': {
        target: process.env.ATELIER_API || 'http://back:8080',
        changeOrigin: false,
        ...(maquette ? { configure: relaisMaquette } : {}),
      },
    },
  },
});
