// Valide l'ordre écrit par le lanceur et en tire la consigne de l'agent et ses événements.
// Formes fermées seulement : une valeur hors forme arrête l'instance (exit 1), rien n'est rendu.
//   node consigne.mjs <ordre.json> <consigne.txt> <evenements.txt>
import { readFileSync, writeFileSync } from 'node:fs';

const [ordreF, consigneF, evenementsF] = process.argv.slice(2);
const o = JSON.parse(readFileSync(ordreF, 'utf8'));
const nom = /^[a-z0-9][a-z0-9-]{0,63}$/;
const mot = /^[A-Za-z0-9#._:-]{1,64}$/;
const libre = /^[A-Za-zÀ-ÿ0-9 ,-]{1,40}$/;
const refus = (m) => { console.error(`instance: ordre refusé : ${m}`); process.exit(1); };

if (o.produit !== process.env.FOYER_PRODUIT) refus('ordre d\'un autre produit');
for (const k of ['produit', 'type', 'source']) if (!nom.test(o[k] ?? '')) refus(k);
for (const k of ['reference', 'pour', 'harnais']) if (!mot.test(o[k] ?? '')) refus(k);
if (!nom.test((o.porte ?? '').normalize('NFD').replace(/[̀-ͯ]/g, ''))) refus('porte');
if (!libre.test(o.phase ?? '')) refus('phase');
const personas = o.personas ?? [], skills = o.skills ?? [];
if (!Array.isArray(personas) || !personas.every((p) => /^(bmad\/)?personas\/[a-z0-9-]+$/.test(p))) refus('personas');
if (!Array.isArray(skills) || !skills.every((s) => nom.test(s))) refus('skills');
if (o.role !== null && !nom.test(o.role ?? '')) refus('role');

const f = (chemin) => `/foyer/${chemin}.md`;
const lignes = [
  'Signal routé par le cockpit Foyer (pilote/signaux.md, règle 5). Tu es une instance automatique.',
  `Produit : ${o.produit}. Signal : type ${o.type}, source ${o.source}, référence ${o.reference}.`,
  `Porte : ${o.porte}, phase : ${o.phase}.`,
  personas.length ? `Persona : ${personas.map(f).join(', ')}.` : 'Persona : celui de la phase en cours, lu au registre.',
  skills.length ? `Skills : ${skills.map((s) => f(`skills/${s}`)).join(', ')}.` : 'Skills : ceux de la phase en cours.',
  o.role ? `Rôle exécutable : ${f(`pilote/roles/${o.role}`)}.` : 'Rôle exécutable : aucun, le persona et les skills donnent la séquence.',
  `Tu en réponds devant : ${o.pour}.`,
  'Suis la règle 3 de /foyer/pilote/signaux.md : inscris le signal au registre (sa référence, jamais son texte),',
  'joue la phase telle que le parcours la décrit, puis rends. Aucun point irréversible : pose l\'arbitrage et arrête-toi.',
];
writeFileSync(consigneF, lignes.join('\n') + '\n');
const ev = [];
const roles = personas.length ? personas.map((p) => p.split('/').pop()) : (o.role ? [o.role] : []);
for (const r of roles) ev.push(`role ${r}`);
for (const s of skills) ev.push(`skill ${s}`);
writeFileSync(evenementsF, ev.join('\n') + (ev.length ? '\n' : ''));
