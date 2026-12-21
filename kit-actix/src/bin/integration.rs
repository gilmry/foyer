//! Gate `integration` — exerce les DEUX adaptateurs de persistance des todos (CQRS sqlx ET ORM
//! sea-orm) contre PostgreSQL réel, via les use-cases ET directement par le port. Prouve
//! l'interchangeabilité du port TodoRepository, le cloisonnement par propriétaire sur les deux,
//! l'identité (Argon2id en base, verrouillage sous essais simultanés), et la SECONDE BARRIÈRE du
//! cloisonnement (ADR-008, SEC-K23) : un comparateur lit le schéma migré dans le catalogue, puis des
//! requêtes SANS filtre ne voient et ne touchent que les lignes du propriétaire de la transaction.
//! Le SECOND FACTEUR en base (ADR-009) : consommations atomiques sous requêtes simultanées (pas
//! accepté, code de récupération, session partielle), secret jamais en clair, cascade, migration
//! réversible.
use std::sync::atomic::{AtomicU32, Ordering};

use futures_util::future::join_all;
use todo::adapter::identity::second_facteur::{BoiteAes, SqlxSecondFactorRepository};
use todo::adapter::identity::{Argon2Hasher, RandomTokenGenerator, SqlxAccountRepository, SqlxTokenRepository};
use todo::adapter::orm::{connect as orm_connect, OrmTodoRepository};
use todo::adapter::{connect_pool, migrations, CqrsTodoRepository, RealClock, UuidGenerator};
use todo::application::identity::{LogIn, RegisterAccount};
use todo::application::{CreateTodo, DeleteTodo, Error, GetTodo, ListTodos, ToggleTodo};
use todo::domain::identity::{CurrentUser, PasswordHasher, TokenKind, TokenRepository, FAILURES_BEFORE_LOCK};
use todo::domain::second_facteur::{BoiteASecret, Reglage, SecondFactor, SecondFactorRepository};
use todo::domain::Clock;
use todo::adapter::chiffrement::SansEffet;
use todo::domain::comptes::AccountProtege;
use todo::domain::protection::{Protecteur, Protection, SansCoffre};
use todo::domain::{RepoError, Todo, TodoProtege, TodoRepository, TodoStocke, TodoStore};

const MDP: &str = "mot de passe du gate integration";

/// Schéma propre par l'outil de migration lui-même : tout annuler (`down`), tout rejouer (`up`).
/// Le gate prouve donc aussi que chaque migration est réversible et tracée.
async fn reset_schema() {
    let pool = connect_pool().await.expect("connexion PostgreSQL");
    migrations::reset(&pool).await.expect("migrations");
}

/// Le gate se joue avec le login de la cible : un hébergeur infogéré ne donne ni superutilisateur
/// ni dispense de RLS. Un test qui ne passe qu'avec ces privilèges cache un défaut.
/// @security SEC-K22 (docs/modele-de-menaces.md).
async fn login_sans_privilege() -> u32 {
    let pool = connect_pool().await.expect("connexion PostgreSQL");
    let (nom, privilegie): (String, bool) = sqlx::query_as(
        "SELECT current_user::text, (rolsuper OR rolbypassrls OR rolcreaterole) FROM pg_roles WHERE rolname = current_user",
    )
    .fetch_one(&pool)
    .await
    .expect("lecture du rôle courant");
    if privilegie {
        eprintln!("  ✗ login « {nom} » privilégié (superutilisateur, BYPASSRLS ou CREATEROLE) : le gate se joue sans privilège");
        1
    } else {
        println!("  ✓ login « {nom} » sans privilège (ni superutilisateur, ni BYPASSRLS, ni CREATEROLE)");
        0
    }
}

struct Verifs {
    kind: &'static str,
    failures: u32,
}
impl Verifs {
    fn check(&mut self, label: &str, cond: bool) {
        if cond {
            println!("  ✓ {}: {label}", self.kind);
        } else {
            self.failures += 1;
            eprintln!("  ✗ {}: {label}", self.kind);
        }
    }
}

/// Le dépôt de comptes au niveau `clair` (anciens standards) : l'index est le courriel.
fn comptes_clairs(store: &SqlxAccountRepository) -> AccountProtege<'_, SqlxAccountRepository, SansEffet, SansCoffre> {
    AccountProtege { store, protecteur: Protecteur { niveau: Protection::Clair, chiffreur: &SansEffet, coffre: &SansCoffre, ids: &UuidGenerator, clock: &RealClock } }
}

/// Deux comptes réels (la colonne propriétaire référence la table des comptes).
async fn deux_comptes() -> (CurrentUser, CurrentUser) {
    let store = SqlxAccountRepository::new(connect_pool().await.unwrap());
    let accounts = comptes_clairs(&store);
    let hasher = Argon2Hasher::new();
    let uc = RegisterAccount { accounts: &accounts, hasher: &hasher, ids: &UuidGenerator, clock: &RealClock };
    let a = uc.execute("a@exemple.test", MDP).await.unwrap();
    let b = uc.execute("b@exemple.test", MDP).await.unwrap();
    (a.as_current_user(), b.as_current_user())
}

/// Parcours de référence et cloisonnement, sur un adaptateur quelconque du port.
/// Les deux connexions passent par le dépôt protégé, au niveau `clair` (anciens standards).
async fn run<S: TodoStore>(kind: &'static str, store: S, store2: S) -> u32 {
    let protecteur = || Protecteur { niveau: Protection::Clair, chiffreur: &SansEffet, coffre: &SansCoffre, ids: &UuidGenerator, clock: &RealClock };
    let repo = TodoProtege { store: &store, protecteur: protecteur() };
    let second = TodoProtege { store: &store2, protecteur: protecteur() };
    let mut v = Verifs { kind, failures: 0 };
    let (a, b) = deux_comptes().await;
    let clock = RealClock;
    let ids = UuidGenerator;

    let todo = CreateTodo { repo: &repo, clock: &clock, ids: &ids }.execute(&a, "acheter du pain").await.unwrap();
    v.check("create persiste et relit", repo.find(a.id(), todo.id()).await.unwrap().is_some());
    v.check("statut initial « à faire »", !repo.find(a.id(), todo.id()).await.unwrap().unwrap().done());
    let items = ListTodos { repo: &repo }.execute(&a).await.unwrap();
    v.check("list = 1 élément, bon libellé", items.len() == 1 && items[0].title() == "acheter du pain");
    ToggleTodo { repo: &repo, clock: &clock }.execute(&a, todo.id()).await.unwrap();
    v.check("toggle persisté (faite)", repo.find(a.id(), todo.id()).await.unwrap().unwrap().done());

    // Cloisonnement : B crée un todo ; A ne le voit pas, ne peut ni le lire, ni le basculer, ni le supprimer.
    let de_b = CreateTodo { repo: &repo, clock: &clock, ids: &ids }.execute(&b, "todo de B").await.unwrap();
    let liste_a = ListTodos { repo: &repo }.execute(&a).await.unwrap();
    v.check("A ne liste que son todo", liste_a.len() == 1 && liste_a[0].id() == todo.id());
    v.check("port : find du todo de B par A → rien", repo.find(a.id(), de_b.id()).await.unwrap().is_none());
    v.check("use-case : lire le todo de B → introuvable", matches!(GetTodo { repo: &repo }.execute(&a, de_b.id()).await, Err(Error::NotFound(_))));
    v.check(
        "use-case : basculer le todo de B → introuvable",
        matches!(ToggleTodo { repo: &repo, clock: &clock }.execute(&a, de_b.id()).await, Err(Error::NotFound(_))),
    );
    v.check("use-case : supprimer le todo de B → introuvable", matches!(DeleteTodo { repo: &repo }.execute(&a, de_b.id()).await, Err(Error::NotFound(_))));
    repo.delete(a.id(), de_b.id()).await.unwrap();
    v.check("port : delete par A du todo de B → sans effet", repo.find(b.id(), de_b.id()).await.unwrap().is_some());
    let detourne = Todo::new(de_b.id().into(), a.id().into(), "détourné".into(), true, todo.created_at().into(), todo.updated_at().into()).unwrap();
    repo.save(&detourne).await.unwrap();
    let relu = repo.find(b.id(), de_b.id()).await.unwrap().unwrap();
    v.check("port : save par A sur l'identifiant de B → ni réattribué, ni modifié", relu.title() == "todo de B" && !relu.done());
    v.check("A n'a toujours que son todo", repo.find_all(a.id()).await.unwrap().len() == 1);

    // Seconde instance (nouvelle connexion) : l'état survit.
    let found = second.find_all(a.id()).await.unwrap();
    v.check("persistance inter-connexion", found.len() == 1 && found[0].done());
    DeleteTodo { repo: &second }.execute(&a, found[0].id()).await.unwrap();
    v.check("delete → liste vide pour A", ListTodos { repo: &second }.execute(&a).await.unwrap().is_empty());
    v.check("le todo de B est toujours là", second.find_all(b.id()).await.unwrap().len() == 1);
    v.failures
}

/// Hacheur réel qui compte ses vérifications (réelles et factices).
struct Compteur {
    inner: Argon2Hasher,
    n: AtomicU32,
}
impl PasswordHasher for Compteur {
    async fn hash(&self, p: &str) -> Result<String, RepoError> {
        self.inner.hash(p).await
    }
    async fn verify(&self, p: &str, h: &str) -> bool {
        self.n.fetch_add(1, Ordering::SeqCst);
        self.inner.verify(p, h).await
    }
    async fn verify_dummy(&self, p: &str) {
        self.n.fetch_add(1, Ordering::SeqCst);
        self.inner.verify_dummy(p).await
    }
}

async fn identite() -> u32 {
    let mut v = Verifs { kind: "identité", failures: 0 };
    let pool = connect_pool().await.unwrap();
    let _ = deux_comptes().await;
    let (nb, argon): (i64, i64) = sqlx::query_as(
        "SELECT COUNT(*), COUNT(*) FILTER (WHERE password_hash LIKE '$argon2id$v=19$m=19456,t=2,p=1$%') FROM accounts",
    )
    .fetch_one(&pool)
    .await
    .unwrap();
    v.check("chaque compte porte une empreinte Argon2id (m=19 Mio, t=2, p=1)", nb == 2 && argon == 2);
    let fuite: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM accounts WHERE accounts::text LIKE '%' || $1 || '%'")
        .bind(MDP)
        .fetch_one(&pool)
        .await
        .unwrap();
    v.check("le mot de passe clair n'est nulle part dans la table des comptes", fuite == 0);

    // Douze connexions lancées ensemble avec un mauvais mot de passe : pas plus de vérifications
    // que le seuil, les autres trouvent le verrou posé (429).
    let store = SqlxAccountRepository::new(pool.clone());
    let accounts = comptes_clairs(&store);
    let tokens = SqlxTokenRepository::new(pool.clone());
    let hasher = Compteur { inner: Argon2Hasher::new(), n: AtomicU32::new(0) };
    let factors = SqlxSecondFactorRepository::new(pool.clone());
    let uc = LogIn {
        accounts: &accounts,
        hasher: &hasher,
        tokens: &tokens,
        generator: &RandomTokenGenerator,
        clock: &RealClock,
        factors: &factors,
        reglage: Reglage::Suspendu,
        exige_pour: |_| false,
    };
    let essais = join_all((0..12).map(|_| uc.execute("a@exemple.test", "mauvais mot de passe !"))).await;
    let refus_401 = essais.iter().filter(|r| matches!(r, Err(Error::Unauthenticated))).count();
    let refus_429 = essais.iter().filter(|r| matches!(r, Err(Error::Locked(_)))).count();
    v.check(
        &format!("12 essais simultanés : {refus_401} vérifiés (401), {refus_429} refusés sans vérification (429)"),
        refus_401 == FAILURES_BEFORE_LOCK as usize && refus_429 == 12 - FAILURES_BEFORE_LOCK as usize,
    );
    v.check("pas plus de vérifications que le seuil", hasher.n.load(Ordering::SeqCst) == FAILURES_BEFORE_LOCK);
    v.check("pendant le verrou, le bon mot de passe est refusé aussi (429)", matches!(uc.execute("a@exemple.test", MDP).await, Err(Error::Locked(_))));
    v.check("le compte B n'est pas touché", uc.execute("b@exemple.test", MDP).await.is_ok());
    let inconnu = join_all((0..8).map(|_| uc.execute("inconnu@exemple.test", "mauvais mot de passe !"))).await;
    v.check(
        "un courriel sans compte se verrouille pareil (le verrou ne révèle pas qui a un compte)",
        inconnu.iter().filter(|r| matches!(r, Err(Error::Locked(_)))).count() == 8 - FAILURES_BEFORE_LOCK as usize,
    );
    let (sujets, en_clair): (i64, i64) = sqlx::query_as(
        "SELECT COUNT(*), COUNT(*) FILTER (WHERE subject LIKE '%@%') FROM login_attempts",
    )
    .fetch_one(&pool)
    .await
    .unwrap();
    v.check("les essais ne gardent que des empreintes (aucun courriel) ; B, connecté, est oublié", sujets == 2 && en_clair == 0);
    let jetons: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM auth_tokens WHERE length(digest) = 64").fetch_one(&pool).await.unwrap();
    v.check("la session de B est conservée en empreinte SHA-256 seulement", jetons == 1);
    v.failures
}

/// Le second facteur en base, par le port et ses adaptateurs réels : chaque consommation est
/// atomique (huit requêtes simultanées, un seul succès), le secret n'est jamais en clair, tout part
/// avec le compte, et la migration 0006 se défait puis se rejoue.
/// @security SEC-K25 SEC-K24 (docs/modele-de-menaces.md).
async fn second_facteur_en_base() -> u32 {
    let mut v = Verifs { kind: "second facteur", failures: 0 };
    let pool = connect_pool().await.unwrap();
    let (a, b) = deux_comptes().await;
    let factors = SqlxSecondFactorRepository::new(pool.clone());
    let tokens = SqlxTokenRepository::new(pool.clone());
    let boite = BoiteAes::new(vec![[7u8; 32]]);
    let now = RealClock.unix();
    let clair = b"secret-totp-clair-0123";
    for compte in [&a, &b] {
        let (chiffre, cle_id) = boite.chiffrer(clair, compte.id()).unwrap();
        let facteur = SecondFactor { account_id: compte.id().to_string(), secret_chiffre: chiffre, cle_id, dernier_pas: None, actif: false, cree_le: now };
        factors.open_enrolment(&facteur).await.unwrap();
    }
    let activations = join_all((0..8).map(|_| factors.activate(a.id(), 100, now - 600, now))).await;
    v.check("huit confirmations simultanées : une seule active le facteur", activations.iter().filter(|r| matches!(r, Ok(true))).count() == 1);
    let lu = factors.active(a.id()).await.unwrap().map(|f| boite.dechiffrer(&f.secret_chiffre, &f.cle_id, a.id()));
    v.check("le secret relu se déchiffre pour son compte", lu == Some(Some(clair.to_vec())));
    let en_clair: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM second_factors WHERE position($1::bytea IN secret_encrypted) > 0")
        .bind(&clair[..])
        .fetch_one(&pool)
        .await
        .unwrap();
    v.check("le secret n'est nulle part en clair dans la table", en_clair == 0);
    let pas = join_all((0..8).map(|_| factors.accept_step(a.id(), 101))).await;
    v.check("huit vérifications simultanées du même pas : une seule acceptée (rejeu)", pas.iter().filter(|r| matches!(r, Ok(true))).count() == 1);
    v.check("un pas antérieur au dernier accepté est refusé", !factors.accept_step(a.id(), 100).await.unwrap());
    let empreintes: Vec<String> = (0..10).map(|i| format!("{i:064x}")).collect();
    factors.replace_codes(a.id(), &empreintes, now).await.unwrap();
    let un = vec![empreintes[3].clone()];
    let codes = join_all((0..8).map(|_| factors.use_code(a.id(), &un, now))).await;
    v.check("huit présentations simultanées d'un code de récupération : un seul succès", codes.iter().filter(|r| matches!(r, Ok(true))).count() == 1);
    v.check("le code d'un compte ne sert pas à un autre", !factors.use_code(b.id(), &[empreintes[4].clone()], now).await.unwrap());
    let partielle = "e".repeat(64);
    tokens.insert(&partielle, TokenKind::Mfa, a.id(), now, now + 600).await.unwrap();
    v.check("la session partielle porte sa date d'émission", tokens.issued_at(&partielle, TokenKind::Mfa, now).await.unwrap() == Some(now));
    v.check("une session partielle ne se résout pas comme une session", tokens.resolve(&partielle, TokenKind::Session, now).await.unwrap().is_none());
    let consommees = join_all((0..8).map(|_| tokens.consume(&partielle, TokenKind::Mfa, now))).await;
    v.check("huit vérifications simultanées : la session partielle n'est consommée qu'une fois", consommees.iter().filter(|r| matches!(r, Ok(true))).count() == 1);
    v.check("remise à zéro : le facteur et les codes du compte disparaissent", factors.delete(a.id()).await.unwrap() && factors.active(a.id()).await.unwrap().is_none());
    let codes_a: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM recovery_codes WHERE account_id = $1").bind(a.id()).fetch_one(&pool).await.unwrap();
    v.check("aucun code de récupération ne reste au compte remis à zéro", codes_a == 0);
    sqlx::query("DELETE FROM accounts WHERE id = $1").bind(b.id()).execute(&pool).await.unwrap();
    let restes: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM second_factors WHERE account_id = $1").bind(b.id()).fetch_one(&pool).await.unwrap();
    v.check("le compte effacé emporte son facteur (clé étrangère en cascade)", restes == 0);
    let derniere = migrations::down(&pool).await.unwrap();
    let parties: bool = sqlx::query_scalar("SELECT to_regclass('second_factors') IS NULL AND to_regclass('recovery_codes') IS NULL")
        .fetch_one(&pool)
        .await
        .unwrap();
    v.check(&format!("après down ({derniere:?}) : les tables du second facteur sont parties"), parties);
    migrations::up(&pool).await.unwrap();
    v.check("la migration se rejoue", factors.active(a.id()).await.is_ok());
    v.failures
}

/// Lecture de contrôle de la table des todos, au-dessus de la politique de ligne : `FORCE` est levé
/// DANS une transaction annulée ensuite (le login est propriétaire de la table) ; aucune autre
/// transaction ne voit la table sans `FORCE`.
async fn hors_politique(pool: &sqlx::PgPool, sql: &str, param: Option<&str>) -> i64 {
    let mut tx = pool.begin().await.unwrap();
    sqlx::query("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY").execute(&mut *tx).await.unwrap();
    let mut q = sqlx::query_scalar::<_, i64>(sql);
    if let Some(p) = param {
        q = q.bind(p);
    }
    let n = q.fetch_one(&mut *tx).await.unwrap();
    tx.rollback().await.unwrap();
    n
}

/// Une requête dans une transaction déclarée au nom de `owner` (ou sans propriétaire), annulée.
/// Rend le nombre de lignes (SELECT COUNT, ou lignes touchées), ou le code SQLSTATE du refus.
async fn sous(pool: &sqlx::PgPool, owner: Option<&str>, sql: &str, param: Option<&str>) -> Result<i64, String> {
    let mut tx = pool.begin().await.unwrap();
    if let Some(o) = owner {
        sqlx::query("SELECT set_config('todo.owner_id', $1, true)").bind(o).execute(&mut *tx).await.unwrap();
    }
    let etat = |e: sqlx::Error| e.as_database_error().and_then(|d| d.code().map(|c| c.to_string())).unwrap_or_else(|| e.to_string());
    let r = if sql.trim_start().starts_with("SELECT") {
        let mut q = sqlx::query_scalar::<_, i64>(sql);
        if let Some(p) = param {
            q = q.bind(p);
        }
        q.fetch_one(&mut *tx).await.map_err(etat)
    } else {
        let mut q = sqlx::query(sql);
        if let Some(p) = param {
            q = q.bind(p);
        }
        q.execute(&mut *tx).await.map(|r| r.rows_affected() as i64).map_err(etat)
    };
    let _ = tx.rollback().await;
    r
}

const REFUS: &str = "42501"; // insufficient_privilege : politique de ligne, ou déclencheur de TRUNCATE

/// Comparateur : le schéma migré, lu dans le catalogue de PostgreSQL, et non les fichiers.
/// @security SEC-K23 (docs/modele-de-menaces.md).
async fn seconde_barriere_au_catalogue() -> u32 {
    let mut v = Verifs { kind: "barrière", failures: 0 };
    let pool = connect_pool().await.unwrap();
    let tables: Vec<String> = sqlx::query_scalar(
        "SELECT DISTINCT c.table_name::text FROM information_schema.columns c \
         JOIN information_schema.tables t USING (table_schema, table_name) \
         WHERE c.table_schema = current_schema() AND c.column_name = 'owner_id' AND t.table_type = 'BASE TABLE' ORDER BY 1",
    )
    .fetch_all(&pool)
    .await
    .unwrap();
    v.check("les tables à propriétaire du schéma migré sont celles que lit la règle R1 de verify", tables == ["todos"]);
    let attendue = "((owner_id)::text = (todo_proprietaire())::text)";
    for t in &tables {
        let forcee: bool = sqlx::query_scalar("SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid = $1::regclass")
            .bind(t)
            .fetch_one(&pool)
            .await
            .unwrap();
        v.check(&format!("{t} : ENABLE et FORCE ROW LEVEL SECURITY"), forcee);
        let politiques: Vec<(String, String, String, String, Option<String>, Option<String>)> = sqlx::query_as(
            "SELECT policyname::text, permissive, roles::text, cmd, qual, with_check FROM pg_policies \
             WHERE schemaname = current_schema() AND tablename = $1",
        )
        .bind(t)
        .fetch_all(&pool)
        .await
        .unwrap();
        let exacte = politiques.len() == 1
            && politiques[0].1 == "PERMISSIVE"
            && politiques[0].2 == "{public}"
            && politiques[0].3 == "ALL"
            && politiques[0].4.as_deref() == Some(attendue)
            && politiques[0].5.as_deref() == Some(attendue);
        v.check(&format!("{t} : une seule politique, pour tous et toute commande, lecture et écriture au propriétaire"), exacte);
        if !exacte {
            eprintln!("    relevé : {politiques:?}");
        }
        let declencheurs: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM pg_trigger WHERE tgrelid = $1::regclass AND NOT tgisinternal AND tgenabled <> 'D' \
             AND (tgtype & 32) <> 0 AND (tgtype & 2) <> 0 AND tgfoid = 'todo_refuser_truncate'::regproc",
        )
        .bind(t)
        .fetch_one(&pool)
        .await
        .unwrap();
        v.check(&format!("{t} : un déclencheur BEFORE TRUNCATE refuse (todo_refuser_truncate)"), declencheurs == 1);
    }
    let fonction: bool = sqlx::query_scalar("SELECT NOT prosecdef AND prosrc LIKE $1 FROM pg_proc WHERE proname = 'todo_proprietaire'")
        .bind("%current_setting('todo.owner_id', true)%")
        .fetch_one(&pool)
        .await
        .unwrap();
    v.check("todo_proprietaire() : ni SECURITY DEFINER, lit la variable de transaction", fonction);
    let dispense: bool = sqlx::query_scalar("SELECT rolbypassrls OR rolsuper FROM pg_roles WHERE rolname = current_user")
        .fetch_one(&pool)
        .await
        .unwrap();
    v.check("le login n'est pas dispensé de la politique (BYPASSRLS)", !dispense);
    // La migration se défait et se rejoue : après down, la table sort de la politique. Les
    // migrations postérieures à la 0005 (second facteur) se défont d'abord.
    let mut derniere = migrations::down(&pool).await.unwrap();
    while derniere.as_ref().is_some_and(|v| *v > 5) {
        derniere = migrations::down(&pool).await.unwrap();
    }
    let sortie: bool = sqlx::query_scalar(
        "SELECT NOT relrowsecurity AND NOT relforcerowsecurity AND to_regproc('todo_proprietaire') IS NULL \
         AND to_regproc('todo_refuser_truncate') IS NULL FROM pg_class WHERE oid = 'todos'::regclass",
    )
    .fetch_one(&pool)
    .await
    .unwrap();
    v.check(&format!("après down ({derniere:?}) : la table des todos n'est plus sous politique de ligne"), sortie);
    migrations::up(&pool).await.unwrap();
    v.failures
}

/// Des requêtes SANS filtre de propriétaire : la base seule borne ce qu'elles voient et touchent.
/// Puis l'adoption (seule commande qui lève FORCE, dans sa transaction) et l'effacement d'un
/// compte (la clé étrangère emporte ses todos, la politique ne filtre pas l'intégrité référentielle).
/// @security SEC-K23 (docs/modele-de-menaces.md).
async fn seconde_barriere_a_l_usage() -> u32 {
    let mut v = Verifs { kind: "barrière", failures: 0 };
    let pool = connect_pool().await.unwrap();
    let (a, b) = deux_comptes().await;
    let protecteur = || Protecteur { niveau: Protection::Clair, chiffreur: &SansEffet, coffre: &SansCoffre, ids: &UuidGenerator, clock: &RealClock };
    let cqrs = CqrsTodoRepository::new(pool.clone());
    let repo = TodoProtege { store: &cqrs, protecteur: protecteur() };
    for (qui, titre) in [(&a, "a1"), (&a, "a2"), (&b, "b1")] {
        CreateTodo { repo: &repo, clock: &RealClock, ids: &UuidGenerator }.execute(qui, titre).await.unwrap();
    }
    v.check("trois todos en base (deux de A, un de B)", hors_politique(&pool, "SELECT COUNT(*) FROM todos", None).await == 3);
    let inserer = "INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) VALUES ('x', $1, 't', false, now(), now())";
    v.check("sans propriétaire déclaré : aucune ligne visible", sous(&pool, None, "SELECT COUNT(*) FROM todos", None).await == Ok(0));
    v.check("propriétaire vide : aucune ligne visible", sous(&pool, Some(""), "SELECT COUNT(*) FROM todos", None).await == Ok(0));
    v.check("sans propriétaire déclaré : aucune insertion", sous(&pool, None, inserer, Some(a.id())).await == Err(REFUS.into()));
    v.check(
        "sous A, SELECT sans filtre : les deux todos de A seulement",
        sous(&pool, Some(a.id()), "SELECT COUNT(*) FROM todos", None).await == Ok(2)
            && sous(&pool, Some(a.id()), "SELECT COUNT(*) FROM todos WHERE owner_id = $1", Some(b.id())).await == Ok(0),
    );
    v.check("sous A, UPDATE sans filtre : deux lignes, celles de A", sous(&pool, Some(a.id()), "UPDATE todos SET done = true", None).await == Ok(2));
    v.check("sous A, DELETE sans filtre : deux lignes, celles de A", sous(&pool, Some(a.id()), "DELETE FROM todos", None).await == Ok(2));
    v.check("sous A, écrire une ligne au nom de B : refusé", sous(&pool, Some(a.id()), inserer, Some(b.id())).await == Err(REFUS.into()));
    v.check("sous A, donner ses todos à B : refusé", sous(&pool, Some(a.id()), "UPDATE todos SET owner_id = $1", Some(b.id())).await == Err(REFUS.into()));
    v.check("TRUNCATE refusé, même sous un propriétaire", sous(&pool, Some(a.id()), "TRUNCATE todos", None).await == Err(REFUS.into()));
    v.check(
        "rien n'a changé : trois todos, B a toujours le sien",
        hors_politique(&pool, "SELECT COUNT(*) FROM todos", None).await == 3
            && hors_politique(&pool, "SELECT COUNT(*) FROM todos WHERE owner_id = $1 AND NOT done", Some(b.id())).await == 1,
    );
    let mut conn = pool.acquire().await.unwrap();
    let mut tx = sqlx::Connection::begin(&mut *conn).await.unwrap();
    sqlx::query("SELECT set_config('todo.owner_id', $1, true)").bind(a.id()).execute(&mut *tx).await.unwrap();
    tx.commit().await.unwrap();
    let reste: String = sqlx::query_scalar("SELECT COALESCE(current_setting('todo.owner_id', true), '')").fetch_one(&mut *conn).await.unwrap();
    v.check("le propriétaire déclaré ne survit pas à sa transaction (connexion réutilisée)", reste.is_empty());
    drop(conn);
    let orm = OrmTodoRepository::new(orm_connect().await.unwrap());
    for (kind, ok) in [("cqrs", port_declare(&cqrs, a.id(), b.id()).await), ("orm", port_declare(&orm, a.id(), b.id()).await)] {
        v.check(&format!("{kind}: le port déclare son propriétaire (A relit ses deux todos, B le sien)"), ok.0);
        v.check(&format!("{kind}: même identifiant écrit par B : ni modifié, ni réattribué, sans erreur"), ok.1);
    }
    let owners = cqrs.owners().await.unwrap();
    v.check("owners() retrouve les propriétaires compte par compte (A et B)", owners.len() == 2 && owners.contains(&a.id().to_string()));

    // Adoption d'un todo d'avant la migration des comptes.
    let mut tx = pool.begin().await.unwrap();
    sqlx::query("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY").execute(&mut *tx).await.unwrap();
    sqlx::query("INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) VALUES ('orphelin', NULL, 'ancien', false, now(), now())")
        .execute(&mut *tx)
        .await
        .unwrap();
    sqlx::query("ALTER TABLE todos FORCE ROW LEVEL SECURITY").execute(&mut *tx).await.unwrap();
    tx.commit().await.unwrap();
    v.check("un todo sans propriétaire n'est visible de personne", !cqrs.find_all(a.id()).await.unwrap().iter().any(|t| t.id == "orphelin"));
    let adoptes = SqlxAccountRepository::new(pool.clone()).adopt_orphans(a.id()).await.unwrap();
    v.check("adopt rattache le todo sans propriétaire", adoptes == 1);
    v.check("le todo adopté est relu par son propriétaire (sea-orm)", orm.find(a.id(), "orphelin").await.unwrap().is_some());
    let force: bool = sqlx::query_scalar("SELECT relforcerowsecurity FROM pg_class WHERE oid = 'todos'::regclass").fetch_one(&pool).await.unwrap();
    v.check("après adopt, la table est toujours sous FORCE ROW LEVEL SECURITY", force);

    // Effacement d'un compte : ses todos partent par la clé étrangère, malgré la politique.
    let avant_b = hors_politique(&pool, "SELECT COUNT(*) FROM todos WHERE owner_id = $1", Some(b.id())).await;
    sqlx::query("DELETE FROM accounts WHERE id = $1").bind(a.id()).execute(&pool).await.unwrap();
    v.check(
        "compte supprimé : ses todos partent en cascade, ceux de B restent",
        hors_politique(&pool, "SELECT COUNT(*) FROM todos WHERE owner_id = $1", Some(a.id())).await == 0
            && hors_politique(&pool, "SELECT COUNT(*) FROM todos WHERE owner_id = $1", Some(b.id())).await == avant_b
            && avant_b > 0,
    );
    v.failures
}

/// Par le port d'un adaptateur : chacun relit les siens ; un identifiant déjà pris par A, écrit par
/// B, n'est ni modifié ni réattribué, sans erreur.
async fn port_declare<S: TodoStore>(store: &S, a: &str, b: &str) -> (bool, bool) {
    let lus = store.find_all(a).await.unwrap().len() == 2 && store.find_all(b).await.unwrap().len() == 1;
    let t = |owner: &str, titre: &str| TodoStocke {
        id: "partage".into(),
        owner_id: owner.into(),
        title: titre.into(),
        done: false,
        created_at: "2026-12-20T00:00:00Z".into(),
        updated_at: "2026-12-20T00:00:00Z".into(),
    };
    store.save(&t(a, "de A")).await.unwrap();
    let ecrit_par_b = store.save(&t(b, "de B")).await.is_ok();
    let relu = store.find(a, "partage").await.unwrap();
    let ok = ecrit_par_b && relu.map(|r| r.title == "de A").unwrap_or(false) && store.find(b, "partage").await.unwrap().is_none();
    store.delete(a, "partage").await.unwrap();
    (lus, ok)
}

#[tokio::main]
async fn main() {
    let mut failures = 0u32;

    println!("\n[login]");
    failures += login_sans_privilege().await;

    println!("\n[cqrs]");
    reset_schema().await;
    let a = CqrsTodoRepository::new(connect_pool().await.unwrap());
    let b = CqrsTodoRepository::new(connect_pool().await.unwrap());
    failures += run("cqrs", a, b).await;

    println!("\n[orm]");
    reset_schema().await;
    let a = OrmTodoRepository::new(orm_connect().await.unwrap());
    let b = OrmTodoRepository::new(orm_connect().await.unwrap());
    failures += run("orm", a, b).await;

    println!("\n[seconde barrière : schéma migré]");
    reset_schema().await;
    failures += seconde_barriere_au_catalogue().await;

    println!("\n[seconde barrière : requêtes sans filtre, adoption, effacement]");
    reset_schema().await;
    failures += seconde_barriere_a_l_usage().await;

    println!("\n[second facteur en base]");
    reset_schema().await;
    failures += second_facteur_en_base().await;

    println!("\n[identité]");
    reset_schema().await;
    failures += identite().await;

    println!("\nintegration: {} ({} échecs)", if failures == 0 { "🟢" } else { "🔴" }, failures);
    std::process::exit(if failures == 0 { 0 } else { 1 });
}
