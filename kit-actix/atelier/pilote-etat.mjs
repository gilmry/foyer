// État du pilote pour l'UI Foyer (v0, #78) : lu par le service garde, qui n'a ni réseau ni droit
// d'écriture sur le code. Entrées : .foyer/evenements.jsonl (écrit par l'agent et les gates) et le
// registre d'état du projet (PROJET.md, RELEASE.md ou RETROFIT.md). Sortie : un JSON sûr, que la
// page n'affiche qu'en texte.
//
// Le journal est écrit depuis le conteneur de l'agent : on ne lui fait pas confiance. Une ligne
// n'est retenue que si chaque champ a sa forme (type en liste fermée, nom en [a-z0-9-]) ; les
// autres sont comptées, jamais recopiées. Du registre, on ne garde que la porte (liste fermée), la
// phase (texte court) et le nombre d'arbitrages en attente.
import { readFileSync, writeFileSync, renameSync, existsSync } from 'node:fs';

const [, , racine = '/workspace', sortie = '/etat/pilote.json'] = process.argv;
const TYPES = new Set(['commande', 'role', 'skill', 'gate', 'arbitrage']);
const STATUTS = new Set(['vert', 'rouge', 'ouvert', 'tranche']);
const PORTES = new Set(['nouveau', 'rétrofit', 'retrofit', 'release', 'exploitation', 'export', 'decommissionnement']);
const NOM = /^[a-z0-9][a-z0-9-]{0,63}$/;
const MOT = /^[A-Za-z0-9._-]{1,64}$/;
const QUAND = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;

function lire(chemin) { try { return readFileSync(chemin, 'utf8'); } catch { return null; } }

const etat = {
  quand: new Date().toISOString(),
  pilote: null, harnais: null,
  commande: null, role: null, skills: [], gates: {}, arbitrages: [],
  ignorees: 0, registre: null,
};

const journal = lire(`${racine}/.foyer/evenements.jsonl`);
if (journal) {
  const arbitrages = new Map();
  for (const brute of journal.split('\n').slice(-1000)) {
    if (!brute.trim()) continue;
    let e;
    try { e = JSON.parse(brute); } catch { etat.ignorees++; continue; }
    const valide = e && typeof e === 'object' && TYPES.has(e.type) && NOM.test(e.nom ?? '')
      && QUAND.test(e.quand ?? '') && (e.statut === undefined || STATUTS.has(e.statut))
      && (e.pilote === undefined || MOT.test(e.pilote)) && (e.harnais === undefined || MOT.test(e.harnais));
    if (!valide) { etat.ignorees++; continue; }
    const ev = { nom: e.nom, quand: e.quand };
    if (e.pilote) etat.pilote = e.pilote;
    if (e.harnais) etat.harnais = e.harnais;
    switch (e.type) {
      case 'commande': etat.commande = ev; break;
      case 'role': etat.role = ev; etat.skills = []; break;  // un nouveau rôle repart de zéro
      case 'skill':
        etat.skills = [...etat.skills.filter((s) => s.nom !== e.nom), ev].slice(-5); break;
      case 'gate': if (e.statut === 'vert' || e.statut === 'rouge') etat.gates[e.nom] = { ...ev, statut: e.statut }; break;
      case 'arbitrage':
        if (e.statut === 'tranche') arbitrages.delete(e.nom); else arbitrages.set(e.nom, ev); break;
    }
  }
  etat.arbitrages = [...arbitrages.values()];
}

for (const fichier of ['PROJET.md', 'RELEASE.md', 'RETROFIT.md']) {
  const texte = lire(`${racine}/${fichier}`);
  if (texte === null) continue;
  const porte = /\*\*Porte active\*\*\s*:\s*`([^`]+)`/.exec(texte)?.[1] ?? null;
  let phase = /\*\*Phase \/ étape\*\*\s*:\s*(.+)/.exec(texte)?.[1]?.trim() ?? null;
  if (phase) phase = phase.replace(/[<>`*]/g, '').slice(0, 160);
  // Lignes du tableau sous « 🔴 En attente », hors en-tête et séparateur.
  const bloc = /###\s*🔴 En attente[^\n]*\n([\s\S]*?)(?=\n###|\n## |$)/.exec(texte)?.[1] ?? '';
  const lignes = bloc.split('\n').filter((l) => l.startsWith('|'));
  const enAttente = Math.max(0, lignes.filter((l) => !/^\|\s*-/.test(l)).length - 1);
  etat.registre = { fichier, porte: PORTES.has(porte) ? porte : null, phase, arbitrages: enAttente };
  break;
}

writeFileSync(`${sortie}.tmp`, JSON.stringify(etat));
renameSync(`${sortie}.tmp`, sortie);
if (existsSync(`${sortie}.tmp`)) process.exit(1);
