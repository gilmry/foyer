<script>
  import { onMount } from 'svelte';
  import { createBrowserTransport } from './transport';
  import { createTodosClient, navigations } from './generated/api';

  // Client généré et TYPÉ (issu d'OpenAPI) = seule porte d'accès à l'API. L'identité est le
  // cookie de session posé par l'API à la connexion (mot de passe, ou retour du fournisseur
  // d'identité) : ce script ne voit ni ne stocke aucun jeton de session.
  const client = createTodosClient(createBrowserTransport());

  let ready = $state(false); // l'état de connexion est-il connu ?
  let account = $state(null); // { id, email } une fois connecté
  // Second facteur (ADR-009) : '' | 'mfa' (code attendu) | 'enrolement' (à enrôler) | 'codes'
  // (codes de récupération à noter). La session partielle est un cookie HttpOnly : invisible ici.
  let step = $state('');
  let code = $state('');
  let enrolment = $state(null); // { secret, otpauthUri }, montré une seule fois
  let recoveryCodes = $state([]);
  let pendingAccount = null;
  let mode = $state('login'); // 'login' | 'register'
  let identite = $state('interne'); // 'interne' | 'oidc' (délégation à un fournisseur d'identité)
  let inscription = $state(false); // l'instance ouvre-t-elle l'inscription ?
  let email = $state('');
  let password = $state('');
  let todos = $state([]);
  let title = $state('');
  let error = $state('');

  // Toute réponse 401 ramène au formulaire de connexion (session échue ou révoquée).
  function onFailure(e, fallback) {
    if (e?.status === 401 && account) {
      account = null;
      todos = [];
      error = 'Votre session a expiré. Reconnectez-vous.';
    } else {
      error = e?.message ?? fallback;
    }
  }

  async function load() {
    try {
      const data = await client.listTodos();
      todos = Array.isArray(data?.items) ? data.items : [];
      error = '';
    } catch (e) {
      onFailure(e, 'Erreur de chargement');
    }
  }

  // Retour du fournisseur d'identité en échec : marqueur dans le fragment, jamais de détail.
  const RETOURS = {
    '#connexion-refusee': 'La connexion a été refusée. Réessayez.',
    '#connexion-indisponible': "Le service de connexion est indisponible. Réessayez plus tard.",
  };

  async function start() {
    if (RETOURS[location.hash]) {
      error = RETOURS[location.hash];
      history.replaceState(null, '', location.pathname + location.search);
    }
    try {
      const cfg = await client.authConfig();
      identite = cfg.mode;
      inscription = cfg.registration;
    } catch {
      // configuration illisible : on garde le mode interne, l'API refusera ce qui ne s'applique pas
    }
    try {
      account = await client.me();
      await load();
    } catch (e) {
      account = null; // 401 : personne n'est connecté, on montre le formulaire
      if (e?.status !== 401) error = e?.message ?? 'Erreur de chargement';
    }
    ready = true;
  }

  async function onAuth(ev) {
    ev.preventDefault();
    try {
      if (mode === 'register') await client.register({ email, password });
      const signedIn = await client.login({ email, password });
      password = '';
      error = '';
      pendingAccount = { id: signedIn.id, email: signedIn.email };
      if (signedIn.step === 'mfa') {
        step = 'mfa';
      } else if (signedIn.step === 'enrolement') {
        enrolment = await client.startSecondFactorEnrolment();
        step = 'enrolement';
      } else {
        await enter();
      }
    } catch (e) {
      password = '';
      error = e?.message ?? 'Erreur';
    }
  }

  async function enter() {
    account = pendingAccount;
    pendingAccount = null;
    step = '';
    code = '';
    enrolment = null;
    recoveryCodes = [];
    await load();
  }

  // Toute 401 sur le second facteur : session partielle échue (dix minutes) ou code refusé.
  function onSecondFactorFailure(e) {
    code = '';
    error = e?.message ?? 'Erreur';
  }

  async function onVerify(ev) {
    ev.preventDefault();
    try {
      await client.verifySecondFactor({ code });
      error = '';
      await enter();
    } catch (e) {
      onSecondFactorFailure(e);
    }
  }

  async function onConfirmEnrolment(ev) {
    ev.preventDefault();
    try {
      const result = await client.confirmSecondFactorEnrolment({ code });
      recoveryCodes = Array.isArray(result?.recoveryCodes) ? result.recoveryCodes : [];
      enrolment = null;
      code = '';
      error = '';
      step = 'codes';
    } catch (e) {
      onSecondFactorFailure(e);
    }
  }

  function backToLogin() {
    step = '';
    code = '';
    enrolment = null;
    pendingAccount = null;
    error = '';
  }

  function onDelegated() {
    location.assign(navigations.oidcStart);
  }

  async function onLogout() {
    let finChezLeFournisseur = null;
    try {
      finChezLeFournisseur = (await client.logout())?.endSessionUrl ?? null;
    } catch {
      // déjà déconnecté côté serveur : le résultat est le même pour l'utilisateur
    }
    account = null;
    todos = [];
    error = '';
    step = '';
    // Identité déléguée : fermer aussi la session chez le fournisseur, sinon il reconnecte d'office.
    if (finChezLeFournisseur) location.assign(finChezLeFournisseur);
  }

  function switchMode() {
    mode = mode === 'login' ? 'register' : 'login';
    error = '';
  }

  async function onCreate(ev) {
    ev.preventDefault();
    if (title.trim() === '') return;
    try {
      await client.createTodo({ title });
      title = '';
      await load();
    } catch (e) {
      onFailure(e, 'Erreur');
    }
  }

  async function onToggle(id) {
    try {
      await client.toggleTodo(id);
      await load();
    } catch (e) {
      onFailure(e, 'Erreur');
    }
  }

  async function onDelete(id) {
    try {
      await client.deleteTodo(id);
      await load();
    } catch (e) {
      onFailure(e, 'Erreur');
    }
  }

  onMount(start);
</script>

<section class="todos">
  {#if !ready}
    <p class="empty">Chargement…</p>
  {:else if step === 'mfa'}
    <h1>Code de vérification</h1>
    <form class="auth" onsubmit={onVerify}>
      <label>
        Code à 6 chiffres de votre application, ou un code de récupération
        <input type="text" bind:value={code} autocomplete="one-time-code" inputmode="text"
               maxlength="20" required />
      </label>
      <button type="submit">Vérifier</button>
    </form>
    {#if error}
      <p class="error" role="alert">{error}</p>
    {/if}
    <button type="button" class="switch" onclick={backToLogin}>Revenir à la connexion</button>
  {:else if step === 'enrolement' && enrolment}
    <h1>Activer le second facteur</h1>
    <p class="hint">
      Ajoutez ce compte à votre application d'authentification (clé à saisir, ou lien sur un
      téléphone), puis entrez le code qu'elle affiche. Cette clé ne sera plus montrée.
    </p>
    <p class="secret"><code>{enrolment.secret}</code></p>
    <p><a href={enrolment.otpauthUri}>Ouvrir dans l'application d'authentification</a></p>
    <form class="auth" onsubmit={onConfirmEnrolment}>
      <label>
        Code à 6 chiffres
        <input type="text" bind:value={code} autocomplete="one-time-code" inputmode="numeric"
               maxlength="6" required />
      </label>
      <button type="submit">Activer</button>
    </form>
    {#if error}
      <p class="error" role="alert">{error}</p>
    {/if}
    <button type="button" class="switch" onclick={backToLogin}>Revenir à la connexion</button>
  {:else if step === 'codes'}
    <h1>Codes de récupération</h1>
    <p class="hint">
      Chacun remplace une fois le code de l'application, si vous la perdez. Notez-les en lieu sûr :
      ils ne seront plus montrés.
    </p>
    <ul class="codes">
      {#each recoveryCodes as recovery (recovery)}
        <li><code>{recovery}</code></li>
      {/each}
    </ul>
    <button type="button" onclick={enter}>J'ai noté mes codes</button>
  {:else if !account && identite === 'oidc'}
    <h1>Connexion</h1>
    <p class="hint">La connexion passe par le service d'identité de votre organisation.</p>
    <button type="button" class="primary" onclick={onDelegated}>Se connecter</button>
    {#if error}
      <p class="error" role="alert">{error}</p>
    {/if}
  {:else if !account}
    <h1>{mode === 'login' ? 'Connexion' : 'Créer un compte'}</h1>

    <form class="auth" onsubmit={onAuth}>
      <label>
        Courriel
        <input type="email" bind:value={email} autocomplete="username" required />
      </label>
      <label>
        Mot de passe
        <input
          type="password"
          bind:value={password}
          autocomplete={mode === 'login' ? 'current-password' : 'new-password'}
          minlength={mode === 'login' ? undefined : 12}
          required
        />
      </label>
      {#if mode === 'register'}
        <p class="hint">Douze caractères au moins.</p>
      {/if}
      <button type="submit">{mode === 'login' ? 'Se connecter' : 'Créer le compte'}</button>
    </form>

    {#if error}
      <p class="error" role="alert">{error}</p>
    {/if}

    {#if inscription}
      <button type="button" class="switch" onclick={switchMode}>
        {mode === 'login' ? 'Pas encore de compte ? Créer un compte' : 'Déjà un compte ? Se connecter'}
      </button>
    {/if}
  {:else}
    <header>
      <h1>Mes tâches</h1>
      <p class="who">
        <!-- Rendu comme texte (Svelte échappe par défaut → anti-XSS). -->
        <span>{account.email}</span>
        <button type="button" class="logout" onclick={onLogout}>Se déconnecter</button>
      </p>
    </header>

    <form onsubmit={onCreate}>
      <input
        type="text"
        bind:value={title}
        placeholder="Nouvelle tâche…"
        aria-label="Libellé de la tâche"
      />
      <button type="submit">Ajouter</button>
    </form>

    {#if error}
      <p class="error" role="alert">{error}</p>
    {/if}

    {#if todos.length === 0}
      <p class="empty">Aucune tâche pour l'instant.</p>
    {:else}
      <ul>
        {#each todos as todo (todo.id)}
          <li class:done={todo.done}>
            <label>
              <input type="checkbox" checked={todo.done} onchange={() => onToggle(todo.id)} />
              <!-- Le libellé est rendu comme texte (Svelte échappe par défaut → anti-XSS). -->
              <span>{todo.title}</span>
            </label>
            <button type="button" class="delete" onclick={() => onDelete(todo.id)} aria-label="Supprimer">
              ✕
            </button>
          </li>
        {/each}
      </ul>
    {/if}
  {/if}
</section>

<style>
  /* Mobile d'abord : pleine largeur et cibles tactiles de 44 px ; colonne bornée au-delà. */
  .todos { max-width: 32rem; margin: 1rem auto; padding: 0 1rem; font-family: system-ui, sans-serif; }
  /* Dit explicitement : Chrome 140 a retiré la taille qu'il donnait à un h1 dans une section. */
  h1 { font-size: 1.17em; margin-block: 1em; }
  button, input:not([type='checkbox']) { box-sizing: border-box; min-height: 2.75rem; font-size: 1rem; }
  li label { display: flex; align-items: center; gap: 0.5rem; min-height: 2.75rem; flex: 1; }
  input[type='checkbox'] { width: 1.25rem; height: 1.25rem; margin: 0; }
  .primary { padding: 0.5rem 1rem; }
  header { display: flex; align-items: baseline; justify-content: space-between; gap: 1rem; }
  .who { display: flex; align-items: baseline; gap: 0.75rem; margin: 0; color: #555; font-size: 0.9rem; }
  form { display: flex; gap: 0.5rem; margin-bottom: 1rem; }
  form.auth { flex-direction: column; gap: 0.75rem; }
  form.auth label { display: flex; flex-direction: column; gap: 0.25rem; }
  form.auth input { padding: 0.5rem; }
  form.auth button { align-self: flex-start; padding: 0.5rem 1rem; }
  input[type='text'] { flex: 1; padding: 0.5rem; }
  ul { list-style: none; padding: 0; }
  li { display: flex; align-items: center; justify-content: space-between; padding: 0.4rem 0; border-bottom: 1px solid #eee; }
  li.done span { text-decoration: line-through; color: #999; }
  .delete { background: none; border: none; cursor: pointer; color: #c00; min-width: 2.75rem; }
  .secret code, .codes code { font-size: 1.1em; letter-spacing: 0.05em; word-break: break-all; }
  .codes { columns: 2; padding-left: 1.2em; }
  .logout, .switch { background: none; border: none; padding: 0; cursor: pointer; color: #06c; text-decoration: underline; font: inherit; }
  @media (min-width: 40rem) { .todos { margin-top: 2rem; } }
  .error { color: #c00; }
  .empty, .hint { color: #777; }
  .hint { margin: 0; font-size: 0.85rem; }
</style>
