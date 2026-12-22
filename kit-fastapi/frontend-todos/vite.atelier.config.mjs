import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

// Atelier seulement (atelier/compose.yml) : serveur de dev de Vite, rechargement à chaud de
// l'îlot, /api relayé vers le back (même origine : cookies de session et contrôle de l'origine
// valent comme en production). Le build de production reste vite.config.mjs, inchangé.
//
// Mode maquette (ATELIER_MODE=maquette) : /api est relayé vers l'API simulée depuis le contrat
// (Prism), qui ne pose aucun cookie. Le relais tient donc une session de maquette, une seule, en
// deux temps comme le vrai back (ADR-003) : une connexion réussie ouvre la session partielle (un
// cookie de pré-authentification fictif, que le contrat exige pour le second facteur), un code
// accepté ouvre la session (un jeton porteur fictif, que le contrat accepte : bearerAuth), la
// déconnexion ferme tout. L'îlot, lui, ne change pas.
const maquette = process.env.ATELIER_MODE === 'maquette';
let preauthMaquette = false;
let sessionMaquette = false;

function relaisMaquette(proxy) {
  proxy.on('proxyReq', (requete) => {
    if (preauthMaquette) requete.setHeader('Cookie', '__Host-todo_preauth=maquette');
    if (sessionMaquette) requete.setHeader('Authorization', 'Bearer maquette');
  });
  proxy.on('proxyRes', (reponse, requete) => {
    const chemin = (requete.url ?? '').split('?')[0];
    const reussi = requete.method === 'POST' && reponse.statusCode === 200;
    if (reussi && chemin.endsWith('/api/auth/login')) preauthMaquette = true;
    if (reussi && (chemin.endsWith('/api/auth/second-factor/verify')
      || chemin.endsWith('/api/auth/second-factor/enrolment/confirm'))) sessionMaquette = true;
    if (requete.method === 'POST' && chemin.endsWith('/api/auth/logout')) preauthMaquette = sessionMaquette = false;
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
