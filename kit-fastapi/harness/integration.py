"""Gate `integration` — exerce les DEUX adaptateurs de persistance (CQRS SQL pur ET ORM SQLAlchemy)
contre un PostgreSQL réel, via les cas d'usage. Prouve :
  - que le login de la base est SANS PRIVILÈGE (ni superutilisateur, ni BYPASSRLS) — sinon échec ;
  - l'outil de migration (up, rejeu sans effet, somme de contrôle, down puis up) ;
  - le parcours de référence et le CLOISONNEMENT par propriétaire, sur chaque adaptateur ;
  - que la limite d'essais de connexion tient sous des requêtes SIMULTANÉES ;
  - qu'aucun mot de passe ni jeton n'est en clair en base ;
  - le second facteur (ADR-003) sur chaque adaptateur : secret chiffré, activation, rejeu d'un pas,
    code de récupération et session partielle à usage unique, y compris sous requêtes SIMULTANÉES ;
  - la SECONDE BARRIÈRE du cloisonnement (ADR-004, SEC-K39) : un comparateur lit le schéma migré
    (politique de ligne forcée, unique, exacte ; TRUNCATE refusé ; login sans BYPASSRLS), puis des
    requêtes SANS filtre ne voient et ne touchent que les lignes du propriétaire de la transaction."""
from __future__ import annotations

import shutil
import sys
import tempfile
import threading
from datetime import timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import psycopg

from app import migrate
from app.adapter.factory import persistence
from app.adapter.identity.aes_gcm_secret_box import AesGcmSecretBox
from app.adapter.identity.alea_du_second_facteur import AleaDuSecondFacteur
from app.adapter.identity.argon2_password_hasher import Argon2PasswordHasher
from app.adapter.identity.random_token_generator import RandomTokenGenerator
from app.adapter.todo.real_clock import RealClock
from app.adapter.todo.uuid_generator import UuidGenerator
from app.application.identity.fingerprint import fingerprint
from app.application.identity.issue_bearer_token import IssueBearerToken
from app.application.identity.log_in import LogIn
from app.application.identity.log_out import LogOut
from app.application.identity.register_account import RegisterAccount
from app.application.identity.resolve_identity import ResolveIdentity
from app.application.identity.second_factor import (
    ConfirmSecondFactorEnrolment,
    StartSecondFactorEnrolment,
    VerifySecondFactor,
)
from app.application.todo.create_todo import CreateTodo
from app.application.todo.delete_todo import DeleteTodo
from app.application.todo.get_todo import GetTodo
from app.application.todo.list_todos import ListTodos
from app.application.todo.toggle_todo import ToggleTodo
from app.config import dsn
from app.domain.identity import second_factor as sf
from app.domain.identity.current_user import CurrentUser
from app.domain.identity.exceptions import (
    EmailAlreadyUsedError,
    InvalidCredentialsError,
    SecondFactorRejectedError,
    TooManyAttemptsError,
)
from app.domain.identity.token import BEARER, MFA, SESSION, AccessToken
from app.domain.todo.exceptions import TodoNotFoundError
from app.domain.todo.todo import Todo

assertions = 0
failures = 0
KEY = RandomTokenGenerator().new_token()  # clé d'instance du test, tirée à chaque exécution
BOX = AesGcmSecretBox(__import__("os").urandom(32))  # clé du second facteur, tirée de même


def check(label: str, cond: bool) -> None:
    global assertions, failures
    assertions += 1
    if cond:
        print(f"  ✓ {label}")
    else:
        failures += 1
        sys.stderr.write(f"  ✗ {label}\n")


def raises(exc_type, fn) -> bool:
    try:
        fn()
    except exc_type:
        return True
    return False


def scalar(sql: str, params: tuple = ()):
    with psycopg.connect(dsn()) as conn:
        return conn.execute(sql, params).fetchone()[0]


def hors_politique(sql: str, params: tuple = ()):
    """Lecture de contrôle de la table des todos, au-dessus de la politique de ligne : `FORCE` est
    levé DANS une transaction annulée ensuite (le login est propriétaire de la table) ; aucune
    autre transaction ne voit la table sans `FORCE`."""
    with psycopg.connect(dsn()) as conn:
        conn.execute("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY")
        valeur = conn.execute(sql, params).fetchone()[0]
        conn.rollback()
        return valeur


def login_sans_privilege() -> None:
    print("\n[login de la base]")
    with psycopg.connect(dsn()) as conn:
        user, superuser, bypass, createrole, createdb = conn.execute(
            "SELECT current_user, rolsuper, rolbypassrls, rolcreaterole, rolcreatedb "
            "FROM pg_roles WHERE rolname = current_user").fetchone()
        owner = conn.execute(
            "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = current_database()").fetchone()[0]
    check(f"le login « {user} » n'est pas superutilisateur", superuser is False)
    check(f"le login « {user} » n'est pas dispensé de RLS (BYPASSRLS)", bypass is False)
    check(f"le login « {user} » ne crée ni rôle ni base", createrole is False and createdb is False)
    check(f"le login « {user} » est propriétaire de sa base", owner == user)
    if superuser or bypass:
        sys.stderr.write("integration: 🔴 login privilégié — le gate ne prouverait rien de la cible\n")
        sys.exit(1)


def outil_de_migration() -> None:
    print("\n[outil de migration]")
    versions = sorted(p.name[:-7] for p in migrate.MIGRATIONS_DIR.glob("*.up.sql"))
    with psycopg.connect(dsn()) as conn:
        migrate._ensure_table(conn)
        check("up applique toutes les migrations, dans l'ordre", migrate.up(conn) == versions)
        dates = conn.execute("SELECT version, applied_at FROM schema_migrations ORDER BY version").fetchall()
        check("up rejoué : rien à jouer", migrate.up(conn) == [])
        check("up rejoué : dates de passage inchangées",
              conn.execute("SELECT version, applied_at FROM schema_migrations ORDER BY version").fetchall() == dates)
        check("chaque migration est tracée avec sa somme de contrôle",
              scalar("SELECT COUNT(*) FROM schema_migrations WHERE length(checksum) = 64") == len(versions))
        check("status : tout est « passée »", all(s == "passée" for _, s in migrate.status(conn)))

        # Une migration déjà passée dont le fichier a changé : refus, sans rien toucher.
        altered = Path(tempfile.mkdtemp())
        try:
            for f in migrate.MIGRATIONS_DIR.glob("*.sql"):
                shutil.copy(f, altered / f.name)
            first = altered / f"{versions[0]}.up.sql"
            first.write_text(first.read_text() + "\n-- retouche après coup\n")
            check("up refuse si la somme d'une migration passée a changé",
                  raises(migrate.MigrationError, lambda: migrate.up(conn, altered)))
            check("down refuse aussi dans ce cas",
                  raises(migrate.MigrationError, lambda: migrate.down(conn, altered)))
        finally:
            shutil.rmtree(altered)

        # Réversibilité : down de la dernière, puis de toutes, puis up à nouveau.
        # Un compte délégué (ADR-006) ne redescend pas : la migration refuse, sans rien toucher.
        conn.execute("INSERT INTO accounts (id, email, created_at, external_issuer, external_subject) "
                     "VALUES ('migr-delegue', 'd@exemple.test', '2026-01-01T00:00:00Z', 'https://sso', 's')")
        conn.commit()
        check("down refuse tant qu'un compte délégué existe", raises(Exception, lambda: migrate.down(conn)))
        conn.rollback()
        conn.execute("DELETE FROM accounts WHERE id = 'migr-delegue'")
        conn.commit()
        check("down annule la dernière migration (identité déléguée)", migrate.down(conn) == versions[-1])
        check("après down : ni table des demandes, ni colonnes externes, mot de passe exigé", scalar(
            "SELECT to_regclass('oidc_requests') IS NULL") and scalar(
            "SELECT COUNT(*) FROM information_schema.columns WHERE table_name = 'accounts' "
            "AND column_name IN ('external_issuer', 'external_subject')") == 0 and scalar(
            "SELECT is_nullable FROM information_schema.columns "
            "WHERE table_name = 'accounts' AND column_name = 'password_hash'") == "NO")
        versions_restantes = versions[:-1]
        # Un courriel indexé à l'aveugle ne redescend pas : la migration refuse, sans rien toucher.
        conn.execute("INSERT INTO accounts (id, email, email_index, password_hash, created_at) "
                     "VALUES ('migr-index', 'pp1:k:AAAA', 'vault:v1:AAAA', 'x', '2026-01-01T00:00:00Z')")
        conn.commit()
        check("down refuse tant qu'un courriel est chiffré ou indexé à l'aveugle",
              raises(Exception, lambda: migrate.down(conn)))
        conn.rollback()
        conn.execute("DELETE FROM accounts WHERE id = 'migr-index'")
        conn.commit()
        check("down annule la dernière migration (courriel protégé)", migrate.down(conn) == versions_restantes[-1])
        check("après down : le courriel redevient VARCHAR(254), sans index", scalar(
            "SELECT character_maximum_length FROM information_schema.columns "
            "WHERE table_name = 'accounts' AND column_name = 'email'") == 254 and scalar(
            "SELECT COUNT(*) FROM information_schema.columns "
            "WHERE table_name = 'accounts' AND column_name = 'email_index'") == 0)
        check("down suivant : annule le titre protégé", migrate.down(conn) == versions_restantes[-2])
        check("après down : le titre redevient VARCHAR(255)", scalar(
            "SELECT character_maximum_length FROM information_schema.columns "
            "WHERE table_name = 'todos' AND column_name = 'title'") == 255)
        check("down suivant : annule la seconde barrière", migrate.down(conn) == versions_restantes[-3])
        check("après down : la table des todos n'est plus sous politique de ligne",
              scalar("SELECT NOT relrowsecurity AND NOT relforcerowsecurity FROM pg_class WHERE oid = 'todos'::regclass")
              and scalar("SELECT COUNT(*) FROM pg_policies WHERE tablename = 'todos'") == 0
              and scalar("SELECT to_regproc('todo_proprietaire') IS NULL AND to_regproc('todo_refuser_truncate') IS NULL"))
        check("down suivant : annule la migration du second facteur", migrate.down(conn) == versions_restantes[-4])
        check("après down : les tables du second facteur ont disparu",
              scalar("SELECT to_regclass('second_factors') IS NULL AND to_regclass('recovery_codes') IS NULL"))
        check("down suivant : annule la migration des comptes", migrate.down(conn) == versions_restantes[-5])
        check("après down : la colonne propriétaire a disparu", scalar(
            "SELECT COUNT(*) FROM information_schema.columns WHERE table_name = 'todos' AND column_name = 'owner_id'") == 0)
        check("après down : la table des comptes a disparu", scalar("SELECT to_regclass('accounts') IS NULL"))
        for expected in reversed(versions_restantes[:-5]):
            check(f"down annule {expected}", migrate.down(conn) == expected)
        check("down sans migration passée : rien à annuler", migrate.down(conn) is None)
        check("up après down complet : tout est rejoué", migrate.up(conn) == versions)


def vider() -> None:
    with psycopg.connect(dsn()) as conn:
        # La politique de ligne cacherait tout à un DELETE sans propriétaire : FORCE levé le temps
        # de cette transaction (le login est propriétaire de la table), rendu avant le COMMIT.
        conn.execute("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY")
        conn.execute("DELETE FROM todos")
        conn.execute("ALTER TABLE todos FORCE ROW LEVEL SECURITY")
        conn.execute("DELETE FROM login_attempts")
        conn.execute("DELETE FROM second_factors")
        conn.execute("DELETE FROM recovery_codes")
        conn.execute("DELETE FROM accounts")  # emporte les jetons (ON DELETE CASCADE)
        conn.execute("DELETE FROM oidc_requests")


def run(kind: str) -> None:
    print(f"\n[{kind}]")
    vider()
    clock, ids, hasher, generator = RealClock(), UuidGenerator(), Argon2PasswordHasher(), RandomTokenGenerator()
    mdp_a, mdp_b = generator.new_token(), generator.new_token()  # tirés, jamais en dur

    with persistence(kind) as p:
        register = RegisterAccount(p.accounts, hasher, clock, ids)
        a = register.execute("A@exemple.test", mdp_a)
        b = register.execute("b@exemple.test", mdp_b)
        check(f"{kind}: compte créé, courriel normalisé", a.email == "a@exemple.test")
        check(f"{kind}: courriel déjà pris → refus",
              raises(EmailAlreadyUsedError, lambda: register.execute("a@exemple.test", mdp_a)))
        stored = scalar("SELECT password_hash FROM accounts WHERE id = %s", (a.id,))
        check(f"{kind}: le mot de passe est stocké en Argon2id", stored.startswith("$argon2id$"))
        check(f"{kind}: aucun mot de passe en clair dans la table des comptes",
              scalar("SELECT COUNT(*) FROM accounts WHERE accounts::text LIKE %s OR accounts::text LIKE %s",
                     (f"%{mdp_a}%", f"%{mdp_b}%")) == 0)

        def log_in(email: str, password: str):
            return LogIn(p.accounts, hasher, p.tokens, p.attempts, generator, clock, ids, KEY,
                         factors=p.factors, setting=sf.FACULTATIF) \
                .execute(email, password, timedelta(hours=1))

        resolve = ResolveIdentity(p.tokens, clock, KEY)
        session = log_in("a@exemple.test", mdp_a)
        check(f"{kind}: connexion → session résolue en identité", resolve.execute(session.value, SESSION) == CurrentUser(a.id))
        check(f"{kind}: une session ne vaut pas jeton porteur", resolve.execute(session.value, BEARER) is None)
        issued = IssueBearerToken(p.tokens, generator, clock, KEY).execute(session.value, timedelta(hours=1))
        check(f"{kind}: jeton porteur depuis la session récente → identité", resolve.execute(issued.value, BEARER) == CurrentUser(a.id))
        check(f"{kind}: un jeton porteur ne vaut pas session", resolve.execute(issued.value, SESSION) is None)
        check(f"{kind}: le jeton n'est pas en clair en base (empreinte seule)",
              scalar("SELECT COUNT(*) FROM auth_tokens WHERE token_hash = %s", (issued.value,)) == 0
              and scalar("SELECT COUNT(*) FROM auth_tokens WHERE length(token_hash) = 64") == 2)
        check(f"{kind}: mauvais mot de passe → refus",
              raises(InvalidCredentialsError, lambda: log_in("a@exemple.test", "mauvais mot de passe")))
        check(f"{kind}: compte inconnu → même refus",
              raises(InvalidCredentialsError, lambda: log_in("inconnu@exemple.test", mdp_a)))
        for _ in range(4):
            raises(InvalidCredentialsError, lambda: log_in("inconnu@exemple.test", mdp_a))
        check(f"{kind}: sixième essai échoué → limite atteinte",
              raises(TooManyAttemptsError, lambda: log_in("inconnu@exemple.test", mdp_a)))
        check(f"{kind}: les essais sont tracés par empreinte, jamais par courriel",
              scalar("SELECT COUNT(*) FROM login_attempts WHERE subject LIKE '%%@%%'") == 0)
        LogOut(p.tokens, KEY).execute(issued.value)
        check(f"{kind}: jeton révoqué → plus d'identité", resolve.execute(issued.value, BEARER) is None)

        # --- Parcours de référence, par A.
        ia, ib = CurrentUser(a.id), CurrentUser(b.id)
        todo = CreateTodo(p.todos, clock, ids).execute(ia, {"title": "acheter du pain"})
        check(f"{kind}: create persiste et relit", p.todos.find(a.id, todo.id) is not None)
        check(f"{kind}: statut initial « à faire »", p.todos.find(a.id, todo.id).done is False)
        items = ListTodos(p.todos).execute(ia)
        check(f"{kind}: list = 1 élément, bon libellé", len(items) == 1 and items[0]["title"] == "acheter du pain")
        ToggleTodo(p.todos, clock).execute(ia, todo.id)
        check(f"{kind}: toggle persisté (faite)", p.todos.find(a.id, todo.id).done is True)

        # --- Cloisonnement : B a son todo, A ne le voit ni ne le touche.
        todo_b = CreateTodo(p.todos, clock, ids).execute(ib, {"title": "todo de B"})
        check(f"{kind}: A liste son todo et pas celui de B",
              [i["id"] for i in ListTodos(p.todos).execute(ia)] == [todo.id])
        check(f"{kind}: B liste son todo et pas celui de A",
              [i["id"] for i in ListTodos(p.todos).execute(ib)] == [todo_b.id])
        check(f"{kind}: le port ne rend pas à A le todo de B", p.todos.find(a.id, todo_b.id) is None)
        for name, attempt in (
            ("lire", lambda: GetTodo(p.todos).execute(ia, todo_b.id)),
            ("basculer", lambda: ToggleTodo(p.todos, clock).execute(ia, todo_b.id)),
            ("supprimer", lambda: DeleteTodo(p.todos).execute(ia, todo_b.id)),
        ):
            check(f"{kind}: A ne peut pas {name} le todo de B (introuvable)", raises(TodoNotFoundError, attempt))
        p.todos.delete(a.id, todo_b.id)  # appel direct du port, sans cas d'usage
        check(f"{kind}: delete du port avec le mauvais propriétaire ne supprime rien",
              p.todos.find(b.id, todo_b.id) is not None)
        # Écriture directe d'un todo de même identifiant par A : ni modifié, ni réattribué.
        p.todos.save(a.id, Todo(todo_b.id, a.id, "détourné", True, todo_b.created_at, todo_b.updated_at))
        relu = p.todos.find(b.id, todo_b.id)
        check(f"{kind}: save du port ne détourne pas le todo d'autrui",
              relu is not None and relu.title == "todo de B" and relu.done is False
              and p.todos.find(a.id, todo_b.id) is None)
        check(f"{kind}: save refuse un todo dont le propriétaire n'est pas l'appelant",
              raises(ValueError, lambda: p.todos.save(a.id, todo_b)))
        check(f"{kind}: en base, chaque todo a son propriétaire",
              hors_politique("SELECT COUNT(*) FROM todos WHERE owner_id IS NULL") == 0
              and hors_politique("SELECT owner_id FROM todos WHERE id = %s", (todo_b.id,)) == b.id)

    essais_simultanes(kind, "b@exemple.test", mdp_b)

    # Nouvelle connexion/session : l'état survit.
    with persistence(kind) as p2:
        found = p2.todos.find_all(a.id)
        check(f"{kind}: persistance inter-connexion", len(found) == 1 and found[0].done is True)
        DeleteTodo(p2.todos).execute(CurrentUser(a.id), found[0].id)
        check(f"{kind}: delete → liste de A vide, todo de B intact",
              ListTodos(p2.todos).execute(CurrentUser(a.id)) == [] and len(p2.todos.find_all(b.id)) == 1)


def essais_simultanes(kind: str, email: str, bon_mdp: str) -> None:
    # Preuve de SEC-K06 sous requêtes simultanées, sur la vraie base.
    """Douze connexions fausses lancées ENSEMBLE sur le même courriel, chacune sur sa connexion :
    cinq au plus atteignent la vérification du mot de passe. Compter puis enregistrer après le
    hachage les laisserait toutes passer (chacune lirait un compteur à zéro)."""
    n = 12
    depart = threading.Barrier(n)
    verdicts: list[str] = []
    clock, ids, hasher, generator = RealClock(), UuidGenerator(), Argon2PasswordHasher(), RandomTokenGenerator()

    def essai() -> None:
        with persistence(kind) as p:
            use_case = LogIn(p.accounts, hasher, p.tokens, p.attempts, generator, clock, ids, KEY,
                         factors=p.factors, setting=sf.FACULTATIF)
            depart.wait()
            try:
                use_case.execute(email, "mauvais mot de passe", timedelta(hours=1))
                verdicts.append("accepté")
            except InvalidCredentialsError:
                verdicts.append("vérifié")
            except TooManyAttemptsError:
                verdicts.append("limité")
            except Exception as exc:
                verdicts.append(f"erreur {type(exc).__name__}")

    fils = [threading.Thread(target=essai) for _ in range(n)]
    for f in fils:
        f.start()
    for f in fils:
        f.join()
    verifies, limites = verdicts.count("vérifié"), verdicts.count("limité")
    check(f"{kind}: {n} essais simultanés → tous traités, aucune erreur ({verifies} vérifiés, {limites} limités)",
          verifies + limites == n)
    check(f"{kind}: essais simultanés → exactement cinq vérifications de mot de passe, sept refus", verifies == 5 and limites == 7)
    check(f"{kind}: essais simultanés → seuls les essais vérifiés restent comptés",
          scalar("SELECT COUNT(*) FROM login_attempts WHERE subject = %s",
                 (fingerprint(KEY, "essai:" + email),)) == verifies)
    with persistence(kind) as p:
        use_case = LogIn(p.accounts, hasher, p.tokens, p.attempts, generator, clock, ids, KEY,
                         factors=p.factors, setting=sf.FACULTATIF)
        for _ in range(5 - verifies):  # compléter jusqu'au seuil, en série
            raises(InvalidCredentialsError, lambda: use_case.execute(email, "mauvais mot de passe", timedelta(hours=1)))
        check(f"{kind}: seuil atteint → le bon mot de passe est refusé lui aussi",
              raises(TooManyAttemptsError, lambda: use_case.execute(email, bon_mdp, timedelta(hours=1))))


def second_facteur(kind: str) -> None:
    """ADR-003 sur la vraie base : chiffré au repos, activation, rejeu, usage unique, concurrence."""
    print(f"\n[{kind} : second facteur]")
    vider()
    clock, ids, generator, alea = RealClock(), UuidGenerator(), RandomTokenGenerator(), AleaDuSecondFacteur()
    ttl = timedelta(hours=1)
    with persistence(kind) as p:
        compte = RegisterAccount(p.accounts, Argon2PasswordHasher(), clock, ids) \
            .execute("f@exemple.test", generator.new_token())
        qui = CurrentUser(compte.id)

        def partielle(type_: str) -> str:
            valeur = generator.new_token()
            p.tokens.add(AccessToken(token_hash=fingerprint(KEY, valeur), account_id=compte.id, kind=type_,
                                     created_at=clock.now(), expires_at=clock.now() + sf.SESSION_PARTIELLE))
            return valeur

        enrolement = StartSecondFactorEnrolment(p.accounts, p.factors, BOX, alea, clock).execute(qui)
        secret = sf.secret_lu(enrolement["secret"])
        check(f"{kind}: le secret n'est pas en clair en base",
              scalar("SELECT COUNT(*) FROM second_factors WHERE position(%s in secret_encrypted) > 0", (secret,)) == 0
              and scalar("SELECT octet_length(secret_encrypted) FROM second_factors WHERE account_id = %s",
                         (compte.id,)) == 12 + 20 + 16)
        valeur = partielle("enrolement")
        pas = sf.pas_de(clock.now())
        codes, _session = ConfirmSecondFactorEnrolment(
            p.accounts, p.factors, p.recovery, BOX, alea, p.tokens, p.attempts, generator, clock, ids, KEY,
        ).execute(qui, valeur, sf.code_totp(secret, pas), ttl)
        check(f"{kind}: enrôlement confirmé → facteur actif, pas consommé, dix codes",
              p.factors.active(compte.id) is not None and p.factors.active(compte.id).dernier_pas == pas
              and len(codes) == 10)
        check(f"{kind}: codes de récupération sous empreinte seulement",
              scalar("SELECT COUNT(*) FROM recovery_codes WHERE account_id = %s AND length(code_hash) = 64",
                     (compte.id,)) == 10
              and scalar("SELECT COUNT(*) FROM recovery_codes WHERE code_hash = ANY(%s)",
                         ([sf.normaliser_code(c) for c in codes],)) == 0)
        check(f"{kind}: un pas déjà accepté est refusé", p.factors.accept_step(compte.id, pas) is False)
        check(f"{kind}: le pas suivant est accepté une fois",
              p.factors.accept_step(compte.id, pas + 1) is True and p.factors.accept_step(compte.id, pas + 1) is False)
        verifier = VerifySecondFactor(p.accounts, p.factors, p.recovery, BOX, p.tokens, p.attempts, generator,
                                      clock, ids, KEY)
        check(f"{kind}: code de récupération → session",
              verifier.execute(qui, partielle(MFA), codes[0], ttl).kind == SESSION)
        check(f"{kind}: code de récupération rejoué → refus",
              raises(SecondFactorRejectedError, lambda: verifier.execute(qui, partielle(MFA), codes[0], ttl)))
        check(f"{kind}: un type de jeton inconnu est refusé par la base",
              raises(psycopg.errors.CheckViolation, lambda: _jeton_de_type(compte.id, "admin")))

    # Concurrence : quatre vérifications simultanées de la MÊME session partielle, chacune avec un
    # code de récupération différent et juste : une seule ouvre une session. (Quatre : avec l'échec
    # déjà compté, une cinquième atteindrait le seuil du verrouillage, éprouvé ailleurs.)
    valeur = None
    with persistence(kind) as p:
        valeur = generator.new_token()
        p.tokens.add(AccessToken(token_hash=fingerprint(KEY, valeur), account_id=compte.id, kind=MFA,
                                 created_at=clock.now(), expires_at=clock.now() + sf.SESSION_PARTIELLE))
    n = 4
    depart = threading.Barrier(n)
    verdicts: list[str] = []

    def essai(code: str) -> None:
        with persistence(kind) as p:
            cas = VerifySecondFactor(p.accounts, p.factors, p.recovery, BOX, p.tokens, p.attempts, generator,
                                     clock, ids, KEY)
            depart.wait()
            try:
                cas.execute(CurrentUser(compte.id), valeur, code, ttl)
                verdicts.append("ouvert")
            except SecondFactorRejectedError:
                verdicts.append("refusé")
            except Exception as exc:
                verdicts.append(f"erreur {type(exc).__name__}")

    fils = [threading.Thread(target=essai, args=(c,)) for c in codes[1:1 + n]]
    for f in fils:
        f.start()
    for f in fils:
        f.join()
    check(f"{kind}: {n} vérifications simultanées d'une session partielle → une seule ouvre ({verdicts})",
          verdicts.count("ouvert") == 1 and verdicts.count("refusé") == n - 1)


def _jeton_de_type(account_id: str, type_: str) -> None:
    with psycopg.connect(dsn()) as conn:
        conn.execute("INSERT INTO auth_tokens (token_hash, account_id, kind, created_at, expires_at) "
                     "VALUES (%s, %s, %s, now(), now())", ("0" * 64, account_id, type_))


def seconde_barriere_au_catalogue() -> None:
    """Comparateur : le schéma migré, lu dans le catalogue de PostgreSQL, et non les fichiers."""
    print("\n[seconde barrière : schéma migré]")
    tables = [t for (t,) in psycopg.connect(dsn()).execute(
        "SELECT DISTINCT c.table_name FROM information_schema.columns c "
        "JOIN information_schema.tables t USING (table_schema, table_name) "
        "WHERE c.table_schema = current_schema() AND c.column_name = 'owner_id' AND t.table_type = 'BASE TABLE'"
        " ORDER BY 1").fetchall()]
    check("les tables à propriétaire du schéma migré sont celles que lit la règle R1 de verify",
          tables == ["todos"])
    for t in tables:
        check(f"{t} : ENABLE et FORCE ROW LEVEL SECURITY",
              scalar("SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid = %s::regclass", (t,)))
        politiques = psycopg.connect(dsn()).execute(
            "SELECT policyname, permissive, roles::text, cmd, qual, with_check FROM pg_policies "
            "WHERE schemaname = current_schema() AND tablename = %s", (t,)).fetchall()
        attendue = "((owner_id)::text = (todo_proprietaire())::text)"
        check(f"{t} : une seule politique, pour tous et toute commande, lecture et écriture au propriétaire",
              len(politiques) == 1 and politiques[0][1] == "PERMISSIVE" and politiques[0][2] == "{public}"
              and politiques[0][3] == "ALL" and politiques[0][4] == attendue and politiques[0][5] == attendue)
        if len(politiques) != 1 or politiques[0][4] != attendue:
            print(f"    relevé : {politiques}")
        check(f"{t} : un déclencheur BEFORE TRUNCATE refuse (todo_refuser_truncate)", scalar(
            "SELECT COUNT(*) FROM pg_trigger WHERE tgrelid = %s::regclass AND NOT tgisinternal AND tgenabled <> 'D' "
            "AND (tgtype & 32) <> 0 AND (tgtype & 2) <> 0 AND tgfoid = 'todo_refuser_truncate'::regproc", (t,)) == 1)
    check("todo_proprietaire() : ni SECURITY DEFINER, lit la variable de transaction",
          scalar("SELECT NOT prosecdef AND prosrc LIKE %s FROM pg_proc WHERE proname = 'todo_proprietaire'",
                 ("%current_setting('todo.owner_id', true)%",)))
    check("le login n'est pas dispensé de la politique (BYPASSRLS)",
          scalar("SELECT NOT rolbypassrls AND NOT rolsuper FROM pg_roles WHERE rolname = current_user"))


def seconde_barriere_a_l_usage() -> None:
    """Des requêtes SANS filtre de propriétaire : la base seule borne ce qu'elles voient et touchent."""
    print("\n[seconde barrière : requêtes sans filtre]")
    vider()
    clock, ids = RealClock(), UuidGenerator()
    with persistence("cqrs") as p:
        register = RegisterAccount(p.accounts, Argon2PasswordHasher(), clock, ids)
        a = register.execute("ra@exemple.test", RandomTokenGenerator().new_token())
        b = register.execute("rb@exemple.test", RandomTokenGenerator().new_token())
        for titre in ("a1", "a2"):
            CreateTodo(p.todos, clock, ids).execute(CurrentUser(a.id), {"title": titre})
        CreateTodo(p.todos, clock, ids).execute(CurrentUser(b.id), {"title": "b1"})
    check("trois todos en base (deux de A, un de B)", hors_politique("SELECT COUNT(*) FROM todos") == 3)

    def sous(owner: str | None, sql: str, params: tuple = ()):
        """Une requête dans une transaction déclarée au nom de `owner` (ou sans propriétaire), annulée."""
        with psycopg.connect(dsn()) as conn:
            if owner is not None:
                conn.execute("SELECT set_config('todo.owner_id', %s, true)", (owner,))
            cur = conn.execute(sql, params)
            valeur = cur.fetchone()[0] if cur.description else cur.rowcount
            conn.rollback()
            return valeur

    def refuse(owner: str | None, sql: str, params: tuple = ()) -> bool:
        return raises(psycopg.errors.InsufficientPrivilege, lambda: sous(owner, sql, params))

    check("sans propriétaire déclaré : aucune ligne visible", sous(None, "SELECT COUNT(*) FROM todos") == 0)
    check("propriétaire vide : aucune ligne visible", sous("", "SELECT COUNT(*) FROM todos") == 0)
    check("sans propriétaire déclaré : aucune insertion", refuse(
        None, "INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) "
              "VALUES ('x', %s, 't', false, now(), now())", (a.id,)))
    check("sous A, SELECT sans filtre : les deux todos de A seulement",
          sous(a.id, "SELECT COUNT(*) FROM todos") == 2
          and sous(a.id, "SELECT COUNT(*) FROM todos WHERE owner_id = %s", (b.id,)) == 0)
    check("sous A, UPDATE sans filtre : deux lignes, celles de A", sous(a.id, "UPDATE todos SET done = true") == 2)
    check("sous A, DELETE sans filtre : deux lignes, celles de A", sous(a.id, "DELETE FROM todos") == 2)
    check("sous A, écrire une ligne au nom de B : refusé", refuse(
        a.id, "INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) "
              "VALUES ('x', %s, 't', false, now(), now())", (b.id,)))
    check("sous A, donner ses todos à B : refusé", refuse(a.id, "UPDATE todos SET owner_id = %s", (b.id,)))
    check("TRUNCATE refusé, même sous un propriétaire", refuse(a.id, "TRUNCATE todos"))
    check("rien n'a changé : trois todos, B a toujours le sien",
          hors_politique("SELECT COUNT(*) FROM todos") == 3
          and hors_politique("SELECT COUNT(*) FROM todos WHERE owner_id = %s AND NOT done", (b.id,)) == 1)
    with psycopg.connect(dsn()) as conn:
        conn.execute("SELECT set_config('todo.owner_id', %s, true)", (a.id,))
        conn.commit()
        reste = conn.execute("SELECT COALESCE(current_setting('todo.owner_id', true), '')").fetchone()[0]
    check("le propriétaire déclaré ne survit pas à sa transaction (connexion réutilisée)", reste == "")
    for kind in ("cqrs", "orm"):
        with persistence(kind) as p:
            check(f"{kind}: le port déclare son propriétaire (A relit ses deux todos, B le sien)",
                  len(p.todos.find_all(a.id)) == 2 and len(p.todos.find_all(b.id)) == 1)
            p.todos.save(a.id, Todo("partage", a.id, "de A", False, clock.now(), clock.now()))
            p.todos.save(b.id, Todo("partage", b.id, "de B", False, clock.now(), clock.now()))
            relu = p.todos.find(a.id, "partage")
            check(f"{kind}: même identifiant écrit par B : ni modifié, ni réattribué, sans erreur",
                  relu is not None and relu.title == "de A" and p.todos.find(b.id, "partage") is None)
            p.todos.delete(a.id, "partage")
    vider()


def adoption() -> None:
    """`app.accounts adopt` : la seule commande qui lève FORCE, dans sa transaction (ADR-004 §4)."""
    print("\n[seconde barrière : adoption des todos sans propriétaire]")
    from app import accounts
    vider()
    clock, ids = RealClock(), UuidGenerator()
    with persistence("cqrs") as p:
        a = RegisterAccount(p.accounts, Argon2PasswordHasher(), clock, ids) \
            .execute("adopte@exemple.test", RandomTokenGenerator().new_token())
    with psycopg.connect(dsn()) as conn:  # un todo d'avant la migration des comptes
        conn.execute("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY")
        conn.execute("INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) "
                     "VALUES ('orphelin', NULL, 'ancien', false, now(), now())")
        conn.execute("ALTER TABLE todos FORCE ROW LEVEL SECURITY")
    with persistence("cqrs") as p:
        check("un todo sans propriétaire n'est visible de personne", p.todos.find_all(a.id) == [])
    check("adopt rattache le todo sans propriétaire", accounts.adopt("adopte@exemple.test") == 0)
    with persistence("orm") as p:
        check("le todo adopté est relu par son propriétaire", [t.id for t in p.todos.find_all(a.id)] == ["orphelin"])
    check("après adopt, la table est toujours sous FORCE ROW LEVEL SECURITY",
          scalar("SELECT relforcerowsecurity FROM pg_class WHERE oid = 'todos'::regclass"))
    vider()


def identite_deleguee(kind: str) -> None:
    """ADR-006 : compte désigné par (émetteur, sujet), sans mot de passe ni index ; jamais retrouvé
    par le courriel ; demandes d'authentification à usage unique, rangées en empreinte."""
    print(f"\n[{kind}: identité déléguée]")
    vider()
    from app.application.identity.log_in_delegated import LogInDelegated
    from app.domain.identity.account import Account
    from app.domain.identity.external_identity import ExternalIdentity
    clock, ids = RealClock(), UuidGenerator()
    with persistence(kind) as p:
        interne = RegisterAccount(p.accounts, Argon2PasswordHasher(), clock, ids) \
            .execute("alice@exemple.test", RandomTokenGenerator().new_token())
        issued = LogInDelegated(p.accounts, p.tokens, RandomTokenGenerator(), clock, ids, KEY).execute(
            ExternalIdentity.of("https://sso.exemple.test", "sujet-1", "alice@exemple.test"), timedelta(hours=1))
        check(f"{kind}: le compte délégué n'est pas le compte interne au même courriel", issued.account_id != interne.id)
        check(f"{kind}: le courriel retrouve le compte interne, jamais le délégué",
              p.accounts.find_by_email("alice@exemple.test").id == interne.id)
        relu = p.accounts.find_by_external("https://sso.exemple.test", "sujet-1")
        check(f"{kind}: le compte délégué se retrouve par (émetteur, sujet), sans mot de passe",
              relu is not None and relu.id == issued.account_id and relu.password_hash is None)
        check(f"{kind}: (émetteur, sujet) unique", p.accounts.add_external(
            Account(ids.uuid(), "autre@exemple.test", None, clock.now()), "https://sso.exemple.test", "sujet-1") is False)
        check(f"{kind}: la session du compte délégué se résout", ResolveIdentity(p.tokens, clock, KEY)
              .execute(issued.value, SESSION) is not None)
    check("un compte hybride (externe avec mot de passe) est refusé par la base", raises(Exception, lambda: scalar(
        "INSERT INTO accounts (id, email, password_hash, created_at, external_issuer, external_subject) "
        "VALUES ('hybride', 'h@exemple.test', 'x', '2026-01-01T00:00:00Z', 'https://sso', 'h') RETURNING id")))
    check("aucune empreinte de mot de passe ni index pour un compte délégué", scalar(
        "SELECT COUNT(*) FROM accounts WHERE external_subject IS NOT NULL "
        "AND (password_hash IS NOT NULL OR email_index IS NOT NULL)") == 0)

    # Demandes d'authentification sur la vraie table : état en empreinte, usage unique.
    from urllib.parse import parse_qs, urlsplit

    from app.adapter.identity.oidc import (
        OidcClient,
        OidcConfig,
        OidcRequestError,
        state_digest,
    )
    client = OidcClient(OidcConfig("https://sso.exemple.test", "c", "s", "https://kit.exemple.test/cb"))
    client._decouverte = {"issuer": "https://sso.exemple.test", "authorization_endpoint": "https://sso.exemple.test/a",
                          "token_endpoint": "https://sso.exemple.test/t", "jwks_uri": "https://sso.exemple.test/k"}
    client.decouverte = lambda: client._decouverte
    with psycopg.connect(dsn()) as conn:
        state = parse_qs(urlsplit(client.start(conn, clock.now())).query)["state"][0]
        check("la demande est rangée sous l'empreinte de l'état, jamais l'état", scalar(
            "SELECT COUNT(*) FROM oidc_requests WHERE state_digest = %s", (state_digest(state),)) == 1 and scalar(
            "SELECT COUNT(*) FROM oidc_requests WHERE state_digest = %s", (state,)) == 0)
        client._json = lambda requete: (_ for _ in ()).throw(OidcRequestError("échange simulé refusé"))
        raises(Exception, lambda: client.finish(conn, "code", state, clock.now()))
        check("la demande est consommée au premier retour, même refusé", scalar(
            "SELECT COUNT(*) FROM oidc_requests") == 0)
        check("un retour rejoué est refusé", raises(OidcRequestError, lambda: client.finish(conn, "code", state, clock.now())))
    vider()


def interchangeabilite() -> None:
    """Ce qu'un adaptateur écrit, l'autre le lit : même schéma, mêmes ports."""
    print("\n[cqrs ↔ orm]")
    vider()
    clock, ids = RealClock(), UuidGenerator()
    with persistence("cqrs") as p:
        account = RegisterAccount(p.accounts, Argon2PasswordHasher(), clock, ids) \
            .execute("c@exemple.test", RandomTokenGenerator().new_token())
        todo = CreateTodo(p.todos, clock, ids).execute(CurrentUser(account.id), {"title": "écrit par cqrs"})
    with persistence("orm") as p:
        check("orm relit le compte et le todo écrits par cqrs",
              p.accounts.find_by_email("c@exemple.test") is not None
              and [t.id for t in p.todos.find_all(account.id)] == [todo.id])
        ToggleTodo(p.todos, clock).execute(CurrentUser(account.id), todo.id)
    with persistence("cqrs") as p:
        check("cqrs relit la bascule faite par orm", p.todos.find(account.id, todo.id).done is True)
    vider()


login_sans_privilege()
outil_de_migration()
seconde_barriere_au_catalogue()
run("cqrs")
run("orm")
seconde_barriere_a_l_usage()
adoption()
second_facteur("cqrs")
second_facteur("orm")
identite_deleguee("cqrs")
identite_deleguee("orm")
interchangeabilite()

print(f"\nintegration: {'🟢' if failures == 0 else '🔴'} ({assertions} assertions, {failures} échecs)")
sys.exit(1 if failures else 0)
