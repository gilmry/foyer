// Harnais de preuve visuelle du périmètre Todo.
// Rejoue le parcours de référence dans un vrai Chromium : formulaire de connexion (l'API répond
// 401) ; un compte neuf enrôle son second facteur PAR L'UI (écran d'enrôlement, puis codes de
// récupération ; ADR-003) ; puis le compte de démonstration se connecte en deux temps (mot de
// passe, code) et arrive à la liste. Capture #todoSection, et selon le mode : écrit le golden
// (capture) ou compare au golden (compare, gate `visuel`). Les valeurs tirées (clé, codes) sont
// MASQUÉES dans les captures : elles changent à chaque passage.
//
//   VISUAL_MODE=capture  → (ré)écrit les goldens (à faire quand le rendu change intentionnellement)
//   VISUAL_MODE=compare  → compare la capture au golden, échoue si diff > tolérance (défaut)
//
// L'îlot n'a pas d'URL en dur : il consomme le client généré. Le parcours est le MÊME que l'E2E.
import { createHmac } from 'node:crypto';
import { chromium } from 'playwright';
import { PNG } from 'pngjs';
import pixelmatch from 'pixelmatch';
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

const BASE = process.env.VISUAL_BASE_URL ?? 'http://127.0.0.1:8080';
const MODE = process.env.VISUAL_MODE ?? 'compare';
const TOLERANCE = Number(process.env.VISUAL_TOLERANCE ?? '0.005'); // 0,5 % de pixels
const HERE = dirname(new URL(import.meta.url).pathname);
const GOLDEN_DIR = resolve(HERE, 'goldens');
const OUT_DIR = resolve(HERE, 'test-results');

const EMAIL = process.env.VISUAL_EMAIL ?? '';
const PASSWORD = process.env.VISUAL_PASSWORD ?? '';
// Compte de démonstration déjà enrôlé par le harnais : sa clé TOTP et le pas à présenter (le
// suivant du dernier accepté : un pas ne sert qu'une fois).
const TOTP = process.env.VISUAL_TOTP;
const PAS = Number(process.env.VISUAL_PAS);
// Compte neuf, qui enrôle son second facteur dans le navigateur.
const NEW_EMAIL = process.env.VISUAL_NEW_EMAIL;
const NEW_PASSWORD = process.env.VISUAL_NEW_PASSWORD;

/** RFC 6238 : HMAC-SHA-1, 6 chiffres (ce que calcule l'application d'authentification). */
function totp(secretB32, step) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = '';
  for (const ch of secretB32.replace(/=+$/, '')) bits += alphabet.indexOf(ch).toString(2).padStart(5, '0');
  const key = Buffer.from(bits.match(/.{8}/g).map((b) => parseInt(b, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = createHmac('sha1', key).update(counter).digest();
  const offset = mac[mac.length - 1] & 0x0f;
  return String((mac.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, '0');
}
const currentStep = () => Math.floor(Date.now() / 1000 / 30);
const SECRET = '#todoSection code.secret';
const CODES = '#todoSection ul.codes code';
const OTP = '#todoSection input[autocomplete=one-time-code]';

const CASES = [
  { name: 'todo-page', scope: null, file: 'todo-page.png' }, // page entière
  { name: 'todo-island', scope: '#todoSection', file: 'todo-island.png' }, // l'îlot seul
];
const LOGIN_CASE = { name: 'todo-login', scope: '#todoSection', file: 'todo-login.png' }; // formulaire de connexion
// Second facteur : enrôlement et codes de récupération (compte neuf), code (compte enrôlé).
const ENROL_CASE = { name: 'todo-enrolement', scope: '#todoSection', file: 'todo-enrolement.png' };
const CODES_CASE = { name: 'todo-codes-recuperation', scope: '#todoSection', file: 'todo-codes-recuperation.png' };
const CODE_CASE = { name: 'todo-code', scope: '#todoSection', file: 'todo-code.png' };

function ensureDir(p) {
  if (!existsSync(p)) mkdirSync(p, { recursive: true });
}

async function run() {
  ensureDir(GOLDEN_DIR);
  ensureDir(OUT_DIR);

  const browser = await chromium.launch({
    args: ['--no-sandbox', '--disable-dev-shm-usage'],
  });
  const page = await browser.newPage({
    viewport: { width: 1280, height: 900 },
    reducedMotion: 'reduce',
  });

  if (process.env.VISUAL_SCENARIO === 'jeton') {
    await jeton(page);
    await browser.close();
    return;
  }

  let failures = 0;

  // 1. Ouvrir la page sans session : l'API répond 401, l'îlot montre le formulaire de connexion.
  await page.goto(`${BASE}/`, { waitUntil: 'networkidle' });
  await page.waitForSelector('#todoSection form.auth input[type=email]', { timeout: 15_000 });
  failures += await check(page, LOGIN_CASE);
  if (!TOTP || !Number.isInteger(PAS) || !NEW_EMAIL || !NEW_PASSWORD) {
    throw new Error('VISUAL_TOTP, VISUAL_PAS, VISUAL_NEW_EMAIL et VISUAL_NEW_PASSWORD sont requis (voir harness/run-visual.sh)');
  }
  // 2. Compte neuf : mot de passe, puis enrôlement du second facteur (clé lue à l'écran).
  await page.fill('#todoSection form.auth input[type=email]', NEW_EMAIL);
  await page.fill('#todoSection form.auth input[type=password]', NEW_PASSWORD);
  await page.click('#todoSection form.auth button[type=submit]');
  await page.waitForSelector(SECRET, { state: 'attached', timeout: 15_000 });
  failures += await check(page, ENROL_CASE);
  const secret = (await page.locator(SECRET).innerText()).trim();
  await page.fill(OTP, totp(secret, currentStep()));
  await page.click('#todoSection form.auth button[type=submit]');
  await page.waitForSelector(CODES, { state: 'attached', timeout: 15_000 });
  failures += await check(page, CODES_CASE);
  await page.locator('#todoSection button', { hasText: "J'ai noté mes codes" }).click();
  await page.click('#todoSection button.logout');
  await page.waitForSelector('#todoSection form.auth input[type=email]', { timeout: 15_000 });
  // 3. Compte de démonstration : mot de passe, puis code (interaction réelle : cookie de session,
  //    en-tête Origin du navigateur).
  await page.fill('#todoSection form.auth input[type=email]', EMAIL);
  await page.fill('#todoSection form.auth input[type=password]', PASSWORD);
  await page.click('#todoSection form.auth button[type=submit]');
  await page.waitForSelector(OTP, { state: 'attached', timeout: 15_000 });
  failures += await check(page, CODE_CASE);
  while (PAS > currentStep() + 1) await page.waitForTimeout(1000); // le pas doit entrer dans la fenêtre
  await page.fill(OTP, totp(TOTP, PAS));
  await page.click('#todoSection form.auth button[type=submit]');
  // 3 bis. Attendre que le parcours ait peuplé la liste (au moins une tâche seedée).
  await page.waitForSelector('#todoSection li', { state: 'attached', timeout: 15_000 });
  // 4. Basculer la première tâche via l'UI (interaction réelle, pas l'API).
  await page.locator('#todoSection li input[type=checkbox]').first().check();
  await page.waitForTimeout(300); // laisse le re-render se stabiliser
  // 5. Retirer le focus (l'anneau de focus bleu est une source de bruit inter-runs).
  await page.evaluate(() => document.activeElement instanceof HTMLElement && document.activeElement.blur());
  await page.waitForTimeout(100);

  for (const c of CASES) failures += await check(page, c);

  // 6. Se déconnecter par l'UI : retour au formulaire, et l'API refuse de nouveau.
  await page.click('#todoSection button.logout');
  await page.waitForSelector('#todoSection form.auth', { timeout: 15_000 });
  const apres = await page.evaluate(() => fetch('api/todos').then((r) => r.status));
  if (apres !== 401) {
    console.error(`  ✗ déconnexion : GET api/todos attendu 401, obtenu ${apres}`);
    failures++;
  } else {
    console.log('  ✓ déconnexion : formulaire de retour, API refusée (401)');
  }

  await browser.close();
  console.log('');
  console.log(`visuel: ${failures === 0 ? '🟢' : '🔴'} (mode ${MODE})`);
  process.exit(failures === 0 ? 0 : 1);
}

/**
 * Adaptateur vanilla : pas de session. L'îlot montre un champ de jeton ; on y colle un jeton
 * porteur, la liste apparaît, on bascule une tâche, puis « Se déconnecter » oublie le jeton.
 * Parcours fonctionnel, sans golden.
 */
async function jeton(page) {
  await page.goto(`${BASE}/`, { waitUntil: 'networkidle' });
  await page.waitForSelector('#todoSection form.auth input[type=password]', { timeout: 15_000 });
  const champs = await page.locator('#todoSection form.auth input').count();
  await page.fill('#todoSection form.auth input[type=password]', process.env.VISUAL_TOKEN ?? '');
  await page.click('#todoSection form.auth button[type=submit]');
  await page.waitForSelector('#todoSection li', { state: 'attached', timeout: 15_000 });
  const avant = await page.locator('#todoSection li.done').count();
  await page.locator('#todoSection li:not(.done) input[type=checkbox]').first().check();
  // (Pas de waitForFunction : la politique de sécurité du contenu de la page interdit eval.)
  await page.locator('#todoSection li.done').nth(avant).waitFor({ state: 'attached', timeout: 15_000 });
  await page.click('#todoSection button.logout');
  await page.waitForSelector('#todoSection form.auth', { timeout: 15_000 });
  const ok = champs === 1;
  console.log(`  ${ok ? '✓' : '✗'} adaptateur vanilla : champ de jeton seul (${champs} champ), liste affichée, tâche basculée, jeton oublié`);
  console.log('');
  console.log(`visuel (îlot sur l'adaptateur vanilla, jeton porteur): ${ok ? '🟢' : '🔴'}`);
  process.exit(ok ? 0 : 1);
}

/** Capture un cas et l'écrit (capture) ou le compare au golden. Rend le nombre d'échecs (0 ou 1). */
async function check(page, c) {
  await page.evaluate(() => document.activeElement instanceof HTMLElement && document.activeElement.blur());
  let failures = 0;
  {
    const target = c.scope ? page.locator(c.scope) : page;
    const shotPath = resolve(OUT_DIR, c.file);
    const mask = [page.locator(SECRET), page.locator(CODES)];
    await target.screenshot({ path: shotPath, animations: 'disabled', caret: 'hide', mask, maskColor: '#888888' });
    const shot = PNG.sync.read(readFileSync(shotPath));

    const goldenPath = resolve(GOLDEN_DIR, c.file);
    if (MODE === 'capture' || !existsSync(goldenPath)) {
      writeFileSync(goldenPath, PNG.sync.write(shot));
      console.log(`  ⬇ golden écrit : ${c.file} (${shot.width}×${shot.height})`);
      return 0;
    }

    const golden = PNG.sync.read(readFileSync(goldenPath));
    if (golden.width !== shot.width || golden.height !== shot.height) {
      console.error(`  ✗ ${c.name} : dimensions différentes (golden ${golden.width}×${golden.height} vs ${shot.width}×${shot.height})`);
      return 1;
    }
    const diff = new PNG({ width: shot.width, height: shot.height });
    const changed = pixelmatch(golden.data, shot.data, diff.data, shot.width, shot.height, { threshold: 0.1 });
    const ratio = changed / (shot.width * shot.height);
    if (ratio > TOLERANCE) {
      writeFileSync(resolve(OUT_DIR, `${c.name}.diff.png`), PNG.sync.write(diff));
      console.error(`  ✗ ${c.name} : ${(ratio * 100).toFixed(3)} % de pixels changés (> ${(TOLERANCE * 100).toFixed(1)} %)`);
      failures++;
    } else {
      console.log(`  ✓ ${c.name} : ${(ratio * 100).toFixed(3)} % (≤ ${(TOLERANCE * 100).toFixed(1)} %)`);
    }
  }
  return failures;
}

run().catch((e) => {
  console.error(e);
  process.exit(1);
});
