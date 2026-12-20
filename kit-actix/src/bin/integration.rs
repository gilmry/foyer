//! Gate `integration` — exerce les DEUX adaptateurs de persistance des todos (CQRS sqlx ET ORM
//! sea-orm) contre PostgreSQL réel, via les use-cases ET directement par le port. Prouve
//! l'interchangeabilité du port TodoRepository, le cloisonnement par propriétaire sur les deux,
//! et l'identité (Argon2id en base, verrouillage sous essais simultanés).
use std::sync::atomic::{AtomicU32, Ordering};

use futures_util::future::join_all;
use todo::adapter::identity::{Argon2Hasher, RandomTokenGenerator, SqlxAccountRepository, SqlxTokenRepository};
use todo::adapter::orm::{connect as orm_connect, OrmTodoRepository};
use todo::adapter::{connect_pool, migrations, CqrsTodoRepository, RealClock, UuidGenerator};
use todo::application::identity::{LogIn, RegisterAccount};
use todo::application::{CreateTodo, DeleteTodo, Error, GetTodo, ListTodos, ToggleTodo};
use todo::domain::identity::{CurrentUser, PasswordHasher, FAILURES_BEFORE_LOCK};
use todo::adapter::chiffrement::SansEffet;
use todo::domain::comptes::AccountProtege;
use todo::domain::protection::{Protecteur, Protection, SansCoffre};
use todo::domain::{RepoError, Todo, TodoProtege, TodoRepository, TodoStore};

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
    let uc = LogIn { accounts: &accounts, hasher: &hasher, tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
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

    println!("\n[identité]");
    reset_schema().await;
    failures += identite().await;

    println!("\nintegration: {} ({} échecs)", if failures == 0 { "🟢" } else { "🔴" }, failures);
    std::process::exit(if failures == 0 { 0 } else { 1 });
}
