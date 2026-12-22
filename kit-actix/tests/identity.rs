//! Tests des cas d'usage de l'identité avec des faux en mémoire (aucune base, aucun Argon2).
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Mutex;

use todo::application::identity::{GetAccount, IssueBearerToken, LogIn, LogInExternal, LogOut, RegisterAccount, ResolveIdentity};
use todo::application::Error;
use todo::domain::identity::{
    Account, AccountRecord, AccountRepository, CurrentUser, Email, ExternalIdentity, Lock, Locked, PasswordHasher,
    TokenGenerator, TokenKind, TokenRepository, BEARER_TTL_S, SESSION_TTL_S,
};
use todo::domain::second_facteur::{Reglage, SecondFactor, SecondFactorRepository, SESSION_RECENTE_S};
use todo::domain::{Clock, IdGenerator, RepoError};

/// Aucun facteur enrôlé (second facteur suspendu dans ces tests).
struct AucunFacteur;
impl SecondFactorRepository for AucunFacteur {
    async fn active(&self, _: &str) -> Result<Option<SecondFactor>, RepoError> { Ok(None) }
    async fn pending(&self, _: &str) -> Result<Option<SecondFactor>, RepoError> { Ok(None) }
    async fn open_enrolment(&self, _: &SecondFactor) -> Result<(), RepoError> { Ok(()) }
    async fn activate(&self, _: &str, _: i64, _: i64, _: i64) -> Result<bool, RepoError> { Ok(false) }
    async fn accept_step(&self, _: &str, _: i64) -> Result<bool, RepoError> { Ok(false) }
    async fn replace_codes(&self, _: &str, _: &[String], _: i64) -> Result<(), RepoError> { Ok(()) }
    async fn use_code(&self, _: &str, _: &[String], _: i64) -> Result<bool, RepoError> { Ok(false) }
    async fn delete(&self, _: &str) -> Result<bool, RepoError> { Ok(false) }
}

#[derive(Default)]
struct Comptes {
    lignes: Mutex<Vec<(Account, Option<String>, Option<(String, String)>)>>,
    essais: Mutex<HashMap<String, (Lock, i64)>>,
}
impl AccountRepository for Comptes {
    async fn find_by_email(&self, email: &Email) -> Result<Option<AccountRecord>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|l| l.0.email() == email && l.2.is_none())
            .map(|l| AccountRecord { account: l.0.clone(), password_hash: l.1.clone() }))
    }
    async fn find(&self, id: &str) -> Result<Option<Account>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|l| l.0.id() == id).map(|l| l.0.clone()))
    }
    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        let avant = l.len();
        l.retain(|x| x.0.id() != id);
        Ok(l.len() < avant)
    }
    async fn insert(&self, account: &Account, hash: &str) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        if l.iter().any(|x| x.0.email() == account.email() && x.2.is_none()) {
            return Ok(false);
        }
        l.push((account.clone(), Some(hash.into()), None));
        Ok(true)
    }
    async fn find_or_create_external(&self, ext: &ExternalIdentity, candidate: &Account) -> Result<Account, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        let cle = Some((ext.issuer().to_string(), ext.subject().to_string()));
        if let Some(x) = l.iter().find(|x| x.2 == cle) {
            return Ok(x.0.clone());
        }
        l.push((candidate.clone(), None, cle));
        Ok(candidate.clone())
    }
    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError> {
        let mut e = self.essais.lock().unwrap();
        let (lock, last) = e.get(subject).copied().unwrap_or_default();
        let r = lock.aged(last, now).reserve(now);
        if let Ok(n) = r {
            e.insert(subject.to_string(), (n, now));
        }
        Ok(r)
    }
    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError> {
        self.essais.lock().unwrap().remove(subject);
        Ok(())
    }
}

#[derive(Default)]
pub struct Jetons {
    pub lignes: Mutex<HashMap<String, (TokenKind, String, i64, i64)>>,
}
impl TokenRepository for Jetons {
    async fn insert(&self, digest: &str, kind: TokenKind, account_id: &str, now: i64, exp: i64) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().insert(digest.into(), (kind, account_id.into(), exp, now));
        Ok(())
    }
    async fn resolve(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<CurrentUser>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(digest).filter(|(k, _, exp, _)| *k == kind && *exp > now)
            .map(|(_, id, _, _)| CurrentUser::new(id.clone()).unwrap()))
    }
    async fn consume(&self, digest: &str, kind: TokenKind, now: i64) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        if l.get(digest).is_some_and(|(k, _, exp, _)| *k == kind && *exp > now) {
            l.remove(digest);
            return Ok(true);
        }
        Ok(false)
    }
    async fn issued_at(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<i64>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(digest).filter(|(k, _, exp, _)| *k == kind && *exp > now).map(|v| v.3))
    }
    async fn revoke(&self, digest: &str) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().remove(digest);
        Ok(())
    }
    async fn revoke_all(&self, id: &str) -> Result<u64, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        let avant = l.len();
        l.retain(|_, v| v.1 != id);
        Ok((avant - l.len()) as u64)
    }
}

/// « Hachage » lisible, et compteur de vérifications (réelles ou factices).
#[derive(Default)]
struct Hacheur {
    verifications: AtomicU32,
}
impl PasswordHasher for Hacheur {
    async fn hash(&self, p: &str) -> Result<String, RepoError> {
        Ok(format!("h:{p}"))
    }
    async fn verify(&self, p: &str, h: &str) -> bool {
        self.verifications.fetch_add(1, Ordering::SeqCst);
        h == format!("h:{p}")
    }
    async fn verify_dummy(&self, _p: &str) {
        self.verifications.fetch_add(1, Ordering::SeqCst);
    }
}

struct Gen(AtomicU32);
impl TokenGenerator for Gen {
    fn new_secret(&self) -> String {
        format!("secret-{}", self.0.fetch_add(1, Ordering::SeqCst))
    }
    fn digest(&self, s: &str) -> String {
        format!("d:{s}")
    }
}

struct Horloge(i64);
impl Clock for Horloge {
    fn now(&self) -> String {
        "2026-01-01T00:00:00Z".into()
    }
    fn unix(&self) -> i64 {
        self.0
    }
    fn dans(&self, _: i64) -> String {
        self.now()
    }
}
struct Ids(AtomicU32);
impl IdGenerator for Ids {
    fn uuid(&self) -> String {
        format!("id-{}", self.0.fetch_add(1, Ordering::SeqCst))
    }
}

const MDP: &str = "un mot de passe solide";

struct Banc {
    comptes: Comptes,
    jetons: Jetons,
    hacheur: Hacheur,
    gen: Gen,
    ids: Ids,
}
impl Banc {
    fn new() -> Self {
        Self { comptes: Comptes::default(), jetons: Jetons::default(), hacheur: Hacheur::default(), gen: Gen(AtomicU32::new(0)), ids: Ids(AtomicU32::new(0)) }
    }
    async fn inscrire(&self, email: &str) -> Result<Account, Error> {
        RegisterAccount { accounts: &self.comptes, hasher: &self.hacheur, ids: &self.ids, clock: &Horloge(0) }.execute(email, MDP).await
    }
    async fn connecter(&self, email: &str, mdp: &str, now: i64) -> Result<(Account, todo::domain::identity::IssuedToken), Error> {
        // Second facteur suspendu ici : ces tests portent sur le mot de passe (tests/second_facteur.rs
        // porte le reste).
        LogIn {
            accounts: &self.comptes,
            hasher: &self.hacheur,
            tokens: &self.jetons,
            generator: &self.gen,
            clock: &Horloge(now),
            factors: &AucunFacteur,
            reglage: Reglage::Suspendu,
            exige_pour: |_| false,
        }
        .execute(email, mdp)
        .await
        .map(|(a, t, _)| (a, t))
    }
    async fn resoudre(&self, secret: &str, kind: TokenKind, now: i64) -> Option<CurrentUser> {
        ResolveIdentity { tokens: &self.jetons, generator: &self.gen, clock: &Horloge(now) }.execute(secret, kind).await.unwrap()
    }
}

#[tokio::test] // @happy — inscription, connexion, session résolue, compte relu
async fn register_then_log_in_opens_a_session() {
    let b = Banc::new();
    let a = b.inscrire("Alice@Exemple.test").await.unwrap();
    let (compte, session) = b.connecter("alice@exemple.test", MDP, 100).await.unwrap();
    assert_eq!(compte.id(), a.id());
    assert_eq!(session.kind, TokenKind::Session);
    assert_eq!(session.expires_at, 100 + SESSION_TTL_S);
    let user = b.resoudre(&session.secret, TokenKind::Session, 101).await.unwrap();
    assert_eq!(GetAccount { accounts: &b.comptes }.execute(&user).await.unwrap().email().as_str(), "alice@exemple.test");
    // Échéance : la session n'ouvre plus rien.
    assert!(b.resoudre(&session.secret, TokenKind::Session, 100 + SESSION_TTL_S).await.is_none());
}

#[tokio::test] // @negative — courriel déjà pris, mot de passe trop faible
async fn register_rejects_duplicates_and_weak_passwords() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    assert!(matches!(b.inscrire("A@exemple.test").await, Err(Error::Conflict(_))));
    let faible = RegisterAccount { accounts: &b.comptes, hasher: &b.hacheur, ids: &b.ids, clock: &Horloge(0) }
        .execute("b@exemple.test", "court")
        .await;
    assert!(matches!(faible, Err(Error::Validation(_))));
}

#[tokio::test] // @security SEC-K05 — compte inconnu et mauvais mot de passe : même erreur, même travail
async fn unknown_account_and_wrong_password_are_indistinguishable() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    assert!(matches!(b.connecter("inconnu@exemple.test", MDP, 0).await, Err(Error::Unauthenticated)));
    assert_eq!(b.hacheur.verifications.load(Ordering::SeqCst), 1, "un compte inconnu paie une vérification factice");
    assert!(matches!(b.connecter("a@exemple.test", "mauvais mot de passe", 0).await, Err(Error::Unauthenticated)));
    assert_eq!(b.hacheur.verifications.load(Ordering::SeqCst), 2);
}

#[tokio::test] // @security SEC-K07 — entrée hors bornes : refusée sans hachage
async fn out_of_bounds_input_costs_nothing() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    assert!(matches!(b.connecter("a@exemple.test", &"x".repeat(129), 0).await, Err(Error::Unauthenticated)));
    assert!(matches!(b.connecter("pas-un-courriel", MDP, 0).await, Err(Error::Unauthenticated)));
    assert_eq!(b.hacheur.verifications.load(Ordering::SeqCst), 0);
}

#[tokio::test] // @security SEC-K06 — verrouillage croissant ; le bon mot de passe ne passe pas pendant le verrou
async fn lock_after_five_failures_then_doubles() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    for _ in 0..5 {
        assert!(matches!(b.connecter("a@exemple.test", "mauvais mot de passe", 1000).await, Err(Error::Unauthenticated)));
    }
    assert!(matches!(b.connecter("a@exemple.test", MDP, 1000).await, Err(Error::Locked(60))));
    assert_eq!(b.hacheur.verifications.load(Ordering::SeqCst), 5, "aucune vérification pendant le verrou");
    // Verrou échu : un nouvel échec reverrouille pour le double.
    assert!(matches!(b.connecter("a@exemple.test", "mauvais mot de passe", 1060).await, Err(Error::Unauthenticated)));
    assert!(matches!(b.connecter("a@exemple.test", MDP, 1061).await, Err(Error::Locked(119))));
    // Après le verrou, le bon mot de passe passe et remet le compteur à zéro.
    assert!(b.connecter("a@exemple.test", MDP, 1180).await.is_ok());
    assert!(matches!(b.connecter("a@exemple.test", "mauvais mot de passe", 1181).await, Err(Error::Unauthenticated)));
    assert!(b.connecter("a@exemple.test", MDP, 1181).await.is_ok());
}

#[tokio::test] // @security SEC-K06 — un courriel inconnu se verrouille comme un compte : le verrou ne dit pas qui a un compte
async fn unknown_email_locks_like_an_existing_account() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    for email in ["a@exemple.test", "inconnu@exemple.test"] {
        for _ in 0..5 {
            assert!(matches!(b.connecter(email, "mauvais mot de passe", 0).await, Err(Error::Unauthenticated)));
        }
        assert!(matches!(b.connecter(email, MDP, 0).await, Err(Error::Locked(60))), "{email}");
    }
    // Le sujet est l'empreinte du courriel, jamais le courriel.
    assert!(b.comptes.essais.lock().unwrap().keys().all(|k| k.starts_with("d:") ));
}

#[tokio::test] // @edge — les échecs sont oubliés après un jour sans essai
async fn failures_are_forgotten_after_a_quiet_day() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    for _ in 0..4 {
        let _ = b.connecter("a@exemple.test", "mauvais mot de passe", 0).await;
    }
    let jour = todo::domain::identity::ATTEMPTS_FORGOTTEN_AFTER_S;
    for _ in 0..4 {
        assert!(matches!(b.connecter("a@exemple.test", "mauvais mot de passe", jour).await, Err(Error::Unauthenticated)));
    }
    assert!(b.connecter("a@exemple.test", MDP, jour).await.is_ok());
}

#[tokio::test] // @security SEC-K04 — sessions et jetons porteurs ne sont pas interchangeables
async fn session_and_bearer_are_not_interchangeable() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    let (compte, session) = b.connecter("a@exemple.test", MDP, 0).await.unwrap();
    let jeton = IssueBearerToken { tokens: &b.jetons, generator: &b.gen, clock: &Horloge(0) }
        .execute(&compte.as_current_user(), &session.secret)
        .await
        .unwrap();
    assert_eq!(jeton.expires_at, BEARER_TTL_S);
    assert!(b.resoudre(&session.secret, TokenKind::Bearer, 1).await.is_none());
    assert!(b.resoudre(&jeton.secret, TokenKind::Session, 1).await.is_none());
    assert!(b.resoudre(&jeton.secret, TokenKind::Bearer, 1).await.is_some());
}

#[tokio::test] // @security SEC-K24 — jeton porteur depuis une session récente seulement
async fn bearer_only_from_a_recent_session() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    let (compte, session) = b.connecter("a@exemple.test", MDP, 0).await.unwrap();
    let a = compte.as_current_user();
    let uc = |now| IssueBearerToken { tokens: &b.jetons, generator: &b.gen, clock: Box::leak(Box::new(Horloge(now))) };
    assert!(uc(SESSION_RECENTE_S - 1).execute(&a, &session.secret).await.is_ok());
    assert!(matches!(uc(SESSION_RECENTE_S).execute(&a, &session.secret).await, Err(Error::Refuse(_))), "cinq minutes : trop ancienne");
    assert!(matches!(uc(0).execute(&a, "inconnue").await, Err(Error::Refuse(_))));
    let jeton = uc(0).execute(&a, &session.secret).await.unwrap();
    assert!(matches!(uc(0).execute(&a, &jeton.secret).await, Err(Error::Refuse(_))), "un jeton porteur n'en délivre pas d'autre");
}

#[tokio::test] // SEC-K03 @happy — la déconnexion révoque tout de suite
async fn log_out_revokes_immediately() {
    let b = Banc::new();
    b.inscrire("a@exemple.test").await.unwrap();
    let (_, session) = b.connecter("a@exemple.test", MDP, 0).await.unwrap();
    LogOut { tokens: &b.jetons, generator: &b.gen }.execute(&session.secret).await.unwrap();
    assert!(b.resoudre(&session.secret, TokenKind::Session, 1).await.is_none());
}

#[tokio::test] // @security SEC-K07 — un secret démesuré n'est même pas cherché
async fn oversized_secret_resolves_to_nobody() {
    let b = Banc::new();
    assert!(b.resoudre(&"x".repeat(200), TokenKind::Bearer, 0).await.is_none());
    assert!(b.resoudre("", TokenKind::Session, 0).await.is_none());
}

#[tokio::test] // @happy (identité déléguée) — même compte à chaque passage, même session
async fn external_identity_reuses_its_account() {
    let b = Banc::new();
    let ext = ExternalIdentity::new("https://sso.exemple.test/realms/kit".into(), "sujet-1".into(), "alice@exemple.test").unwrap();
    let uc = LogInExternal { accounts: &b.comptes, tokens: &b.jetons, generator: &b.gen, ids: &b.ids, clock: &Horloge(0) };
    let (premier, session) = uc.execute(&ext).await.unwrap();
    let (second, _) = uc.execute(&ext).await.unwrap();
    assert_eq!(premier.id(), second.id());
    assert!(b.resoudre(&session.secret, TokenKind::Session, 1).await.is_some());
}

#[tokio::test] // @security SEC-K09 (identité déléguée) — jamais rattachée à un compte interne par le courriel
async fn external_identity_never_takes_over_an_internal_account() {
    let b = Banc::new();
    let interne = b.inscrire("alice@exemple.test").await.unwrap();
    let ext = ExternalIdentity::new("https://sso.exemple.test/realms/kit".into(), "sujet-x".into(), "alice@exemple.test").unwrap();
    let (externe, _) = LogInExternal { accounts: &b.comptes, tokens: &b.jetons, generator: &b.gen, ids: &b.ids, clock: &Horloge(0) }
        .execute(&ext)
        .await
        .unwrap();
    assert_ne!(externe.id(), interne.id());
    // Et un compte délégué ne se connecte jamais par mot de passe.
    assert!(ExternalIdentity::new("i".into(), "s".into(), "pas-un-courriel").is_err());
}
