// Convertit le rapport JSON d'ESLint en SARIF 2.1.0 (format imposé pour les constats), sans
// dépendance : le formateur SARIF publié tire une seconde copie d'ESLint 8 et une dépendance non
// épinglée. Fichier identique dans les trois kits.
//   node scripts/eslint-sarif.mjs <eslint.json> <racine analysée> <préfixe dans le dépôt>
import { readFileSync } from 'node:fs';
import { relative } from 'node:path';

const [entree, racine, prefixe] = process.argv.slice(2);
const rapport = JSON.parse(readFileSync(entree, 'utf8'));
const regles = new Map();
const resultats = [];
for (const fichier of rapport) {
  const uri = [prefixe, relative(racine, fichier.filePath)].filter(Boolean).join('/');
  for (const m of fichier.messages) {
    const id = m.ruleId || 'eslint/analyse';
    if (!regles.has(id)) regles.set(id, { id, shortDescription: { text: id } });
    resultats.push({
      ruleId: id,
      level: m.severity === 2 ? 'error' : 'warning',
      message: { text: m.message },
      locations: [{
        physicalLocation: {
          artifactLocation: { uri },
          region: { startLine: m.line || 1, startColumn: m.column || 1 },
        },
      }],
    });
  }
}
const version = (() => {
  try { return JSON.parse(readFileSync('node_modules/eslint/package.json', 'utf8')).version; } catch { return undefined; }
})();
process.stdout.write(JSON.stringify({
  version: '2.1.0',
  $schema: 'https://json.schemastore.org/sarif-2.1.0.json',
  runs: [{ tool: { driver: { name: 'ESLint', version, rules: [...regles.values()] } }, results: resultats }],
}, null, 1) + '\n');
