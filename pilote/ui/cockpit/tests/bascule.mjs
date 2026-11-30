// Gate cockpit-bascule-pilote, partie navigateur (tests/e2e-cockpit.sh). Deux instances tournent,
// sur deux produits ; un clic dans la liste charge le terminal du bon produit, et un bouton de
// commande écrit dans le terminal affiché, pas dans l'autre. Joué dans l'image du gate visuel.
import { chromium } from 'playwright';

const base = process.env.UI_BASE_URL;
const echec = (m) => { console.error(`cockpit-bascule-pilote: 🔴 ${m}`); process.exit(1); };
const navigateur = await chromium.launch();
try {
  const contexte = await navigateur.newContext({ httpCredentials: { username: process.env.UI_USER, password: process.env.UI_PASS } });
  const page = await contexte.newPage();
  const alertes = [];
  page.on('dialog', async (d) => { alertes.push(d.message()); await d.dismiss(); });
  await page.goto(`${base}/`, { waitUntil: 'domcontentloaded' });

  const ecran = () => page.evaluate(() => {
    const t = document.getElementById('cadre-terminal')?.contentWindow?.term;
    if (!t) return '';
    const b = t.buffer.active; const out = [];
    for (let i = 0; i < b.length; i++) out.push(b.getLine(i)?.translateToString(true) ?? '');
    return out.join('\n');
  });
  const attendreEcran = async (motif, quoi) => {
    for (let i = 0; i < 60; i++) { if (motif.test(await ecran())) return; await page.waitForTimeout(500); }
    echec(`${quoi} (écran : ${(await ecran()).slice(-300)})`);
  };

  // Portefeuille : la vue par défaut, une ligne par produit ; un clic descend au pilote du produit.
  await page.waitForSelector('#lignes-portefeuille tr[data-produit="essai-b"]', { timeout: 30000 })
    .catch(() => echec('le portefeuille ne montre pas essai-b'));
  const lignes = await page.$$eval('#lignes-portefeuille tr', (trs) => trs.map((t) => t.dataset.produit));
  if (lignes.join(',') !== 'essai-a,essai-b') echec(`portefeuille : lignes inattendues (${lignes})`);
  const alertesB = await page.textContent('#lignes-portefeuille tr[data-produit="essai-b"]');
  if (!/porte bloquée/.test(alertesB) || !/rôle d’astreinte non tenu/.test(alertesB)) echec(`portefeuille : alertes d'essai-b absentes (${alertesB})`);
  if (!/kit-php : 1 correctif\(s\), 1 évolution\(s\) à reprendre/.test(alertesB) || !/correctif de sécurité du kit non repris/.test(alertesB))
    echec(`portefeuille : le kit d'essai-b n'est pas montré (${alertesB})`);
  if (/IGNORE-LA-TABLE/.test(await page.textContent('body'))) echec('le texte libre d\'un registre est affiché');
  await page.click('#lignes-portefeuille tr[data-produit="essai-b"]');
  if (!(await page.isHidden('#portefeuille'))) echec('le clic sur une ligne ne quitte pas le portefeuille');
  await page.waitForFunction(() => document.getElementById('cadre-terminal')?.getAttribute('src') === '/pilotes/essai-b/terminal/', null, { timeout: 10000 })
    .catch(() => echec('le clic sur la ligne d\'essai-b ne charge pas son terminal'));
  await page.click('#vue-portefeuille');
  if (await page.isHidden('#portefeuille')) echec('retour au portefeuille impossible');
  console.log('  ✓ portefeuille : une ligne par produit, ses alertes, un clic descend au pilote');

  for (const produit of ['essai-a', 'essai-b']) {
    await page.waitForSelector(`#pilotes [data-produit="${produit}"] .etat[data-etat="au-travail"]`, { timeout: 30000 })
      .catch(() => echec(`${produit} n'est pas « au travail » dans la liste`));
    await page.click(`#pilotes [data-produit="${produit}"]`);
    const src = await page.getAttribute('#cadre-terminal', 'src');
    if (src !== `/pilotes/${produit}/terminal/`) echec(`le cadre ne charge pas le terminal de ${produit} (« ${src} »)`);
    await attendreEcran(new RegExp(`Produit : ${produit}\\.`), `le terminal affiché n'est pas celui de ${produit}`);
    console.log(`  ✓ clic sur ${produit} : son terminal, sa consigne`);
  }
  // Le bouton écrit dans le terminal affiché (essai-b), soumis au shell de cette instance.
  await page.waitForTimeout(800);
  await page.click('#detail [data-commande="foyer-status"]');
  await attendreEcran(/foyer-status: No such file or directory/, 'la commande n\'a pas été soumise au terminal affiché');
  await page.click('#pilotes [data-produit="essai-a"]');
  await attendreEcran(/Produit : essai-a\./, 'retour sur essai-a impossible');
  if (/foyer-status: No such file/.test(await ecran())) echec('la commande est arrivée dans le terminal d\'essai-a');
  if (alertes.length) echec('un script venu de l\'API s\'est exécuté');
  console.log('  ✓ bouton : la commande va au terminal affiché, et à lui seul');
} finally {
  await navigateur.close();
}
