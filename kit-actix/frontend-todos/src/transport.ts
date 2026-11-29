// Couche réseau de l'îlot : fetch + gestion d'erreur. Aucune URL d'endpoint en dur ici —
// les chemins et les types viennent du client généré (src/generated/api.ts, issu d'OpenAPI).
// `credentials: 'same-origin'` : le navigateur joint le cookie de session (HttpOnly, donc
// invisible de ce script) aux seules requêtes vers notre propre origine.
// Double soumission : toute requête non sûre recopie le cookie anti-falsification (lisible,
// lui) dans l'en-tête `X-CSRF-Token` ; un autre site ne peut ni lire ce cookie ni poser l'en-tête.
import type { Transport } from './generated/api';

/** Erreur d'API : porte le code HTTP, pour distinguer « non connecté » (401) du reste. */
export class ApiError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const COOKIES_CSRF = ['__Host-todo_csrf', 'todo_csrf'];

function jetonAntiFalsification(): string | undefined {
  for (const part of document.cookie.split(';')) {
    const [nom, ...reste] = part.trim().split('=');
    if (COOKIES_CSRF.includes(nom)) return decodeURIComponent(reste.join('='));
  }
  return undefined;
}

export function createBrowserTransport(): Transport {
  return async (url, options = {}) => {
    const method = options.method ?? 'GET';
    const headers: Record<string, string> = { 'Content-Type': 'application/json', ...(options.headers ?? {}) };
    const csrf = jetonAntiFalsification();
    if (csrf && !['GET', 'HEAD', 'OPTIONS'].includes(method)) headers['X-CSRF-Token'] = csrf;
    const res = await fetch(url, { method, credentials: 'same-origin', headers, body: options.body });
    const text = await res.text();
    let data: unknown = null;
    if (text) {
      try {
        data = JSON.parse(text);
      } catch {
        data = text;
      }
    }
    if (!res.ok) {
      const errs = (data as { errors?: string[] })?.errors;
      const msg =
        (Array.isArray(errs) && errs.length ? errs.join(' ') : null) ??
        (data as { error?: string })?.error ??
        `HTTP ${res.status}`;
      throw new ApiError(res.status, msg);
    }
    return data;
  };
}
