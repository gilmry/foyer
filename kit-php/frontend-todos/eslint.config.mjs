// ESLint des îlots (foyer#85) : rapport d'EXIGENCE DE JALON, jamais bloquant (harness/lint-front.sh).
// Fichier identique dans les trois kits : ne pas y mettre de règle propre à un kit.
// Svelte par eslint-plugin-svelte, TypeScript par typescript-eslint (sans typage : rapide, sans
// tsconfig), JavaScript par les règles recommandées. Le client généré depuis le contrat n'est pas
// relu : il se régénère (`npm run gen:api`), il ne se corrige pas à la main.
import js from '@eslint/js';
import { defineConfig } from 'eslint/config';
import svelte from 'eslint-plugin-svelte';
import globals from 'globals';
import ts from 'typescript-eslint';

export default defineConfig(
  { ignores: ['node_modules/', 'dist/', 'src/generated/'] },
  js.configs.recommended,
  ts.configs.recommended,
  svelte.configs.recommended,
  { languageOptions: { globals: { ...globals.browser } } },
  {
    files: ['**/*.svelte', '**/*.svelte.ts', '**/*.svelte.js'],
    languageOptions: { parserOptions: { parser: ts.parser } },
  },
  { files: ['scripts/**', '*.config.mjs', 'eslint.config.mjs'], languageOptions: { globals: { ...globals.node } } },
);
