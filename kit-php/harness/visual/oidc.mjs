// Parcours de l'écran de connexion déléguée (ADR-005 du kit php), dans un vrai Chromium, joué par le gate
// `oidc` (harness/e2e-oidc.sh) contre le Keycloak de dev : l'îlot lit le mode d'identité
// (authConfig) et montre le seul bouton « Se connecter », sans champ de mot de passe ni lien
// d'inscription ; le bouton mène au fournisseur (navigation `oidcStart` du client généré), le
// retour ouvre la session ; un retour en échec montre un message sans détail ; la déconnexion
// ferme aussi la session chez le fournisseur. Captures (doc vivante) dans OIDC_CAPTURES.
//
//   OIDC_BASE_URL, OIDC_ISSUER, OIDC_USER, OIDC_PASSWORD, OIDC_EMAIL, OIDC_CAPTURES
import { chromium } from 'playwright';
import { mkdirSync } from 'node:fs';

const BASE = process.env.OIDC_BASE_URL;
const ISSUER = process.env.OIDC_ISSUER;
const CAPTURES = process.env.OIDC_CAPTURES;
const echecs = [];
const ok = (m) => console.log(`  ✓ ${m}`);
const ko = (m) => { console.log(`  ✗ ${m}`); echecs.push(m); };
const verifier = (m, cond) => (cond ? ok(m) : ko(m));

mkdirSync(CAPTURES, { recursive: true });
const browser = await chromium.launch({ args: ['--no-sandbox', '--disable-dev-shm-usage'] });
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, reducedMotion: 'reduce' });
  const csp = [];
  page.on('console', (m) => {
    if (m.type() === 'error' && /Content Security Policy/i.test(m.text())) csp.push(m.text());
  });

  // 1. Écran de connexion déléguée : un bouton, ni mot de passe ni inscription.
  await page.goto(`${BASE}/`, { waitUntil: 'networkidle' });
  const bouton = page.locator('#todoSection button', { hasText: 'Se connecter' });
  await bouton.waitFor({ timeout: 15_000 });
  verifier("écran délégué : le fournisseur d'identité est annoncé",
    await page.locator('#todoSection', { hasText: "fournisseur d'identité" }).isVisible());
  verifier('écran délégué : aucun champ de mot de passe', (await page.locator('input[type=password]').count()) === 0);
  verifier("écran délégué : aucun lien d'inscription", (await page.locator('#todoSection button', { hasText: 'Créer un compte' }).count()) === 0);
  await page.screenshot({ path: `${CAPTURES}/1-connexion-deleguee.png` });

  // 2. Le bouton mène au fournisseur ; on s'y connecte ; le retour ouvre la session locale.
  await Promise.all([page.waitForURL((u) => u.href.startsWith(ISSUER), { timeout: 20_000 }), bouton.click()]);
  ok('« Se connecter » mène au fournisseur');
  await page.fill('#username', process.env.OIDC_USER);
  await page.fill('#password', process.env.OIDC_PASSWORD);
  await Promise.all([page.waitForURL((u) => u.href.startsWith(BASE), { timeout: 20_000 }), page.click('#kc-login')]);
  // Le titre de l'îlot est là dès le chargement : on attend la ligne de session (courriel du compte).
  const session = page.locator('#todoSection .session', { hasText: process.env.OIDC_EMAIL });
  verifier('retour du fournisseur : session ouverte, liste affichée',
    await session.waitFor({ timeout: 15_000 }).then(() => true, () => false));
  await page.getByLabel('Libellé de la tâche').fill('depuis le navigateur');
  await page.keyboard.press('Enter');
  await page.locator('#todoSection li', { hasText: 'depuis le navigateur' }).waitFor({ timeout: 10_000 });
  ok('la session déléguée écrit un todo depuis l\'îlot');
  await page.screenshot({ path: `${CAPTURES}/2-session-deleguee.png` });

  // 3. Déconnexion : la session locale tombe, puis celle du fournisseur (endSessionUrl).
  await Promise.all([
    page.waitForURL((u) => u.href.startsWith(ISSUER), { timeout: 20_000 }),
    page.locator('#todoSection button', { hasText: /déconnecter/i }).click(),
  ]);
  ok('la déconnexion mène à la fin de session du fournisseur');
  const me = await page.request.get(`${BASE}/api/me`);
  verifier('après déconnexion, la session locale est refusée (401)', me.status() === 401);

  // 4. Retour en échec : message sans détail, fragment effacé.
  await page.goto(`${BASE}/#connexion-indisponible`, { waitUntil: 'networkidle' });
  const alerte = page.locator('#todoSection [role=alert]');
  await alerte.waitFor({ timeout: 10_000 });
  verifier('retour en échec : « service de connexion indisponible »', /indisponible/.test(await alerte.innerText()));
  verifier('retour en échec : le fragment est effacé', !page.url().includes('#'));
  await page.screenshot({ path: `${CAPTURES}/3-connexion-indisponible.png` });
  verifier('aucune violation de la politique de sécurité du contenu', csp.length === 0);
} catch (e) {
  ko(`parcours interrompu : ${e?.message?.split('\n')[0]}`);
} finally {
  await browser.close();
}
process.exit(echecs.length === 0 ? 0 : 1);
