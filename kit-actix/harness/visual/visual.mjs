// Harnais de preuve visuelle du périmètre Todo.
// Rejoue le parcours de référence dans un vrai Chromium : formulaire de connexion (l'API répond
// 401 sans session) ; un compte neuf enrôle son second facteur (écran d'enrôlement, puis codes de
// récupération ; ADR-009) ; puis le compte de démonstration se connecte en deux temps (mot de
// passe, code) et arrive à la liste. Capture #todoSection, et selon le mode : écrit le golden
// (capture) ou compare au golden (compare, gate `visuel`). Les valeurs tirées (clé, codes) sont
// MASQUÉES dans les captures : elles changent à chaque passage.
//
//   VISUAL_MODE=capture  → (ré)écrit les goldens (à faire quand le rendu change intentionnellement)
//   VISUAL_MODE=compare  → compare la capture au golden, échoue si diff > tolérance (défaut)
//
// L'îlot n'a pas d'URL en dur : il consomme le client généré. Le parcours est le MÊME que l'E2E.
import { chromium } from 'playwright';
import { PNG } from 'pngjs';
import pixelmatch from 'pixelmatch';
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { createHmac } from 'node:crypto';

const BASE = process.env.VISUAL_BASE_URL ?? 'http://127.0.0.1:8080';
const MODE = process.env.VISUAL_MODE ?? 'compare';
const TOLERANCE = Number(process.env.VISUAL_TOLERANCE ?? '0.005'); // 0,5 % de pixels
const HERE = dirname(new URL(import.meta.url).pathname);
const GOLDEN_DIR = resolve(HERE, 'goldens');
const OUT_DIR = resolve(HERE, 'test-results');

const EMAIL = process.env.VISUAL_EMAIL;
const PASSWORD = process.env.VISUAL_PASSWORD;
// Compte de démonstration déjà enrôlé par le harnais : sa clé TOTP et le pas à présenter (le
// suivant du dernier accepté : un pas ne sert qu'une fois).
const TOTP = process.env.VISUAL_TOTP;
const PAS = Number(process.env.VISUAL_PAS);
// Compte neuf, qui enrôle son second facteur dans le navigateur.
const NEW_EMAIL = process.env.VISUAL_NEW_EMAIL;
const NEW_PASSWORD = process.env.VISUAL_NEW_PASSWORD;

/** RFC 6238 : HMAC-SHA-1, 6 chiffres. */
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
// Second facteur : enrôlement et codes de récupération (compte neuf), code (compte enrôlé).
const ENROL_CASES = [{ name: 'todo-enrolement', scope: '#todoSection', file: 'todo-enrolement.png' }];
const CODES_CASES = [{ name: 'todo-codes-recuperation', scope: '#todoSection', file: 'todo-codes-recuperation.png' }];
const CODE_CASES = [{ name: 'todo-code', scope: '#todoSection', file: 'todo-code.png' }];

// Écran de connexion, capturé AVANT de se connecter.
const LOGIN_CASES = [
  { name: 'todo-connexion', scope: '#todoSection', file: 'todo-connexion.png' },
];
// Liste, capturée une fois connecté.
const CASES = [
  { name: 'todo-page', scope: null, file: 'todo-page.png' }, // page entière
  { name: 'todo-island', scope: '#todoSection', file: 'todo-island.png' }, // l'îlot seul
];

function ensureDir(p) {
  if (!existsSync(p)) mkdirSync(p, { recursive: true });
}

async function defocus(page) {
  // Retirer le focus (l'anneau de focus bleu est une source de bruit inter-runs).
  await page.evaluate(() => document.activeElement instanceof HTMLElement && document.activeElement.blur());
  await page.waitForTimeout(100);
}

/** Capture chaque cas et l'écrit (capture) ou le compare au golden ; rend le nombre d'échecs. */
async function check(page, cases) {
  let failures = 0;
  for (const c of cases) {
    const target = c.scope ? page.locator(c.scope) : page;
    const shotPath = resolve(OUT_DIR, c.file);
    const mask = [page.locator('#todoSection .secret code'), page.locator('#todoSection .codes code')];
    await target.screenshot({ path: shotPath, animations: 'disabled', caret: 'hide', mask, maskColor: '#888888' });
    const shot = PNG.sync.read(readFileSync(shotPath));

    const goldenPath = resolve(GOLDEN_DIR, c.file);
    if (MODE === 'capture' || !existsSync(goldenPath)) {
      writeFileSync(goldenPath, PNG.sync.write(shot));
      console.log(`  ⬇ golden écrit : ${c.file} (${shot.width}×${shot.height})`);
      continue;
    }

    const golden = PNG.sync.read(readFileSync(goldenPath));
    if (golden.width !== shot.width || golden.height !== shot.height) {
      console.error(`  ✗ ${c.name} : dimensions différentes (golden ${golden.width}×${golden.height} vs ${shot.width}×${shot.height})`);
      failures++;
      continue;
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

async function run() {
  if (!EMAIL || !PASSWORD || !TOTP || !Number.isInteger(PAS) || !NEW_EMAIL || !NEW_PASSWORD) {
    throw new Error('VISUAL_EMAIL, VISUAL_PASSWORD, VISUAL_TOTP, VISUAL_PAS, VISUAL_NEW_EMAIL et VISUAL_NEW_PASSWORD sont requis (voir harness/run-visual.sh)');
  }
  ensureDir(GOLDEN_DIR);
  ensureDir(OUT_DIR);

  const browser = await chromium.launch({
    args: ['--no-sandbox', '--disable-dev-shm-usage'],
  });
  const page = await browser.newPage({
    viewport: { width: 1280, height: 900 },
    reducedMotion: 'reduce',
  });
  // Une violation de la politique de sécurité du contenu (CSP) casserait l'îlot sans bruit : on l'écoute.
  const cspViolations = [];
  page.on('console', (m) => {
    if (m.type() === 'error' && /Content Security Policy/i.test(m.text())) cspViolations.push(m.text());
  });

  // 1. Ouvrir la page : sans session, l'API répond 401 et l'îlot montre le formulaire de connexion.
  await page.goto(`${BASE}/`, { waitUntil: 'networkidle' });
  await page.waitForSelector('#todoSection form.auth', { state: 'attached', timeout: 15_000 });
  await defocus(page);
  let failures = await check(page, LOGIN_CASES);

  // 2. Compte neuf : mot de passe, puis enrôlement du second facteur (clé lue à l'écran).
  await page.locator('#todoSection input[type=email]').fill(NEW_EMAIL);
  await page.locator('#todoSection input[type=password]').fill(NEW_PASSWORD);
  await page.locator('#todoSection form.auth button[type=submit]').click();
  await page.waitForSelector('#todoSection .secret code', { state: 'attached', timeout: 15_000 });
  await defocus(page);
  failures += await check(page, ENROL_CASES);
  const secret = (await page.locator('#todoSection .secret code').innerText()).replace(/\s+/g, '');
  await page.locator('#todoSection input[autocomplete=one-time-code]').fill(totp(secret, currentStep()));
  await page.locator('#todoSection form.auth button[type=submit]').click();
  await page.waitForSelector('#todoSection .codes code', { state: 'attached', timeout: 15_000 });
  await defocus(page);
  failures += await check(page, CODES_CASES);
  await page.locator('#todoSection button', { hasText: "J'ai noté mes codes" }).click();
  await page.locator('#todoSection button.logout').click();
  await page.waitForSelector('#todoSection input[type=email]', { state: 'attached', timeout: 15_000 });

  // 3. Compte de démonstration : mot de passe, puis code (le cookie de session est posé par l'API).
  await page.locator('#todoSection input[type=email]').fill(EMAIL);
  await page.locator('#todoSection input[type=password]').fill(PASSWORD);
  await page.locator('#todoSection form.auth button[type=submit]').click();
  await page.waitForSelector('#todoSection input[autocomplete=one-time-code]', { state: 'attached', timeout: 15_000 });
  await defocus(page);
  failures += await check(page, CODE_CASES);
  while (PAS > currentStep() + 1) await page.waitForTimeout(1000); // le pas doit entrer dans la fenêtre
  await page.locator('#todoSection input[autocomplete=one-time-code]').fill(totp(TOTP, PAS));
  await page.locator('#todoSection form.auth button[type=submit]').click();
  // 4. Attendre que la liste seedée soit là : l'îlot l'a chargée via le client généré.
  await page.waitForSelector('#todoSection li', { state: 'attached', timeout: 15_000 });
  // 5. Basculer la première tâche via l'UI (interaction réelle, pas l'API).
  await page.locator('#todoSection li input[type=checkbox]').first().check();
  await page.waitForTimeout(300); // laisse le re-render se stabiliser
  await defocus(page);
  failures += await check(page, CASES);

  if (cspViolations.length) {
    console.error(`  ✗ ${cspViolations.length} violation(s) de la politique de sécurité du contenu : ${cspViolations[0]}`);
    failures++;
  } else {
    console.log('  ✓ aucune violation de la politique de sécurité du contenu');
  }

  await browser.close();
  console.log('');
  console.log(`visuel: ${failures === 0 ? '🟢' : '🔴'} (mode ${MODE})`);
  process.exit(failures === 0 ? 0 : 1);
}

run().catch((e) => {
  console.error(e);
  process.exit(1);
});
