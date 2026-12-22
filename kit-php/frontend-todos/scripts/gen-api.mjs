// gen-api.mjs — génère un client TypeScript TYPÉ (src/generated/api.ts) depuis le contrat OpenAPI.
// Source de vérité : ../openapi/todos.openapi.json. Le front ne connaît d'URL/endpoint que via ce
// client généré (anti-drift). Lancé par `npm run prebuild`. NE PAS éditer api.ts à la main.
// Le client porte aussi les schémas de sécurité du contrat et l'exigence de chaque opération.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const SPEC = resolve(HERE, '../../openapi/todos.openapi.json');
const OUT = process.env.API_TS_OUT || resolve(HERE, '../src/generated/api.ts');

const spec = JSON.parse(readFileSync(SPEC, 'utf8'));
const schemas = spec.components?.schemas ?? {};

const refName = (ref) => ref.split('/').pop();

function tsType(schema) {
  if (!schema) return 'unknown';
  if (schema.$ref) return refName(schema.$ref);
  if (schema.anyOf) {
    const parts = schema.anyOf.map(tsType).filter((t) => t !== 'null');
    const nullable = schema.anyOf.some((s) => s.type === 'null');
    return parts.join(' | ') + (nullable ? ' | null' : '');
  }
  if (schema.enum) return schema.enum.map((v) => JSON.stringify(v).replace(/"/g, "'")).join(' | ');
  // OpenAPI 3.0 : `nullable: true` ajoute null au type.
  if (schema.nullable) return `${tsType({ ...schema, nullable: false })} | null`;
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
const successOf = (op) => op.responses?.['200'] ?? op.responses?.['201'] ?? op.responses?.['202'] ?? op.responses?.['204'];
const bodySchema = (op) => op.requestBody?.content?.['application/json']?.schema;
const respSchema = (op) => successOf(op)?.content?.['application/json']?.schema;

// Opérations de NAVIGATION (succès en redirection 3xx, pas de JSON : l'identité déléguée, ADR-005) :
// le navigateur s'y rend, on n'y fait pas de requête. Le client en porte les chemins, pour qu'aucune
// URL ne soit en dur dans l'îlot (comme kit-fastapi et kit-actix).
const isNavigation = (op) =>
  !successOf(op) && Object.keys(op.responses ?? {}).some((code) => /^3\d\d$/.test(code));
const navigations = {};

const methods = [];
const security = [];
for (const [path, ops] of Object.entries(spec.paths ?? {})) {
  for (const http of ['get', 'post', 'patch', 'delete']) {
    const op = ops[http];
    if (!op?.operationId) continue;
    if (isNavigation(op)) {
      navigations[op.operationId] = path;
      continue;
    }
    const hasId = path.includes('{id}');
    const body = bodySchema(op);
    const query = (op.parameters ?? []).filter((p) => p.in === 'query');
    // Une réponse sans corps (204) est typée void : le client ne promet pas ce que l'API ne rend pas.
    // Corps OU réponse vide (200 et 204 au contrat) : les deux sont promis.
    const ret = respSchema(op) ? tsType(respSchema(op)) + (op.responses?.['204'] ? ' | void' : '') : op.responses?.['204'] ? 'void' : 'unknown';
    let jsPath = path.replace(/^\//, '').replace('{id}', '${encodeURIComponent(id)}');
    if (query.length) jsPath += '${queryString(params)}';
    const queryType = `{ ${query.map((p) => `${p.name}${p.required ? '' : '?'}: ${tsType(p.schema)}`).join('; ')} }`;
    const args = [
      hasId ? 'id: string' : null,
      body ? `input: ${tsType(body)}` : null,
      query.length ? `params: ${queryType} = {}` : null,
    ].filter(Boolean).join(', ');
    let opts = `{ method: '${http.toUpperCase()}'`;
    if (body) opts += ", body: JSON.stringify(input)";
    opts += ' }';
    methods.push(
      `    ${op.operationId}: (${args}): Promise<${ret}> =>\n` +
      `      transport(\`${jsPath}\`, ${opts}) as Promise<${ret}>,`
    );
    const required = (op.security ?? spec.security ?? []).flatMap((s) => Object.keys(s));
    security.push(`  ${op.operationId}: [${required.map((s) => `'${s}'`).join(', ')}],`);
  }
}

const schemes = Object.entries(spec.components?.securitySchemes ?? {})
  .map(([name, s]) => {
    const fields = Object.entries(s).filter(([k]) => k !== 'description').map(([k, v]) => `${k}: '${v}'`).join(', ');
    return `  ${name}: { ${fields} },`;
  })
  .join('\n');

const out = `// GÉNÉRÉ depuis openapi/todos.openapi.json par frontend-todos/scripts/gen-api.mjs.
// NE PAS ÉDITER À LA MAIN — regénéré par \`npm run prebuild\` ; le gate contrat vérifie sa fraîcheur.

export type Transport = (
  url: string,
  options?: { method?: string; body?: string; headers?: Record<string, string> },
) => Promise<unknown>;

${interfaces}

// Schémas de sécurité du contrat (components.securitySchemes).
export const securitySchemes = {
${schemes}
} as const;

// Par opération : les schémas qui l'ouvrent (l'un OU l'autre). Vide = opération publique.
export const operationSecurity = {
${security.join('\n')}
} as const;

// Opérations de navigation (redirections) : \`location.assign(navigations.x)\`, jamais une requête du transport.
export const navigations = ${JSON.stringify(navigations, null, 2)} as const;

function queryString(params: Record<string, string | number | undefined>): string {
  const pairs = Object.entries(params)
    .filter(([, v]) => v !== undefined)
    .map(([k, v]) => \`\${encodeURIComponent(k)}=\${encodeURIComponent(String(v))}\`);
  return pairs.length ? \`?\${pairs.join('&')}\` : '';
}

export function createTodosClient(transport: Transport) {
  return {
${methods.join('\n')}
  };
}
`;

mkdirSync(dirname(OUT), { recursive: true });
writeFileSync(OUT, out);
console.log(`api.ts généré : ${OUT}`);
