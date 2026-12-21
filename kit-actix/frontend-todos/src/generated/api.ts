// GÉNÉRÉ depuis openapi/todos.openapi.json par frontend-todos/scripts/gen-api.mjs.
// NE PAS ÉDITER À LA MAIN — regénéré par `npm run prebuild` ; le gate contrat vérifie sa fraîcheur.

export type Transport = (
  url: string,
  options?: { method?: string; body?: string; headers?: Record<string, string> },
) => Promise<unknown>;

export interface TodoView {
  id: string;
  title: string;
  done: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface TodoList {
  items: TodoView[];
}

export interface TodoCreateInput {
  title: string;
}

export interface Deleted {
  deleted: boolean;
}

export interface CredentialsInput {
  email: string;
  password: string;
}

export interface AccountView {
  id: string;
  email: string;
}

export interface TokenView {
  token: string;
  tokenType: string;
  expiresAt: string;
}

export interface LogoutResult {
  loggedOut: boolean;
  endSessionUrl?: string | null;
}

export interface AuthConfig {
  mode: string;
  registration: boolean;
}

export interface Health {
  status: string;
  identite: string;
  protection: string;
  secondFactor: string;
}

export interface Error {
  error: string;
}

export interface ErrorList {
  errors: string[];
}

export interface EffacementInput {
  confirmation: string;
}

export interface Erased {
  erased: boolean;
}

export interface LoginView {
  id: string;
  email: string;
  step: string;
}

export interface CodeInput {
  code: string;
}

export interface EnrolmentView {
  secret: string;
  otpauthUri: string;
}

export interface RecoveryCodesView {
  recoveryCodes: string[];
}

/** Schémas de sécurité du contrat (components.securitySchemes). */
export const securitySchemes = {
  "sessionCookie": {
    "type": "apiKey",
    "in": "cookie",
    "name": "__Host-todo_session",
    "description": "Session du front, posée par POST /api/auth/login ou au retour du fournisseur d'identité (HttpOnly, Secure, SameSite=Strict, 12 h). En développement http : todo_session."
  },
  "csrfHeader": {
    "type": "apiKey",
    "in": "header",
    "name": "X-CSRF-Token",
    "description": "Double soumission : sur toute requête non sûre authentifiée par cookie, égal au cookie lisible __Host-todo_csrf (todo_csrf en développement)."
  },
  "bearerAuth": {
    "type": "http",
    "scheme": "bearer",
    "description": "Jeton opaque (30 jours) délivré par POST /api/auth/token depuis une session. Non soumis à l'en-tête anti-falsification."
  },
  "preauthCookie": {
    "type": "apiKey",
    "in": "cookie",
    "name": "__Host-todo_preauth",
    "description": "Session partielle du second facteur, posée par POST /api/auth/login quand un code ou un enrôlement est attendu (dix minutes) ; n'ouvre que les routes du second facteur. Avec le cookie anti-falsification. En développement http : todo_preauth."
  }
} as const;

/** Schémas acceptés par opération ; liste vide = opération ouverte. */
export const operationSecurity = {
  "health": [],
  "authConfig": [],
  "register": [],
  "login": [],
  "issueToken": [
    "csrfHeader",
    "sessionCookie"
  ],
  "verifySecondFactor": [
    "csrfHeader",
    "preauthCookie"
  ],
  "startSecondFactorEnrolment": [
    "csrfHeader",
    "preauthCookie",
    "sessionCookie"
  ],
  "confirmSecondFactorEnrolment": [
    "csrfHeader",
    "preauthCookie",
    "sessionCookie"
  ],
  "logout": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "me": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "eraseAccount": [
    "csrfHeader",
    "sessionCookie"
  ],
  "listTodos": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "createTodo": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "getTodo": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "toggleTodo": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ],
  "deleteTodo": [
    "bearerAuth",
    "csrfHeader",
    "sessionCookie"
  ]
} as const;

/** Opérations de navigation (redirections) : `location.assign(navigations.x)`, jamais un appel du transport. */
export const navigations = {
  "oidcStart": "/api/auth/oidc/start",
  "oidcCallback": "/api/auth/oidc/callback"
} as const;

export interface ClientOptions {
  /** Jeton porteur d'un client d'API. Sans lui, l'identité est le cookie de session du navigateur. */
  bearerToken?: string;
}

export function createTodosClient(transport: Transport, options: ClientOptions = {}) {
  const bearer = (): Record<string, string> | undefined =>
    options.bearerToken ? { Authorization: `Bearer ${options.bearerToken}` } : undefined;
  return {
    health: (): Promise<Health> =>
      transport(`api/health`, { method: 'GET' }) as Promise<Health>,
    authConfig: (): Promise<AuthConfig> =>
      transport(`api/auth/config`, { method: 'GET' }) as Promise<AuthConfig>,
    register: (input: CredentialsInput): Promise<AccountView> =>
      transport(`api/auth/register`, { method: 'POST', body: JSON.stringify(input) }) as Promise<AccountView>,
    login: (input: CredentialsInput): Promise<LoginView> =>
      transport(`api/auth/login`, { method: 'POST', body: JSON.stringify(input) }) as Promise<LoginView>,
    issueToken: (): Promise<TokenView> =>
      transport(`api/auth/token`, { method: 'POST' }) as Promise<TokenView>,
    verifySecondFactor: (input: CodeInput): Promise<AccountView> =>
      transport(`api/auth/second-factor/verify`, { method: 'POST', body: JSON.stringify(input) }) as Promise<AccountView>,
    startSecondFactorEnrolment: (): Promise<EnrolmentView> =>
      transport(`api/auth/second-factor/enrolment`, { method: 'POST' }) as Promise<EnrolmentView>,
    confirmSecondFactorEnrolment: (input: CodeInput): Promise<RecoveryCodesView> =>
      transport(`api/auth/second-factor/enrolment/confirm`, { method: 'POST', body: JSON.stringify(input) }) as Promise<RecoveryCodesView>,
    logout: (): Promise<LogoutResult> =>
      transport(`api/auth/logout`, { method: 'POST', headers: bearer() }) as Promise<LogoutResult>,
    me: (): Promise<AccountView> =>
      transport(`api/auth/me`, { method: 'GET', headers: bearer() }) as Promise<AccountView>,
    eraseAccount: (input: EffacementInput): Promise<Erased> =>
      transport(`api/auth/me`, { method: 'DELETE', body: JSON.stringify(input) }) as Promise<Erased>,
    listTodos: (): Promise<TodoList> =>
      transport(`api/todos`, { method: 'GET', headers: bearer() }) as Promise<TodoList>,
    createTodo: (input: TodoCreateInput): Promise<TodoView> =>
      transport(`api/todos`, { method: 'POST', body: JSON.stringify(input), headers: bearer() }) as Promise<TodoView>,
    getTodo: (id: string): Promise<TodoView> =>
      transport(`api/todos/${encodeURIComponent(id)}`, { method: 'GET', headers: bearer() }) as Promise<TodoView>,
    toggleTodo: (id: string): Promise<TodoView> =>
      transport(`api/todos/${encodeURIComponent(id)}`, { method: 'PATCH', headers: bearer() }) as Promise<TodoView>,
    deleteTodo: (id: string): Promise<Deleted> =>
      transport(`api/todos/${encodeURIComponent(id)}`, { method: 'DELETE', headers: bearer() }) as Promise<Deleted>,
  };
}
