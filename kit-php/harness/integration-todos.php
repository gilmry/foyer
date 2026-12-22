<?php

declare(strict_types=1);

/**
 * Gate `integration` — contre une base réelle (MySQL 8 du harnais, ou la MariaDB de la répétition
 * de déploiement), avec le LOGIN APPLICATIF SANS PRIVILÈGE :
 *
 *  1. le login courant n'a aucun privilège global (sinon le gate échoue : un superutilisateur
 *     masquerait ce que l'application doit à ses droits) ;
 *  2. l'outil de migration : applique, ne rejoue rien, annule, refuse une migration modifiée ;
 *  3. les DEUX adaptateurs de persistance (CQRS SQL pur ET Doctrine ORM), par les cas d'usage :
 *     parcours de référence, puis cloisonnement par propriétaire ;
 *  4. comptes et jetons : seuls des hachages en base ; le hacheur du kit et celui de Symfony
 *     (`auto`) se vérifient l'un l'autre ;
 *  5. la seconde barrière (ADR-004, SEC-K39) : le catalogue de la base migrée (vues DEFINER,
 *     CASCADED CHECK OPTION, liées à CONNECTION_ID()) et des requêtes SANS filtre par le login de
 *     l'application. Avec deux comptes (`db_migrations`), les migrations passent par le compte des
 *     migrations et le login de l'application ne doit avoir aucun droit sur les tables privées.
 */
require __DIR__ . '/../src/bootstrap.php';
$vendor = __DIR__ . '/../vendor/autoload.php';
if (is_file($vendor)) {
    require_once $vendor;
}

use Symfony\Component\PasswordHasher\Hasher\PasswordHasherFactory;
use TodoApp\Adapter\Account\FixedCurrentUser;
use TodoApp\Adapter\Account\NativePasswordHasher;
use TodoApp\Http\ApiPlatform\Security\AccountUserProvider;
use TodoApp\Http\ApiPlatform\Security\KitPasswordHasher;
use TodoApp\Http\ApiPlatform\Security\SecurityUser;
use TodoApp\Adapter\Account\PdoAccessTokenRepository;
use TodoApp\Adapter\Account\PdoSessionRepository;
use TodoApp\Adapter\Account\PdoAccountRepository;
use TodoApp\Adapter\Account\RandomTokenGenerator;
use TodoApp\Adapter\Migration\Cloisonnement;
use TodoApp\Adapter\Migration\Migrator;
use TodoApp\Adapter\Todo\BarriereDeLigne;
use TodoApp\Adapter\Todo\CqrsTodoRepository;
use TodoApp\Adapter\Todo\Doctrine\EntityManagerFactory;
use TodoApp\Adapter\Todo\DoctrineTodoRepository;
use TodoApp\Adapter\Todo\RealClock;
use TodoApp\Adapter\Todo\UuidGenerator;
use TodoApp\Application\Account\FermerSession;
use TodoApp\Application\Account\IssueAccessToken;
use TodoApp\Application\Account\OuvrirSession;
use TodoApp\Application\Account\ResoudreSession;
use TodoApp\Application\Account\RegisterAccount;
use TodoApp\Application\Account\RevoquerAcces;
use TodoApp\Application\Account\ResolveAccessToken;
use TodoApp\Application\Account\RevokeAccessToken;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Application\Identity\ConnecterIdentiteDeleguee;
use TodoApp\Adapter\Identity\OidcClient;
use TodoApp\Domain\Identity\ExternalIdentity;
use TodoApp\Domain\Identity\IdentiteDelegueeRefuseeException;
use Firebase\JWT\JWT;
use TodoApp\Application\Todo\CreateTodo;
use TodoApp\Application\Todo\DeleteTodo;
use TodoApp\Application\Todo\GetTodo;
use TodoApp\Application\Todo\ListTodos;
use TodoApp\Application\Todo\ToggleTodo;
use TodoApp\Config;
use TodoApp\Database;
use TodoApp\Domain\Account\AuthenticationRequiredException;
use TodoApp\Domain\Account\EmailAlreadyUsedException;
use TodoApp\Domain\Todo\OwnershipViolationException;
use TodoApp\Domain\Todo\TodoNotFoundException;
use TodoApp\Domain\Todo\TodoRepository;

$config = Config::load();
$migrations = __DIR__ . '/../database/migrations/pending';

$assertions = 0;
$failures = 0;
function check(string $label, bool $cond): void
{
    global $assertions, $failures;
    $assertions++;
    if ($cond) {
        fwrite(STDOUT, "  ✓ $label\n");
    } else {
        $failures++;
        fwrite(STDOUT, "  ✗ $label\n");
    }
}

/** Vrai si l'appel lève une exception de la classe attendue. */
function throws(string $class, callable $fn): bool
{
    try {
        $fn();
    } catch (Throwable $e) {
        return $e instanceof $class;
    }

    return false;
}

function drop_all(PDO $db): void
{
    $db->exec('SET FOREIGN_KEY_CHECKS = 0');
    foreach ($db->query('SHOW FULL TABLES')->fetchAll(PDO::FETCH_NUM) as [$table, $type]) {
        $db->exec(($type === 'VIEW' ? 'DROP VIEW `' : 'DROP TABLE `') . str_replace('`', '``', (string) $table) . '`');
    }
    $db->exec('SET FOREIGN_KEY_CHECKS = 1');
}

// Deux comptes (ADR-004) : le compte des migrations migre et inspecte ; sinon, un seul compte.
// À deux comptes, le login de l'application n'a de droits que ceux que les migrations lui
// accordent : sans eux, il ne pourrait même pas ouvrir la base. On migre donc d'abord.
$deux = Database::deuxComptes($config);
$mig = Database::connectMigrations($config);
if ($deux) {
    drop_all($mig);
    (new Migrator($mig, $migrations))->up();
    Cloisonnement::accorder($mig, (string) $config['db']['username'], (string) $config['db_migrations']['app_host']);
}
$db = Database::connect($config);

// ---------------------------------------------------------------------------------------------
fwrite(STDOUT, "\n[login sans privilège]\n");
$version = (string) $db->query('SELECT VERSION()')->fetchColumn();
$user = (string) $db->query('SELECT CURRENT_USER()')->fetchColumn();
fwrite(STDOUT, "  · serveur : $version ; login : " . preg_replace('/@.*/', '', $user) . "\n");
$grants = $db->query('SHOW GRANTS FOR CURRENT_USER()')->fetchAll(PDO::FETCH_COLUMN);
$global = array_filter($grants, static fn ($g): bool => (bool) preg_match('/\bON \*\.\* /i', (string) $g) && !preg_match('/^GRANT USAGE ON \*\.\* /i', (string) $g));
check('SEC-K26 le login courant n\'a aucun privilège global (seulement USAGE sur *.*)', $global === []);
check('le login courant n\'a pas GRANT OPTION', array_filter($grants, static fn ($g): bool => stripos((string) $g, 'WITH GRANT OPTION') !== false) === []);
check('le login courant n\'est pas root', !str_starts_with(strtolower($user), 'root@'));
check('le login courant ne peut pas créer d\'utilisateur', throws(PDOException::class, static fn () => $db->exec("CREATE USER 'kit_intrus'@'localhost'")));
fwrite(STDOUT, '  · seconde barrière : ' . ($deux ? 'deux comptes (migrations / application)' : 'un compte (celui de l\'application migre aussi)') . "\n");
if ($deux) {
    check('SEC-K39 deux comptes : le login de l\'application n\'a aucun droit sur la base entière (seulement objet par objet)',
        array_filter($grants, static fn ($g): bool => (bool) preg_match('/ ON `?[^`.\s*]+`?\.\* TO /i', (string) $g)) === []);
}

// ---------------------------------------------------------------------------------------------
fwrite(STDOUT, "\n[outil de migration]\n");
drop_all($mig);
$migrator = new Migrator($mig, $migrations);
$first = $migrator->up();
check('up sur base vide : toutes les migrations passent, dans l\'ordre', $first === ['0001_create_todos', '0002_accounts_and_owner', '0003_attempt_windows', '0004_title_protege', '0005_second_factor', '0006_seconde_barriere', '0007_revocation_sessions', '0008_courriel_protege', '0009_identite_deleguee', '0010_sessions_deleguees']);
check('up rejoué : aucune migration rejouée', $migrator->up() === []);
check('les migrations passées sont tracées avec leur somme de contrôle', (int) $mig->query("SELECT COUNT(*) FROM schema_migrations WHERE checksum REGEXP '^[0-9a-f]{64}$'")->fetchColumn() === 10);
$type = (string) $mig->query("SELECT DATA_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'todos' AND COLUMN_NAME = 'title'")->fetchColumn();
check('0004 : le libellé tient un chiffré pp1: (TEXT, ADR-002)', strtolower($type) === 'text');
check('SEC-K50 0009 : un compte est interne (mot de passe ET index) ou délégué (émetteur ET sujet), jamais les deux', throws(PDOException::class, static fn () => $mig->exec("INSERT INTO accounts (id, email, email_index, password_hash, created_at, external_issuer, external_subject) VALUES ('mixte', 'm@exemple.test', 'm@exemple.test', 'h', '2026-01-01 00:00:00', 'https://idp', 's')"))
    && throws(PDOException::class, static fn () => $mig->exec("INSERT INTO accounts (id, email, email_index, password_hash, created_at, external_issuer, external_subject) VALUES ('sans', 'n@exemple.test', NULL, NULL, '2026-01-01 00:00:00', NULL, NULL)")));
check('SEC-K51 0010 : une session vanilla ne garde que l\'empreinte, le compte et deux instants', $mig->query("SELECT GROUP_CONCAT(COLUMN_NAME ORDER BY ORDINAL_POSITION) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'web_sessions'")->fetchColumn() === 'session_hash,account_id,created_at,last_seen_at');
check('down : 0010 annulée (web_sessions disparue)', $migrator->down() === '0010_sessions_deleguees' && !in_array('web_sessions', $mig->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN), true));
$mig->exec("INSERT INTO accounts (id, email, email_index, password_hash, created_at, external_issuer, external_subject) VALUES ('delegue', 'd@exemple.test', NULL, NULL, '2026-01-01 00:00:00', 'https://idp', 's')");
check('SEC-K50 0009 : la descente est refusée tant qu\'un compte délégué existe', throws(Throwable::class, static fn () => $migrator->down()) && in_array('0009_identite_deleguee', array_column(array_filter($migrator->status(), static fn (array $m): bool => $m['state'] === 'applied'), 'version'), true));
$mig->exec("DELETE FROM accounts WHERE id = 'delegue'");
check('down : 0009 annulée sans compte délégué (oidc_requests disparue)', $migrator->down() === '0009_identite_deleguee' && !in_array('oidc_requests', $mig->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN), true));
$mig->exec("INSERT INTO accounts (id, email, email_index, password_hash, created_at) VALUES ('protege', 'pp1:k:AAAA', 'vault:v1:AAAA', 'h', '2026-01-01 00:00:00')");
check('SEC-K49 0008 : la descente est refusée tant qu\'un courriel est protégé', throws(Throwable::class, static fn () => $migrator->down()) && in_array('0008_courriel_protege', array_column(array_filter($migrator->status(), static fn (array $m): bool => $m['state'] === 'applied'), 'version'), true));
$mig->exec("DELETE FROM accounts WHERE id = 'protege'");
check('down : puis 0008, 0007, 0006, 0005, 0004, 0003, 0002', $migrator->down() === '0008_courriel_protege' && $migrator->down() === '0007_revocation_sessions' && $migrator->down() === '0006_seconde_barriere' && $migrator->down() === '0005_second_factor' && $migrator->down() === '0004_title_protege' && $migrator->down() === '0003_attempt_windows' && $migrator->down() === '0002_accounts_and_owner');
$columns = $mig->query('SHOW COLUMNS FROM todos')->fetchAll(PDO::FETCH_COLUMN);
$tables = $mig->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN);
check('down : la colonne propriétaire et les tables de comptes ont disparu', !in_array('owner_id', $columns, true) && !in_array('accounts', $tables, true) && !in_array('access_tokens', $tables, true) && !in_array('attempt_windows', $tables, true)
    && !in_array('second_factors', $tables, true) && !in_array('recovery_codes', $tables, true) && !in_array('preauth_sessions', $tables, true)
    && !in_array('todos_lignes', $tables, true) && !in_array('todo_contexte', $tables, true));
check('up après down : les seules migrations annulées repassent (réversibles)', $migrator->up() === ['0002_accounts_and_owner', '0003_attempt_windows', '0004_title_protege', '0005_second_factor', '0006_seconde_barriere', '0007_revocation_sessions', '0008_courriel_protege', '0009_identite_deleguee', '0010_sessions_deleguees']);
if ($deux) {
    $accordes = Cloisonnement::accorder($mig, (string) $config['db']['username'], (string) $config['db_migrations']['app_host']);
    check('deux comptes : le compte des migrations accorde à l\'application les vues et les tables sans propriétaire, rien d\'autre',
        in_array('todos', $accordes, true) && in_array('mon_contexte', $accordes, true) && in_array('accounts', $accordes, true)
        && in_array('oidc_requests', $accordes, true)
        && in_array('web_sessions', $accordes, true)
        && !in_array('todos_lignes', $accordes, true) && !in_array('todo_contexte', $accordes, true) && !in_array('schema_migrations', $accordes, true));
}

$copy = sys_get_temp_dir() . '/kit-migrations-' . bin2hex(random_bytes(4));
mkdir($copy);
foreach (glob($migrations . '/*.sql') ?: [] as $file) {
    copy($file, $copy . '/' . basename($file));
}
file_put_contents($copy . '/0001_create_todos.up.sql', "\n-- modifiée après coup\n", FILE_APPEND);
$tampered = new Migrator($mig, $copy);
check('une migration déjà passée puis MODIFIÉE : up refuse', throws(RuntimeException::class, static fn () => $tampered->up()));
check('… et status la signale', in_array('modified', array_column($tampered->status(), 'state'), true));
unlink($copy . '/0003_attempt_windows.up.sql');
check('une migration passée dont le fichier a disparu : up refuse', throws(RuntimeException::class, static fn () => (new Migrator($mig, $copy))->up()));
array_map('unlink', glob($copy . '/*') ?: []);
rmdir($copy);
check('une instruction SQL fausse en milieu de fichier fait échouer la migration', throws(PDOException::class, static function () use ($mig): void {
    foreach (Migrator::statements("SET @kit = 1;\nDROP TABLE table_qui_n_existe_pas;\nSET @kit = 2;\n") as $s) {
        $mig->exec($s);
    }
}));

// ---------------------------------------------------------------------------------------------
fwrite(STDOUT, "\n[comptes et jetons]\n");
$clock = new RealClock();
$ids = new UuidGenerator();
$accounts = new PdoAccountRepository($db);
$tokens = new PdoAccessTokenRepository($db);
$native = new NativePasswordHasher();
$register = new RegisterAccount($accounts, $native, $clock, $ids);

$passwordA = 'mot-de-passe-' . bin2hex(random_bytes(8));
$a = $register->execute('Alice@Exemple.test', $passwordA);
$b = $register->execute('bob@exemple.test', 'mot-de-passe-' . bin2hex(random_bytes(8)));
$row = $db->query("SELECT * FROM accounts WHERE email = 'alice@exemple.test'")->fetch();
check('SEC-K01 le compte est stocké avec un hachage Argon2id (réglages du kit), jamais le mot de passe', is_array($row) && str_starts_with((string) $row['password_hash'], '$argon2id$v=19$m=19456,t=2,p=1$') && !str_contains(json_encode($row), $passwordA));
check('SEC-K25 le courriel se compare octet pour octet : une variante accentuée ne désigne PAS le compte', $accounts->findByEmail('álice@exemple.test') === null && $accounts->findByEmail('alicé@exemple.test') === null && $accounts->findByEmail('alice@exemple.test') !== null);
check('… ni en SQL (collation binaire de la colonne)', (int) $db->query("SELECT COUNT(*) FROM accounts WHERE email = 'álice@exemple.test' OR email = 'ALICE@exemple.test'")->fetchColumn() === 0);
$limiter = new TodoApp\Adapter\Account\PdoAttemptLimiter($db);
$accepted = 0;
for ($i = 0; $i < 8; $i++) {
    $accepted += $limiter->reserve('clé', 5, 60)['accepted'] ? 1 : 0;
}
$limiter->reset('clé');
check('compteur d\'essais en base : 5 réservations acceptées sur 8, puis remise à zéro', $accepted === 5 && $limiter->reserve('clé', 5, 60)['accepted']);
check('… la clé n\'y figure qu\'en empreinte', (int) $db->query("SELECT COUNT(*) FROM attempt_windows WHERE key_hash NOT REGEXP '^[0-9a-f]{64}$'")->fetchColumn() === 0);
check('un courriel, un compte : le doublon est refusé', throws(EmailAlreadyUsedException::class, static fn () => $register->execute('ALICE@exemple.test', 'un-autre-mot-de-passe')));

if (class_exists(PasswordHasherFactory::class)) {
    // Le hacheur que Kernel déclare (password_hashers, `id`).
    $symfony = (new PasswordHasherFactory([SecurityUser::class => new KitPasswordHasher($native)]))->getPasswordHasher(SecurityUser::class);
    // Un compte haché par l'ancien hacheur `auto` (bcrypt, coût 13) : il se vérifie encore et doit être rehaché.
    $ancien = (new PasswordHasherFactory(['old' => ['algorithm' => 'bcrypt', 'cost' => 13]]))->getPasswordHasher('old')->hash($passwordA);
    check('foyer#48 le hacheur Symfony du kit vérifie un ancien bcrypt `auto` et demande son rehachage', $symfony->verify($ancien, $passwordA) && $symfony->needsRehash($ancien) && !$symfony->needsRehash((string) $row['password_hash']));
    check('le hacheur Symfony du kit vérifie un hachage du kit (compte créé par bin/account.php)', $symfony->verify((string) $row['password_hash'], $passwordA));
    check('… et refuse un autre mot de passe', !$symfony->verify((string) $row['password_hash'], $passwordA . 'x'));
    check('le hacheur du kit vérifie un hachage de Symfony (compte créé par l\'API)', $native->verify($symfony->hash($passwordA), $passwordA));
    $long = str_repeat('é', 60);
    $ancienLong = (new PasswordHasherFactory(['old' => ['algorithm' => 'bcrypt', 'cost' => 13]]))->getPasswordHasher('old')->hash($long);
    check('un ancien bcrypt de Symfony au-delà de 72 octets (pré-hachage SHA-512) se vérifie encore', $native->verify($ancienLong, $long) && !$native->verify($ancienLong, str_repeat('é', 59) . 'e'));
    // Migration douce : le fournisseur réécrit le hachage SEULEMENT s'il n'a pas changé entre-temps.
    $c = $register->execute('carole@exemple.test', $passwordA);
    $db->prepare('UPDATE accounts SET password_hash = ? WHERE id = ?')->execute([$ancien, $c->id()]);
    $provider = new AccountUserProvider($accounts);
    $user = $provider->loadById($c->id());
    $neuf = $symfony->hash($passwordA);
    $db->prepare('UPDATE accounts SET password_hash = ? WHERE id = ?')->execute([$ancienLong, $c->id()]);  // changé entre-temps
    $provider->upgradePassword($user, $neuf);
    check('foyer#48 le rehachage n\'écrase pas un mot de passe changé entre-temps', $accounts->findById($c->id())?->passwordHash() === $ancienLong);
    $db->prepare('UPDATE accounts SET password_hash = ? WHERE id = ?')->execute([$ancien, $c->id()]);
    $provider->upgradePassword($provider->loadById($c->id()), $neuf);
    check('foyer#48 le rehachage remplace l\'ancien bcrypt par l\'Argon2id', $accounts->findById($c->id())?->passwordHash() === $neuf);
    $accounts->delete($c->id());
} else {
    check('vendor/ présent pour vérifier la compatibilité avec le hacheur de Symfony', false);
}

$empreinte = new TokenFingerprint(bin2hex(random_bytes(32)));  // secret d'instance jetable
$issued = (new IssueAccessToken($tokens, new RandomTokenGenerator(), $clock, $empreinte))->execute($a->id());
$autre = (new IssueAccessToken($tokens, new RandomTokenGenerator(), $clock, $empreinte))->execute($b->id());
$avantA = (new IssueAccessToken($tokens, new RandomTokenGenerator(), $clock, $empreinte))->execute($a->id());
check('SEC-K48 révocation par l\'opérateur : les jetons du compte, et seulement les siens', (new RevoquerAcces($tokens, $accounts, $clock))->execute($a->id()) === 2
    && (new ResolveAccessToken($tokens, $clock, $empreinte))->execute($avantA['token']) === null
    && (new ResolveAccessToken($tokens, $clock, $empreinte))->execute($autre['token']) === $b->id());
check('… et les sessions du compte, datées en base (colonne sessions_revoquees_a)', $accounts->findById($a->id())?->sessionsRevoqueesA() !== null && $accounts->findById($b->id())?->sessionsRevoqueesA() === null);
(new RevokeAccessToken($tokens, $empreinte))->execute($autre['token']);
$issued = (new IssueAccessToken($tokens, new RandomTokenGenerator(), $clock, $empreinte))->execute($a->id());
$resolve = new ResolveAccessToken($tokens, $clock, $empreinte);
$stored = $db->query('SELECT * FROM access_tokens')->fetchAll();
check('SEC-K02 le jeton est stocké en empreinte HMAC avec la clé de l\'instance, jamais en clair ni en SHA-256 nu', count($stored) === 1 && $stored[0]['token_hash'] === $empreinte->of($issued['token']) && $stored[0]['token_hash'] !== hash('sha256', $issued['token']) && !str_contains(json_encode($stored), $issued['token']));
check('le jeton se résout vers son compte', $resolve->execute($issued['token']) === $a->id());
check('un jeton inconnu ne se résout pas', $resolve->execute('kit_' . bin2hex(random_bytes(16))) === null);
$db->exec("UPDATE access_tokens SET expires_at = '2000-01-01 00:00:00'");
check('un jeton échu ne se résout plus', $resolve->execute($issued['token']) === null);
$fresh = (new IssueAccessToken($tokens, new RandomTokenGenerator(), $clock, $empreinte))->execute($a->id())['token'];
check('émettre un jeton purge les jetons échus', (int) $db->query('SELECT COUNT(*) FROM access_tokens')->fetchColumn() === 1);
(new RevokeAccessToken($tokens, $empreinte))->execute($fresh);
check('SEC-K03 un jeton révoqué ne se résout plus', $resolve->execute($fresh) === null);

// Sessions vanilla en identité déléguée (SEC-K51) : l'adaptateur PDO, sous les mêmes cas d'usage.
$sessions = new PdoSessionRepository($db);
$db->exec('DELETE FROM web_sessions');
$ouvrir = new OuvrirSession($sessions, new RandomTokenGenerator(), $clock, $empreinte, 7200, 43200);
$resoudre = new ResoudreSession($sessions, $accounts, $clock, $empreinte, 7200, 43200);
$sessionB = $ouvrir->execute($b->id());
$lignes = $db->query('SELECT * FROM web_sessions')->fetchAll();
check('SEC-K51 la session est stockée en empreinte HMAC, jamais en clair', count($lignes) === 1 && $lignes[0]['session_hash'] === $empreinte->of($sessionB) && !str_contains(json_encode($lignes), $sessionB));
check('SEC-K51 la session se résout vers son compte, et pas un jeton porteur', $resoudre->execute($sessionB) === $b->id() && $resoudre->execute($fresh) === null);
$db->exec('UPDATE web_sessions SET last_seen_at = last_seen_at - 7201');
check('SEC-K51 une session inactive ne se résout plus, et disparaît', $resoudre->execute($sessionB) === null && (int) $db->query('SELECT COUNT(*) FROM web_sessions')->fetchColumn() === 0);
$sessionB = $ouvrir->execute($b->id());
$db->exec('UPDATE web_sessions SET created_at = created_at - 43201');
$autreB = $ouvrir->execute($b->id());
check('SEC-K51 ouvrir purge les sessions trop anciennes', (int) $db->query('SELECT COUNT(*) FROM web_sessions')->fetchColumn() === 1 && $resoudre->execute($autreB) === $b->id());
(new FermerSession($sessions, $empreinte))->execute($autreB);
check('SEC-K51 une session fermée ne se résout plus', $resoudre->execute($autreB) === null);
$c = $register->execute('carole@exemple.test', 'mot-de-passe-' . bin2hex(random_bytes(8)));
$ouvrir->execute($c->id());
$db->exec("DELETE FROM accounts WHERE id = " . $db->quote($c->id()));
check('SEC-K51 effacer le compte emporte ses sessions (clé étrangère en cascade)', (int) $db->query('SELECT COUNT(*) FROM web_sessions')->fetchColumn() === 0);

// ---------------------------------------------------------------------------------------------
fwrite(STDOUT, "\n[identité déléguée : compte et signature du jeton d'identité (ADR-005)]\n");
$connecter = new ConnecterIdentiteDeleguee($accounts, $clock, $ids);
$courrielA = $a->email();
$sujet = 'sujet-' . bin2hex(random_bytes(4));
$delegue = $connecter->execute(ExternalIdentity::of('https://idp.exemple.test/realms/kit', $sujet, $courrielA));
$ligne = $db->query("SELECT password_hash, email_index, external_issuer FROM accounts WHERE id = " . $db->quote($delegue->id()))->fetch();
check('SEC-K50 compte délégué créé sans mot de passe ni index, distinct du compte interne au même courriel', $delegue->id() !== $a->id() && $ligne['password_hash'] === null && $ligne['email_index'] === null && $ligne['external_issuer'] === 'https://idp.exemple.test/realms/kit');
check('SEC-K50 findByEmail rend le compte interne, jamais le délégué', $accounts->findByEmail($courrielA)?->id() === $a->id());
check('SEC-K50 seconde connexion du même sujet : même compte', $connecter->execute(ExternalIdentity::of('https://idp.exemple.test/realms/kit', $sujet, $courrielA))->id() === $delegue->id());
check('SEC-K50 le compte délégué se relit (courriel, aucun hachage)', $accounts->findById($delegue->id())?->passwordHash() === '' && $accounts->findById($delegue->id())?->email() === $courrielA);
$accounts->delete($delegue->id());

$jwk = static function ($cle, string $kid): array {
    $d = openssl_pkey_get_details($cle)['rsa'];
    $b = static fn (string $x): string => rtrim(strtr(base64_encode($x), '+/', '-_'), '=');

    return ['kty' => 'RSA', 'kid' => $kid, 'use' => 'sig', 'alg' => 'RS256', 'n' => $b($d['n']), 'e' => $b($d['e'])];
};
$k1 = openssl_pkey_new(['private_key_bits' => 2048]);
$k2 = openssl_pkey_new(['private_key_bits' => 2048]);
openssl_pkey_export($k1, $prive1);
openssl_pkey_export($k2, $prive2);
$symetrique = str_repeat('s', 32);
$jeu = ['keys' => [$jwk($k1, 'k1'), ['kty' => 'oct', 'kid' => 'sym', 'alg' => 'HS256', 'k' => rtrim(strtr(base64_encode($symetrique), '+/', '-_'), '=')]]];
$rev = ['sub' => 's', 'exp' => time() + 60];
$b64 = static fn (string $x): string => rtrim(strtr(base64_encode($x), '+/', '-_'), '=');
$refuse = static fn (string $jeton): bool => throws(IdentiteDelegueeRefuseeException::class, static fn () => OidcClient::verifierSignature($jeu, $jeton));
check('SEC-K50 jeton signé par la clé publiée du fournisseur : signature acceptée', (OidcClient::verifierSignature($jeu, JWT::encode($rev, $prive1, 'RS256', 'k1'))['sub'] ?? null) === 's');
check('SEC-K50 jeton signé par une AUTRE clé sous le même identifiant : refusé', $refuse(JWT::encode($rev, $prive2, 'RS256', 'k1')));
check('SEC-K50 identifiant de clé inconnu : refusé', $refuse(JWT::encode($rev, $prive1, 'RS256', 'k9')));
check('SEC-K50 alg none : refusé', $refuse($b64('{"alg":"none","kid":"k1"}') . '.' . $b64((string) json_encode($rev)) . '.'));
check('SEC-K50 HMAC sur une clé symétrique publiée : refusé (asymétrique seulement)', $refuse(JWT::encode($rev, $symetrique, 'HS256', 'sym')));
check('SEC-K50 jeton échu au-delà de la tolérance : refusé', $refuse(JWT::encode(['sub' => 's', 'exp' => time() - 120], $prive1, 'RS256', 'k1')));

// ---------------------------------------------------------------------------------------------
/** @param callable():TodoRepository $repoFactory */
function run(string $kind, PDO $mig, callable $repoFactory, string $ownerA, string $ownerB): void
{
    fwrite(STDOUT, "\n[$kind]\n");
    $mig->exec('DELETE FROM todos_lignes');
    $clock = new RealClock();
    $ids = new UuidGenerator();
    $userA = new FixedCurrentUser($ownerA);
    $userB = new FixedCurrentUser($ownerB);

    // Parcours de référence, pour A.
    $repo = $repoFactory();
    $todo = (new CreateTodo($repo, $clock, $ids, $userA))->execute(['title' => 'acheter du pain']);
    check("$kind: create persiste et relit", $repo->find($ownerA, $todo->id()) !== null);
    check("$kind: statut initial « à faire »", $repo->find($ownerA, $todo->id())->isDone() === false);
    $items = (new ListTodos($repo, $userA))->execute();
    check("$kind: list = 1 élément, bon libellé", count($items) === 1 && $items[0]['title'] === 'acheter du pain');
    (new ToggleTodo($repo, $clock, $userA))->execute($todo->id());
    check("$kind: toggle persisté (faite)", $repo->find($ownerA, $todo->id())->isDone() === true);

    // Nouvelle instance d'adaptateur : l'état survit (persistance réelle).
    $repo2 = $repoFactory();
    $found = $repo2->findAll($ownerA, 100);
    check("$kind: persistance inter-instance", count($found) === 1 && $found[0]->isDone() === true && $found[0]->ownerId() === $ownerA);

    // Cloisonnement par propriétaire (issue #31), sur CET adaptateur.
    $ofB = (new CreateTodo($repo2, $clock, $ids, $userB))->execute(['title' => 'tâche de B']);
    $listA = array_column((new ListTodos($repo2, $userA))->execute(), 'id');
    $listB = array_column((new ListTodos($repo2, $userB))->execute(), 'id');
    check("$kind: @happy SEC-K30 A liste son todo et pas celui de B", $listA === [$todo->id()] && $listB === [$ofB->id()]);
    check("$kind: @edge SEC-K31 find du todo de B par A → null (comme un identifiant inexistant)", $repo2->find($ownerA, $ofB->id()) === null && $repo2->find($ownerA, 'inexistant') === null);
    check("$kind: @edge A lit le todo de B → introuvable", throws(TodoNotFoundException::class, static fn () => (new GetTodo($repo2, $userA))->execute($ofB->id())));
    check("$kind: @edge A bascule le todo de B → introuvable", throws(TodoNotFoundException::class, static fn () => (new ToggleTodo($repo2, new RealClock(), $userA))->execute($ofB->id())));
    check("$kind: @edge A supprime le todo de B → introuvable", throws(TodoNotFoundException::class, static fn () => (new DeleteTodo($repo2, $userA))->execute($ofB->id())));
    $repo2->delete($ownerA, $ofB->id());
    $still = $repoFactory()->find($ownerB, $ofB->id());
    check("$kind: le todo de B est intact (ni basculé, ni supprimé, même par le port)", $still !== null && $still->isDone() === false);
    check("$kind: écrire le todo de B au nom de A est refusé par l'adaptateur", throws(OwnershipViolationException::class, static fn () => $repo2->save($ownerA, $still->toggled(new DateTimeImmutable()))));
    $stolen = new TodoApp\Domain\Todo\Todo($ofB->id(), $ownerA, 'détournée', true, new DateTimeImmutable(), new DateTimeImmutable());
    check("$kind: réécrire l'identifiant d'un todo de B sous le nom de A est refusé", throws(OwnershipViolationException::class, static fn () => $repo2->save($ownerA, $stolen)));
    check("$kind: @security SEC-K32 un champ propriétaire dans l'entrée est ignoré", (new CreateTodo($repo2, $clock, $ids, $userA))->execute(['title' => 'x', 'ownerId' => $ownerB, 'owner_id' => $ownerB])->ownerId() === $ownerA);
    check("$kind: @negative SEC-K08 sans identité, aucun cas d'usage ne s'exécute", throws(AuthenticationRequiredException::class, static fn () => (new ListTodos($repo2, new FixedCurrentUser(null)))->execute())
        && throws(AuthenticationRequiredException::class, static fn () => (new CreateTodo($repo2, new RealClock(), new UuidGenerator(), new FixedCurrentUser(null)))->execute(['title' => 'intrus'])));
    check("$kind: liste bornée (limit, offset)", count($repo2->findAll($ownerA, 1)) === 1 && count($repo2->findAll($ownerA, 100, 1)) === 1);

    (new DeleteTodo($repo2, $userA))->execute($todo->id());
    check("$kind: delete → absent de la liste de A, B inchangé", !in_array($todo->id(), array_column((new ListTodos($repo2, $userA))->execute(), 'id'), true) && count((new ListTodos($repo2, $userB))->execute()) === 1);

    // Droit à l'effacement (ADR-002) : toutes les tâches du propriétaire, et seulement les siennes.
    $avantA = count($repo2->findAll($ownerA, 100));
    check("$kind: @security SEC-K30 deleteAllOf efface toutes les tâches de A, aucune de B", $repoFactory()->deleteAllOf($ownerA) === $avantA && $repoFactory()->findAll($ownerA, 100) === [] && count($repoFactory()->findAll($ownerB, 100)) === 1);
    check("$kind: deleteAllOf rejoué : rien à effacer", $repoFactory()->deleteAllOf($ownerA) === 0);
}

// Les dépôts tels que l'application les construit (RepositoryFactory) : derrière la barrière.
run('cqrs', $mig, static function () use ($config): TodoRepository {
    $pdo = Database::connect($config);

    return BarriereDeLigne::pdo(new CqrsTodoRepository($pdo), $pdo);
}, $a->id(), $b->id());
run('doctrine', $mig, static function () use ($config): TodoRepository {
    $em = EntityManagerFactory::create($config);

    return BarriereDeLigne::doctrine(new DoctrineTodoRepository($em), $em);
}, $a->id(), $b->id());

// ---------------------------------------------------------------------------------------------
fwrite(STDOUT, "\n[seconde barrière (ADR-004)]\n");
// Comparateur sur le catalogue de la base migrée : chaque table à propriétaire est privée derrière
// des vues DEFINER, CASCADED CHECK OPTION, liées à la connexion (ce que R1 lit dans les fichiers).
$proprietaires = $mig->query("SELECT c.TABLE_NAME FROM information_schema.COLUMNS c JOIN information_schema.TABLES t
    ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME
    WHERE c.TABLE_SCHEMA = DATABASE() AND c.COLUMN_NAME = 'owner_id' AND t.TABLE_TYPE = 'BASE TABLE' ORDER BY 1")->fetchAll(PDO::FETCH_COLUMN);
$proprietaires = array_values(array_unique(array_map('strval', $proprietaires)));
sort($proprietaires, SORT_STRING);  // l'ordre du catalogue dépend de la collation du moteur
check('catalogue : les tables à propriétaire sont todos_lignes et todo_contexte, rien d\'autre (vu : ' . implode(', ', $proprietaires) . ')', $proprietaires === ['todo_contexte', 'todos_lignes']);
$vues = [];
foreach ($mig->query('SELECT TABLE_NAME, SECURITY_TYPE, CHECK_OPTION, LOWER(VIEW_DEFINITION) AS d FROM information_schema.VIEWS WHERE TABLE_SCHEMA = DATABASE()')->fetchAll() as $v) {
    $vues[(string) $v['TABLE_NAME']] = $v;
}
ksort($vues);
check('catalogue : deux vues, todos et mon_contexte', array_keys($vues) === ['mon_contexte', 'todos']);
foreach ($vues as $nom => $v) {
    check("catalogue : la vue $nom est SQL SECURITY DEFINER", $v['SECURITY_TYPE'] === 'DEFINER');
    check("catalogue : la vue $nom porte CASCADED CHECK OPTION", $v['CHECK_OPTION'] === 'CASCADED');
    check("catalogue : la vue $nom est liée à la connexion (connection_id())", str_contains((string) $v['d'], 'connection_id()'));
}
check('catalogue : la vue todos lit todos_lignes, filtrée par le propriétaire du contexte', str_contains((string) ($vues['todos']['d'] ?? ''), 'todos_lignes') && str_contains((string) ($vues['todos']['d'] ?? ''), 'todo_contexte'));
check('catalogue : aucun déclencheur ni fonction stockée (rien qui exige SUPER sous journal binaire)',
    (int) $mig->query('SELECT COUNT(*) FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = DATABASE()')->fetchColumn() === 0
    && (int) $mig->query('SELECT COUNT(*) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = DATABASE()')->fetchColumn() === 0);

// Requêtes SANS filtre, par le login de l'application, comme un adaptateur qui l'aurait oublié.
$mig->exec('DELETE FROM todos_lignes');
$mig->exec('DELETE FROM todo_contexte');
$maintenant = (new DateTimeImmutable())->format('Y-m-d H:i:s');
$ligne = $mig->prepare('INSERT INTO todos_lignes (id, owner_id, title, done, created_at, updated_at) VALUES (?, ?, ?, 0, ?, ?)');
foreach ([['a1', $a->id()], ['a2', $a->id()], ['b1', $b->id()]] as [$id, $owner]) {
    $ligne->execute([$id, $owner, "tâche $id", $maintenant, $maintenant]);
}
$app = Database::connect($config);
$compte = static fn (string $sql): int => (int) $app->query($sql)->fetchColumn();
$poser = static fn (string $owner): bool => $app->prepare('INSERT INTO mon_contexte (connexion, owner_id, pose_a) VALUES (CONNECTION_ID(), ?, UNIX_TIMESTAMP())')->execute([$owner]);
$inserer = static fn (string $id, string $owner): bool => $app->prepare('INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) VALUES (?, ?, ?, 0, ?, ?)')->execute([$id, $owner, 'x', $maintenant, $maintenant]);
check('@negative SEC-K39 sans contexte, SELECT * FROM todos ne rend rien', $compte('SELECT COUNT(*) FROM todos') === 0);
check('@negative SEC-K39 sans contexte, une insertion est refusée par le moteur', throws(PDOException::class, static fn () => $inserer('n1', $a->id())));
check('@negative SEC-K39 un contexte au nom d\'une AUTRE connexion est refusé', throws(PDOException::class, static fn () => $app->prepare('INSERT INTO mon_contexte (connexion, owner_id, pose_a) VALUES (CONNECTION_ID() + 1, ?, UNIX_TIMESTAMP())')->execute([$a->id()])));
$poser($a->id());
check('@security SEC-K39 sous le contexte de A, SELECT sans filtre ne rend que les deux tâches de A', $compte('SELECT COUNT(*) FROM todos') === 2 && $compte("SELECT COUNT(*) FROM todos WHERE owner_id <> " . $app->quote($a->id())) === 0);
check('@security SEC-K39 un seul contexte par connexion (le second est refusé)', throws(PDOException::class, static fn () => $poser($b->id())));
check('@negative SEC-K39 sous A, une écriture au nom de B est refusée', throws(PDOException::class, static fn () => $inserer('n2', $b->id())));
check('@negative SEC-K39 sous A, faire passer une tâche de A à B est refusé', throws(PDOException::class, static fn () => $app->exec("UPDATE todos SET owner_id = " . $app->quote($b->id()))));
check('@security SEC-K39 sous A, UPDATE sans WHERE ne touche que A', $app->exec('UPDATE todos SET done = 1') === 2
    && (int) $mig->query("SELECT COUNT(*) FROM todos_lignes WHERE id = 'b1' AND done = 0")->fetchColumn() === 1);
check('@security SEC-K39 sous A, DELETE sans WHERE n\'efface que A', $app->exec('DELETE FROM todos') === 2
    && (int) $mig->query('SELECT COUNT(*) FROM todos_lignes')->fetchColumn() === 1);
check('@security SEC-K39 le contexte se lit et se retire par la vue de la connexion', $compte('SELECT COUNT(*) FROM mon_contexte') === 1 && $app->exec('DELETE FROM mon_contexte') === 1);
check('@negative SEC-K39 contexte retiré : plus rien', $compte('SELECT COUNT(*) FROM todos') === 0);
$poser($b->id());
$mig->exec('UPDATE todo_contexte SET pose_a = UNIX_TIMESTAMP() - 301');
check('@edge SEC-K39 un contexte posé il y a plus de cinq minutes ne rend plus rien', $compte('SELECT COUNT(*) FROM todos') === 0);
$app->exec('DELETE FROM mon_contexte');
$app = null;
if ($deux) {
    $app = Database::connect($config);
    check('@negative SEC-K39 deux comptes : l\'application ne lit pas la table privée todos_lignes', throws(PDOException::class, static fn () => $app->query('SELECT COUNT(*) FROM todos_lignes')));
    check('@negative SEC-K39 deux comptes : l\'application ne lit pas les contextes des autres (todo_contexte)', throws(PDOException::class, static fn () => $app->query('SELECT COUNT(*) FROM todo_contexte')));
    check('@negative SEC-K39 deux comptes : l\'application ne lit pas schema_migrations', throws(PDOException::class, static fn () => $app->query('SELECT COUNT(*) FROM schema_migrations')));
    check('@negative SEC-K39 deux comptes : l\'application ne peut pas remplacer la vue', throws(PDOException::class, static fn () => $app->exec('CREATE OR REPLACE VIEW todos AS SELECT * FROM todos_lignes')));
    $droits = implode("\n", $app->query('SHOW GRANTS FOR CURRENT_USER()')->fetchAll(PDO::FETCH_COLUMN));
    check('SEC-K39 deux comptes : SHOW GRANTS ne nomme ni todos_lignes ni todo_contexte', !str_contains($droits, 'todos_lignes') && !str_contains($droits, 'todo_contexte'));
} else {
    fwrite(STDOUT, "  · un compte : la vue filtre, mais le propriétaire du schéma peut lire todos_lignes (ADR-004, mode un compte)\n");
}

fwrite(STDOUT, sprintf("\nintegration: %s (%d assertions, %d échecs)\n", $failures === 0 ? '🟢' : '🔴', $assertions, $failures));
exit($failures === 0 ? 0 : 1);
