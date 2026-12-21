// gen-api.mjs — génère un client TypeScript TYPÉ (src/generated/api.ts) depuis le contrat OpenAPI.
// Source de vérité : ../openapi/todos.openapi.json. Le front ne connaît d'URL/endpoint que via ce
// client généré (anti-drift). Lancé par `npm run prebuild`. NE PAS éditer api.ts à la main.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
// OPENAPI_CONTRAT : autre fichier de openapi/ (ex. le contrat d'un projet dérivé, pour la maquette).
const SPEC = resolve(HERE, '../../openapi/' + (process.env.OPENAPI_CONTRAT || 'todos.openapi.json'));
const OUT = process.env.API_TS_OUT || resolve(HERE, '../src/generated/api.ts');

const spec = JSON.parse(readFileSync(SPEC, 'utf8'));
const schemas = spec.components?.schemas ?? {};

const refName = (ref) => ref.split('/').pop();

function tsType(schema) {
  if (!schema) return 'unknown';
  if (schema.nullable) return `${tsType({ ...schema, nullable: false })} | null`;
  if (schema.$ref) return refName(schema.$ref);
  if (schema.anyOf) {
    const parts = schema.anyOf.map(tsType).filter((t) => t !== 'null');
    const nullable = schema.anyOf.some((s) => s.type === 'null');
    return parts.join(' | ') + (nullable ? ' | null' : '');
  }
  switch (schema.type) {
    case 'string': return 'string';
    case 'integer':
    case 'number': return 'number';
    case 'boolean': return 'boolean';
    case 'array': {
      const it = tsType(schema.items);
      return /[|&]/.test(it) ? `(${it})[]` : `${it}[]`;
    }
    case 'object':
    default:
      if (schema.properties) {
        const req = new Set(schema.required ?? []);
        const fields = Object.entries(schema.properties)
          .map(([k, v]) => `  ${k}${req.has(k) ? '' : '?'}: ${tsType(v)};`)
          .join('\n');
        return `{\n${fields}\n}`;
      }
      return 'unknown';
  }
}

// 1. Interfaces des schémas nommés (objets uniquement).
const interfaces = Object.entries(schemas)
  .filter(([, s]) => s.type === 'object' && s.properties)
  .map(([name, s]) => `export interface ${name} ${tsType(s)}`)
  .join('\n\n');

// 2. Méthodes typées par operationId.
const successOf = (op) => op.responses?.['200'] ?? op.responses?.['201'];
const bodySchema = (op) => op.requestBody?.content?.['application/json']?.schema;
const respSchema = (op) => successOf(op)?.content?.['application/json']?.schema;

// Schémas de sécurité du contrat : le client les PORTE (constante exportée) et les APPLIQUE
// (jeton porteur ajouté aux opérations qui l'acceptent ; le cookie de session, lui, est joint
// par le navigateur). Une opération sans `security` dans le contrat part sans en-tête.
const securitySchemes = spec.components?.securitySchemes ?? {};
const bearerSchemes = new Set(
  Object.entries(securitySchemes)
    .filter(([, s]) => s.type === 'http' && String(s.scheme).toLowerCase() === 'bearer')
    .map(([name]) => name),
);
const securityOf = (op) => [...new Set((op.security ?? []).flatMap((req) => Object.keys(req)))].sort();

// Opérations de NAVIGATION (succès en redirection 3xx, pas de JSON) : le navigateur s'y rend,
// on n'y fait pas de fetch. Le client en porte les chemins, pour qu'aucune URL ne soit en dur.
const isNavigation = (op) =>
  !successOf(op) && Object.keys(op.responses ?? {}).some((code) => /^3\d\d$/.test(code));
const navigations = {};

const methods = [];
const operationSecurity = {};
const VERBES = ['get', 'post', 'put', 'patch', 'delete'];
const ignorees = [];
let avecQuery = false;
const ident = (nom) => nom.replace(/[^A-Za-z0-9_]+(.)?/g, (_, c) => (c ? c.toUpperCase() : ''));
for (const [path, ops] of Object.entries(spec.paths ?? {})) {
  for (const verbe of Object.keys(ops)) {
    if (!VERBES.includes(verbe) && !['parameters', 'summary', 'description', 'servers'].includes(verbe)) {
      ignorees.push(`${verbe.toUpperCase()} ${path} (verbe non géré)`);
    }
  }
  for (const http of VERBES) {
    const op = ops[http];
    if (!op) continue;
    if (!op.operationId) { ignorees.push(`${http.toUpperCase()} ${path} (sans operationId)`); continue; }
    if (isNavigation(op)) {
      navigations[op.operationId] = path;
      continue;
    }
    // Paramètres de chemin : tous, pas seulement {id} ; chacun devient un argument.
    const params = [...path.matchAll(/\{([^}]+)\}/g)].map((m) => m[1]);
    const body = bodySchema(op);
    const ret = respSchema(op) ? tsType(respSchema(op)) : 'unknown';
    let jsPath = path.replace(/^\//, '');
    for (const p of params) jsPath = jsPath.replace(`{${p}}`, `\${encodeURIComponent(${ident(p)})}`);
    // Paramètres de requête : un objet `query`, obligatoire si l'un d'eux l'est.
    const enQuery = [...(ops.parameters ?? []), ...(op.parameters ?? [])].filter((p) => p.in === 'query');
    let query = null;
    if (enQuery.length) {
      avecQuery = true;
      const champs = enQuery.map((p) => `${JSON.stringify(p.name)}${p.required ? '' : '?'}: ${tsType(p.schema)}`).join('; ');
      query = `query${enQuery.some((p) => p.required) ? '' : '?'}: { ${champs} }`;
      jsPath += '${qs(query)}';
    }
    const args = [...params.map((p) => `${ident(p)}: string`), body ? `input: ${tsType(body)}` : null, query]
      .filter(Boolean).join(', ');
    const security = securityOf(op);
    operationSecurity[op.operationId] = security;
    let opts = `{ method: '${http.toUpperCase()}'`;
    if (body) opts += ", body: JSON.stringify(input)";
    if (security.some((name) => bearerSchemes.has(name))) opts += ', headers: bearer()';
    opts += ' }';
    methods.push(
      `    ${op.operationId}: (${args}): Promise<${ret}> =>\n` +
      `      transport(\`${jsPath}\`, ${opts}) as Promise<${ret}>,`
    );
  }
}
// Une opération du contrat que le client ne porte pas recréerait un appel écrit à la main : on s'arrête.
if (ignorees.length) {
  console.error(`gen-api : opération(s) du contrat non générée(s) :\n  ${ignorees.join('\n  ')}`);
  process.exit(1);
}
const helperQuery = avecQuery
  ? `\nconst qs = (query?: Record<string, unknown>): string => {
  const p = new URLSearchParams();
  for (const [k, v] of Object.entries(query ?? {})) if (v !== undefined && v !== null) p.append(k, String(v));
  const s = p.toString();
  return s ? \`?\${s}\` : '';
};\n`
  : '';

const out = `// GÉNÉRÉ depuis openapi/todos.openapi.json par frontend-todos/scripts/gen-api.mjs.
// NE PAS ÉDITER À LA MAIN — regénéré par \`npm run prebuild\` ; le gate contrat vérifie sa fraîcheur.

export type Transport = (
  url: string,
  options?: { method?: string; body?: string; headers?: Record<string, string> },
) => Promise<unknown>;

${interfaces}
${helperQuery}
/** Schémas de sécurité du contrat (components.securitySchemes). */
export const securitySchemes = ${JSON.stringify(securitySchemes, null, 2)} as const;

/** Schémas acceptés par opération ; liste vide = opération ouverte. */
export const operationSecurity = ${JSON.stringify(operationSecurity, null, 2)} as const;

/** Opérations de navigation (redirections) : \`location.assign(navigations.x)\`, jamais un appel du transport. */
export const navigations = ${JSON.stringify(navigations, null, 2)} as const;

export interface ClientOptions {
  /** Jeton porteur d'un client d'API. Sans lui, l'identité est le cookie de session du navigateur. */
  bearerToken?: string;
}

export function createTodosClient(transport: Transport, options: ClientOptions = {}) {
  const bearer = (): Record<string, string> | undefined =>
    options.bearerToken ? { Authorization: \`Bearer \${options.bearerToken}\` } : undefined;
  return {
${methods.join('\n')}
  };
}
`;

mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, out);
console.log(`api.ts généré : ${OUT}`);
