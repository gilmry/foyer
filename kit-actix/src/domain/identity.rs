//! Identité et accès — **Rust pur** (std uniquement, gate H1). Le compte, ses règles (courriel,
//! mot de passe, verrouillage croissant après échecs) et les ports que les adaptateurs
//! implémentent (comptes, jetons, hachage, aléa). Le temps est un paramètre : des secondes Unix
//! données par le port `Clock`, jamais lues ici.
//!
//! Les secrets (empreinte du mot de passe, valeur claire d'un jeton) ne vivent pas dans
//! l'agrégat [`Account`] : l'adaptateur les garde, et ils ne sortent jamais de l'API.

use super::RepoError;

pub const EMAIL_MAX: usize = 254;
pub const PASSWORD_MIN: usize = 12;
pub const PASSWORD_MAX: usize = 128;
/// Échecs tolérés : à partir du cinquième, le compte se verrouille.
pub const FAILURES_BEFORE_LOCK: u32 = 5;
/// Premier verrouillage (secondes), doublé à chaque échec supplémentaire, plafonné à une heure.
pub const LOCK_INITIAL_S: i64 = 60;
pub const LOCK_MAX_S: i64 = 3600;
/// Durée d'une session de navigateur (cookie).
pub const SESSION_TTL_S: i64 = 12 * 3600;
/// Durée d'un jeton porteur (client d'API).
pub const BEARER_TTL_S: i64 = 30 * 24 * 3600;
/// Longueur maximale d'un secret présenté : au-delà, refusé sans même calculer d'empreinte.
pub const SECRET_MAX: usize = 128;

/// Erreurs du contexte d'identité — traduites en codes HTTP par l'adaptateur.
#[derive(Debug, Clone, PartialEq)]
pub enum IdentityError {
    Validation(Vec<String>),
}

/// **Port d'identité** : l'appelant authentifié, déjà résolu par l'adaptateur HTTP et passé en
/// premier argument de chaque cas d'usage. Même nom que dans les autres kits (`CurrentUser`).
/// Il ne vient jamais du corps d'une requête.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CurrentUser {
    id: String,
}

impl CurrentUser {
    pub fn new(id: String) -> Result<Self, IdentityError> {
        if id.trim().is_empty() {
            return Err(IdentityError::Validation(vec!["Identité vide.".into()]));
        }
        Ok(Self { id })
    }
    pub fn id(&self) -> &str {
        &self.id
    }
}

/// Adresse de messagerie, normalisée en minuscules. Unique dans l'instance.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Email(String);

impl Email {
    pub fn new(raw: &str) -> Result<Self, IdentityError> {
        let v = raw.trim().to_lowercase();
        let mut parts = v.split('@');
        let (local, domain) = (parts.next().unwrap_or(""), parts.next().unwrap_or(""));
        let ok = v.chars().count() <= EMAIL_MAX
            && parts.next().is_none()
            && !local.is_empty()
            && domain.contains('.')
            && !domain.starts_with('.')
            && !domain.ends_with('.')
            && !v.chars().any(|c| c.is_whitespace() || c.is_control() || matches!(c, '<' | '>' | '"'));
        if ok {
            Ok(Self(v))
        } else {
            Err(IdentityError::Validation(vec!["Adresse de messagerie invalide.".into()]))
        }
    }
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

/// Politique de mot de passe : 12 à 128 caractères, pas un seul caractère répété. Les messages
/// ne recopient jamais la valeur reçue.
pub fn validate_password(password: &str) -> Vec<String> {
    let n = password.chars().count();
    let mut errors = Vec::new();
    if n < PASSWORD_MIN {
        errors.push(format!("Le mot de passe doit compter au moins {PASSWORD_MIN} caractères."));
    }
    if n > PASSWORD_MAX {
        errors.push(format!("Le mot de passe ne peut dépasser {PASSWORD_MAX} caractères."));
    }
    if n >= PASSWORD_MIN && password.chars().all(|c| password.starts_with(c)) {
        errors.push("Le mot de passe ne peut être un seul caractère répété.".into());
    }
    if password.chars().any(|c| c == '\0') {
        errors.push("Le mot de passe contient un caractère interdit.".into());
    }
    errors
}

/// Bornes vérifiées **avant tout travail** à la connexion : un mot de passe démesuré ou non
/// stockable est refusé sans hachage ni accès à la base.
pub fn password_within_bounds(password: &str) -> bool {
    !password.is_empty() && password.chars().count() <= PASSWORD_MAX && !password.contains('\0')
}

/// Compte (agrégat), sans aucun secret.
#[derive(Clone, Debug, PartialEq)]
pub struct Account {
    id: String,
    email: Email,
    created_at: String,
}

impl Account {
    pub fn new(id: String, email: Email, created_at: String) -> Self {
        Self { id, email, created_at }
    }
    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn email(&self) -> &Email {
        &self.email
    }
    pub fn created_at(&self) -> &str {
        &self.created_at
    }
    pub fn as_current_user(&self) -> CurrentUser {
        CurrentUser { id: self.id.clone() }
    }
}

/// Ce que l'adaptateur relit pour une connexion : le compte, l'empreinte de son mot de passe
/// (`None` pour un compte délégué à un fournisseur d'identité : il ne se connecte jamais par
/// mot de passe).
#[derive(Clone, Debug)]
pub struct AccountRecord {
    pub account: Account,
    pub password_hash: Option<String>,
}

/// Mode d'authentification de l'instance, choisi au démarrage (`TODO_IDENTITE`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IdentityMode {
    /// Mot de passe vérifié par l'application (Argon2id, verrouillage croissant).
    Internal,
    /// Authentification déléguée à un fournisseur OpenID Connect (Keycloak…).
    Delegated,
}

impl IdentityMode {
    pub fn as_str(&self) -> &'static str {
        match self {
            IdentityMode::Internal => "interne",
            IdentityMode::Delegated => "oidc",
        }
    }
}

/// Identité attestée par un fournisseur externe, **déjà vérifiée** par l'adaptateur (signature,
/// émetteur, audience, échéance, nonce). Le compte local est retrouvé par (émetteur, sujet),
/// jamais par le courriel : un fournisseur qui laisserait choisir son courriel ne doit pas
/// ouvrir le compte de quelqu'un d'autre.
#[derive(Clone, Debug, PartialEq)]
pub struct ExternalIdentity {
    issuer: String,
    subject: String,
    email: Email,
}

impl ExternalIdentity {
    pub fn new(issuer: String, subject: String, email: &str) -> Result<Self, IdentityError> {
        let mut errors = Vec::new();
        if issuer.trim().is_empty() || subject.trim().is_empty() {
            errors.push("Identité externe incomplète (émetteur ou sujet).".to_string());
        }
        if issuer.chars().count() > 255 || subject.chars().count() > 255 {
            errors.push("Identité externe trop longue.".to_string());
        }
        let email = Email::new(email);
        if email.is_err() {
            errors.push("Le fournisseur d'identité n'a pas transmis de courriel valide.".to_string());
        }
        match email {
            Ok(email) if errors.is_empty() => Ok(Self { issuer, subject, email }),
            _ => Err(IdentityError::Validation(errors)),
        }
    }
    pub fn issuer(&self) -> &str {
        &self.issuer
    }
    pub fn subject(&self) -> &str {
        &self.subject
    }
    pub fn email(&self) -> &Email {
        &self.email
    }
}

/// Délai sans essai au bout duquel les échecs passés sont oubliés (fenêtre glissante).
pub const ATTEMPTS_FORGOTTEN_AFTER_S: i64 = 24 * 3600;

/// État de verrouillage d'un **sujet de connexion** (le courriel saisi, qu'un compte existe ou
/// non) : échecs consécutifs et fin du verrou (secondes Unix). Verrouiller aussi les courriels
/// inconnus est ce qui empêche le verrou de révéler qui a un compte.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Lock {
    pub failures: u32,
    pub until: Option<i64>,
}

/// Refus d'un essai : le compte est verrouillé jusqu'à `until`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Locked {
    pub until: i64,
}

impl Lock {
    pub fn is_locked(&self, now: i64) -> bool {
        self.until.is_some_and(|u| u > now)
    }

    /// L'état vu à `now`, sachant le dernier essai à `last`. Hors verrou, les échecs sont oubliés
    /// après [`ATTEMPTS_FORGOTTEN_AFTER_S`] sans essai.
    pub fn aged(self, last: i64, now: i64) -> Lock {
        if !self.is_locked(now) && now - last >= ATTEMPTS_FORGOTTEN_AFTER_S { Lock::default() } else { self }
    }

    /// Durée du verrou après `failures` échecs : rien sous le seuil, puis 60 s doublées à chaque
    /// échec supplémentaire, plafonnées à 3600 s.
    pub fn duration(failures: u32) -> i64 {
        if failures < FAILURES_BEFORE_LOCK {
            return 0;
        }
        let rang = (failures - FAILURES_BEFORE_LOCK).min(16);
        (LOCK_INITIAL_S << rang).min(LOCK_MAX_S)
    }

    /// **Réserve** un essai avant toute vérification du mot de passe. Refusé si le compte est
    /// verrouillé ; sinon l'essai est compté comme un échec, et, s'il atteint le seuil, le verrou
    /// est posé tout de suite. Une vérification réussie remet ensuite l'état à zéro.
    ///
    /// Compter avant de vérifier, dans une écriture sérialisée par compte, c'est ce qui borne le
    /// nombre de vérifications même sous des essais simultanés : chacun reçoit son rang, et ceux
    /// qui arrivent après le seuil trouvent le verrou posé.
    pub fn reserve(self, now: i64) -> Result<Lock, Locked> {
        if let Some(until) = self.until.filter(|u| *u > now) {
            return Err(Locked { until });
        }
        let failures = self.failures.saturating_add(1);
        let d = Self::duration(failures);
        Ok(Lock { failures, until: if d > 0 { Some(now + d) } else { self.until } })
    }
}

/// Nature d'un jeton opaque. Les deux ne sont **pas** interchangeables : la valeur d'un cookie
/// présentée comme jeton porteur est refusée, et inversement.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TokenKind {
    Session,
    Bearer,
    /// Session partielle : mot de passe juste, code du second facteur attendu (ADR-009).
    Mfa,
    /// Session partielle : mot de passe juste, second facteur à enrôler (ADR-009).
    Enrolement,
}

impl TokenKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            TokenKind::Session => "session",
            TokenKind::Bearer => "bearer",
            TokenKind::Mfa => "mfa",
            TokenKind::Enrolement => "enrolement",
        }
    }
    pub fn ttl(&self) -> i64 {
        match self {
            TokenKind::Session => SESSION_TTL_S,
            TokenKind::Bearer => BEARER_TTL_S,
            TokenKind::Mfa | TokenKind::Enrolement => super::second_facteur::SESSION_PARTIELLE_S,
        }
    }
}

/// Un jeton remis une seule fois à l'appelant : sa valeur claire et son échéance.
#[derive(Clone, Debug)]
pub struct IssuedToken {
    pub secret: String,
    pub kind: TokenKind,
    pub expires_at: i64,
}

// --- Ports — implémentés par les adaptateurs ---

/// Comptes, et essais de connexion par sujet.
pub trait AccountRepository {
    async fn find_by_email(&self, email: &Email) -> Result<Option<AccountRecord>, RepoError>;
    async fn find(&self, id: &str) -> Result<Option<Account>, RepoError>;
    /// Supprime le compte ; ses todos, sessions et jetons partent avec lui (effacement).
    async fn delete(&self, id: &str) -> Result<bool, RepoError>;
    /// Insère un compte interne ; `Ok(false)` si le courriel est déjà pris.
    async fn insert(&self, account: &Account, password_hash: &str) -> Result<bool, RepoError>;
    /// Le compte lié à cette identité externe ; créé (avec `candidate`) au premier passage. Le
    /// courriel du compte suit celui que le fournisseur transmet.
    async fn find_or_create_external(&self, identity: &ExternalIdentity, candidate: &Account) -> Result<Account, RepoError>;
    /// Applique [`Lock::aged`] puis [`Lock::reserve`] à l'état du **sujet** (empreinte du courriel
    /// normalisé, jamais le courriel) **dans une écriture sérialisée** (verrou de ligne) et
    /// enregistre le résultat. Un sujet inconnu part d'un état vierge.
    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError>;
    /// Oublie les essais du sujet (connexion réussie).
    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError>;
}

/// Jetons opaques (sessions et jetons porteurs), conservés **en empreinte** seulement.
pub trait TokenRepository {
    async fn insert(&self, digest: &str, kind: TokenKind, account_id: &str, now: i64, expires_at: i64) -> Result<(), RepoError>;
    /// L'identité d'un jeton de cette nature, non échu ; `None` sinon.
    async fn resolve(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<CurrentUser>, RepoError>;
    async fn revoke(&self, digest: &str) -> Result<(), RepoError>;
    /// Consomme (supprime) le jeton de ce type s'il est valide à `now` : **atomique**, un seul
    /// succès sous des requêtes simultanées (session partielle du second facteur, ADR-009).
    async fn consume(&self, digest: &str, kind: TokenKind, now: i64) -> Result<bool, RepoError>;
    /// Date d'émission (secondes Unix) du jeton de ce type, s'il est valide à `now`.
    async fn issued_at(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<i64>, RepoError>;
    /// Révoque toutes les sessions et tous les jetons d'un compte ; rend leur nombre.
    async fn revoke_all(&self, account_id: &str) -> Result<u64, RepoError>;
}

/// Hachage lent des mots de passe (Argon2id côté adaptateur). Asynchrone : l'adaptateur calcule
/// hors du fil qui sert les requêtes.
pub trait PasswordHasher {
    async fn hash(&self, password: &str) -> Result<String, RepoError>;
    /// Vérification en temps constant ; `false` aussi pour une empreinte illisible.
    async fn verify(&self, password: &str, hash: &str) -> bool;
    /// Même travail qu'une vérification, pour un compte inconnu : la durée ne trahit rien.
    async fn verify_dummy(&self, password: &str);
}

/// Aléa et empreinte des jetons.
pub trait TokenGenerator {
    /// 256 bits tirés du générateur du système, encodés pour un en-tête ou un cookie.
    fn new_secret(&self) -> String;
    /// Empreinte conservée en base (la valeur claire ne l'est jamais).
    fn digest(&self, secret: &str) -> String;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test] // @happy
    fn email_is_normalized() {
        assert_eq!(Email::new("  Alice@Exemple.TEST ").unwrap().as_str(), "alice@exemple.test");
    }

    #[test] // @negative
    fn email_rejects_malformed() {
        for raw in ["", "alice", "a@b", "a@@b.c", "@b.c", "a@.b", "a@b.", "a b@c.d", "a\0@b.c", "<a>@b.c"] {
            assert!(Email::new(raw).is_err(), "accepté à tort : {raw:?}");
        }
        assert!(Email::new(&format!("{}@b.cd", "a".repeat(EMAIL_MAX))).is_err());
    }

    #[test] // @edge — bornes du mot de passe
    fn password_policy() {
        assert!(validate_password(&"ab".repeat(6)).is_empty());
        assert!(!validate_password("court").is_empty());
        assert!(!validate_password(&"a".repeat(20)).is_empty());
        assert!(!validate_password(&"ab".repeat(65)).is_empty());
        assert!(!validate_password("abcdefghijkl\0").is_empty());
        assert!(password_within_bounds(&"x".repeat(PASSWORD_MAX)));
        assert!(!password_within_bounds(&"x".repeat(PASSWORD_MAX + 1)));
        assert!(!password_within_bounds(""));
    }

    #[test] // @security SEC-K08 — un message d'erreur ne recopie jamais le mot de passe
    fn password_errors_never_echo_the_value() {
        let secret = "s3cr3t";
        assert!(validate_password(secret).iter().all(|m| !m.contains(secret)));
    }

    #[test] // @edge — fenêtre glissante des échecs
    fn failures_are_forgotten_after_a_quiet_day_but_never_during_a_lock() {
        let echecs = Lock { failures: 4, until: None };
        assert_eq!(echecs.aged(0, ATTEMPTS_FORGOTTEN_AFTER_S - 1), echecs);
        assert_eq!(echecs.aged(0, ATTEMPTS_FORGOTTEN_AFTER_S), Lock::default());
        let verrou = Lock { failures: 20, until: Some(2 * ATTEMPTS_FORGOTTEN_AFTER_S) };
        assert_eq!(verrou.aged(0, ATTEMPTS_FORGOTTEN_AFTER_S + 5), verrou);
    }

    #[test] // SEC-K06 @edge — durée du verrou
    fn lock_duration_doubles_then_caps() {
        assert_eq!(Lock::duration(4), 0);
        assert_eq!(Lock::duration(5), 60);
        assert_eq!(Lock::duration(6), 120);
        assert_eq!(Lock::duration(10), 1920);
        assert_eq!(Lock::duration(11), 3600);
        assert_eq!(Lock::duration(u32::MAX), 3600);
    }

    #[test] // @security SEC-K06 — le cinquième essai pose le verrou, le sixième est refusé
    fn reserve_locks_at_threshold() {
        let mut lock = Lock::default();
        for i in 1..=4 {
            lock = lock.reserve(1000).unwrap();
            assert_eq!(lock.failures, i);
            assert!(!lock.is_locked(1000));
        }
        lock = lock.reserve(1000).unwrap();
        assert_eq!(lock.until, Some(1060));
        assert_eq!(lock.reserve(1000), Err(Locked { until: 1060 }));
        // Verrou échu : un essai de plus est permis, et un nouvel échec double la durée.
        assert_eq!(lock.reserve(1060).unwrap().until, Some(1180));
    }

    #[test] // @negative
    fn current_user_is_never_empty() {
        assert!(CurrentUser::new("  ".into()).is_err());
        assert_eq!(CurrentUser::new("id-1".into()).unwrap().id(), "id-1");
    }
}
