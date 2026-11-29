// Gate ui-foyer, partie navigateur (harness/e2e-ui-foyer.sh) : la page de pilotage affiche l'état
// du pilote en texte, et un bouton de commande écrit la commande dans le terminal de l'agent,
// Entrée comprise. Joué dans l'image du gate visuel (Chromium de Playwright), contre un atelier
// dont l'agent est un shell (AGENT_HARNAIS=shell) : la commande /foyer-status y échoue, ce qui
// prouve qu'elle a été soumise au pty.
import { chromium } from 'playwright';

const base = process.env.UI_BASE_URL;
const utilisateur = process.env.UI_USER;
const motDePasse = process.env.UI_PASS;
const attenduRole = process.env.UI_ROLE_ATTENDU;
const echec = (m) => { console.error(`ui-foyer: 🔴 ${m}`); process.exit(1); };

const navigateur = await chromium.launch();
try {
  const contexte = await navigateur.newContext({ httpCredentials: { username: utilisateur, password: motDePasse } });
  const page = await contexte.newPage();
  const alertes = [];
  page.on('dialog', async (d) => { alertes.push(d.message()); await d.dismiss(); });
  await page.goto(`${base}/`, { waitUntil: 'domcontentloaded' });

  // 1. L'état du pilote, en texte.
  await page.waitForFunction((r) => document.getElementById('pilote-role')?.textContent === r, attenduRole, { timeout: 30000 })
    .catch(() => echec(`le rôle affiché n'est pas « ${attenduRole} »`));
  const gates = await page.textContent('#pilote-gates');
  if (!/rouge/.test(gates ?? '')) echec(`le gate rouge n'est pas affiché (« ${gates} »)`);
  if (await page.locator('#pilote img').count()) echec('une balise venue du journal a été rendue dans la page');
  if (alertes.length) echec('un script venu du journal s\'est exécuté');
  console.log('  ✓ page : rôle, gates (rouge en tête), aucune balise du journal rendue');

  // 2. Le bouton écrit la commande dans le terminal, et l'envoie.
  await page.waitForFunction(() => {
    const t = document.getElementById('cadre-terminal')?.contentWindow?.term;
    return t && typeof t.input === 'function';
  }, null, { timeout: 30000 }).catch(() => echec('le terminal n\'expose pas window.term'));
  await page.waitForTimeout(1500);   // le shell affiche son invite
  await page.click('#pilote [data-commande="foyer-status"]');
  const lignes = () => page.evaluate(() => {
    const t = document.getElementById('cadre-terminal').contentWindow.term;
    const b = t.buffer.active; const out = [];
    for (let i = 0; i < b.length; i++) out.push(b.getLine(i)?.translateToString(true) ?? '');
    return out.join('\n');
  });
  let ecran = '';
  for (let i = 0; i < 30; i++) {
    ecran = await lignes();
    if (/foyer-status: No such file or directory/.test(ecran)) break;
    await page.waitForTimeout(500);
  }
  if (!/\/foyer-status/.test(ecran)) echec('la commande n\'a pas été écrite dans le terminal');
  if (!/foyer-status: No such file or directory/.test(ecran)) echec('la commande a été écrite mais pas soumise (Entrée)');
  console.log('  ✓ bouton : /foyer-status écrit dans le terminal et soumis au shell');
} finally {
  await navigateur.close();
}
