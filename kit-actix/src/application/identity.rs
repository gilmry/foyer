//! Cas d'usage de l'identité — **Rust pur**, génériques sur les ports du domaine
//! (`AccountRepository`, `TokenRepository`, `PasswordHasher`, `TokenGenerator`).
//!
//! Règles tenues ici, quel que soit l'adaptateur HTTP :
//! - « compte inconnu » et « mauvais mot de passe » rendent la **même** erreur, au **même** coût
//!   (un compte inconnu paie une vérification factice) ;
//! - l'essai est **réservé avant** la vérification (verrouillage croissant, voir `Lock::reserve`),
//!   par courriel saisi, qu'un compte existe ou non ;
//! - le jeton porteur ne s'obtient que depuis une session : aucun cas d'usage ne le délivre sur le
//!   seul mot de passe ;
//! - seule l'empreinte d'un jeton est confiée au port ; la valeur claire est rendue une fois.

use super::Error;
use crate::domain::identity::{
    password_within_bounds, validate_password, Account, AccountRepository, CurrentUser, Email,
    ExternalIdentity, IdentityError, IssuedToken, PasswordHasher, TokenGenerator, TokenKind, TokenRepository, SECRET_MAX,
};
use crate::domain::{Clock, IdGenerator};

/// Création d'un compte (route d'inscription, si l'instance l'ouvre, et commande d'opérateur :
/// le **même** cas d'usage).
pub struct RegisterAccount<'a, A: AccountRepository, H: PasswordHasher> {
    pub accounts: &'a A,
    pub hasher: &'a H,
    pub ids: &'a (dyn IdGenerator + Sync),
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A: AccountRepository, H: PasswordHasher> RegisterAccount<'a, A, H> {
    pub async fn execute(&self, email: &str, password: &str) -> Result<Account, Error> {
        let mut errors = Vec::new();
        let email = Email::new(email).map_err(|IdentityError::Validation(v)| errors.extend(v)).ok();
        errors.extend(validate_password(password));
        let Some(email) = email.filter(|_| errors.is_empty()) else {
            return Err(Error::Validation(errors));
        };
        let hash = self.hasher.hash(password).await?;
        let account = Account::new(self.ids.uuid(), email, self.clock.now());
        if !self.accounts.insert(&account, &hash).await? {
            return Err(Error::Conflict("Ce courriel est déjà utilisé.".into()));
        }
        Ok(account)
    }
}

/// Connexion par courriel et mot de passe : ouvre une **session** (jamais un jeton porteur).
pub struct LogIn<'a, A, H, T, G>
where
    A: AccountRepository,
    H: PasswordHasher,
    T: TokenRepository,
    G: TokenGenerator,
{
    pub accounts: &'a A,
    pub hasher: &'a H,
    pub tokens: &'a T,
    pub generator: &'a G,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A, H, T, G> LogIn<'a, A, H, T, G>
where
    A: AccountRepository,
    H: PasswordHasher,
    T: TokenRepository,
    G: TokenGenerator,
{
    pub async fn execute(&self, email: &str, password: &str) -> Result<(Account, IssuedToken), Error> {
        // Bornes avant tout travail : ni hachage ni accès à la base pour une entrée hors bornes.
        if !password_within_bounds(password) {
            return Err(Error::Unauthenticated);
        }
        let Ok(email) = Email::new(email) else {
            return Err(Error::Unauthenticated);
        };
        // L'essai est réservé AVANT de chercher le compte : un courriel inconnu se verrouille
        // comme un autre, sans quoi le verrou dirait qui a un compte. Le sujet est une empreinte.
        let now = self.clock.unix();
        let subject = self.generator.digest(email.as_str());
        if let Err(locked) = self.accounts.reserve_attempt(&subject, now).await? {
            return Err(Error::Locked((locked.until - now).max(1)));
        }
        let Some(record) = self.accounts.find_by_email(&email).await? else {
            self.hasher.verify_dummy(password).await;
            return Err(Error::Unauthenticated);
        };
        let Some(hash) = record.password_hash.as_deref() else {
            // Compte délégué à un fournisseur d'identité : jamais de connexion par mot de passe.
            self.hasher.verify_dummy(password).await;
            return Err(Error::Unauthenticated);
        };
        if !self.hasher.verify(password, hash).await {
            return Err(Error::Unauthenticated);
        }
        self.accounts.reset_lock(&subject).await?;
        let token = issue(self.tokens, self.generator, &record.account.as_current_user(), TokenKind::Session, now).await?;
        Ok((record.account, token))
    }
}

/// Connexion déléguée : l'adaptateur a vérifié le jeton d'identité du fournisseur ; on retrouve
/// (ou crée) le compte lié et on ouvre la **même** session que la connexion interne. Le reste de
/// l'application ignore par quel mode l'appelant s'est authentifié.
pub struct LogInExternal<'a, A: AccountRepository, T: TokenRepository, G: TokenGenerator> {
    pub accounts: &'a A,
    pub tokens: &'a T,
    pub generator: &'a G,
    pub ids: &'a (dyn IdGenerator + Sync),
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A: AccountRepository, T: TokenRepository, G: TokenGenerator> LogInExternal<'a, A, T, G> {
    pub async fn execute(&self, identity: &ExternalIdentity) -> Result<(Account, IssuedToken), Error> {
        let candidate = Account::new(self.ids.uuid(), identity.email().clone(), self.clock.now());
        let account = self.accounts.find_or_create_external(identity, &candidate).await?;
        let token = issue(self.tokens, self.generator, &account.as_current_user(), TokenKind::Session, self.clock.unix()).await?;
        Ok((account, token))
    }
}

async fn issue<T: TokenRepository, G: TokenGenerator>(
    tokens: &T,
    generator: &G,
    user: &CurrentUser,
    kind: TokenKind,
    now: i64,
) -> Result<IssuedToken, Error> {
    let secret = generator.new_secret();
    let expires_at = now + kind.ttl();
    tokens.insert(&generator.digest(&secret), kind, user.id(), now, expires_at).await?;
    Ok(IssuedToken { secret, kind, expires_at })
}

/// Résout l'identité d'un secret présenté (cookie de session ou jeton porteur).
pub struct ResolveIdentity<'a, T: TokenRepository, G: TokenGenerator> {
    pub tokens: &'a T,
    pub generator: &'a G,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, T: TokenRepository, G: TokenGenerator> ResolveIdentity<'a, T, G> {
    pub async fn execute(&self, secret: &str, kind: TokenKind) -> Result<Option<CurrentUser>, Error> {
        if secret.is_empty() || secret.len() > SECRET_MAX {
            return Ok(None);
        }
        Ok(self.tokens.resolve(&self.generator.digest(secret), kind, self.clock.unix()).await?)
    }
}

/// Émission d'un jeton porteur pour un client d'API, **depuis une session** : l'adaptateur HTTP
/// n'appelle ce cas d'usage que pour une identité établie par cookie.
pub struct IssueBearerToken<'a, T: TokenRepository, G: TokenGenerator> {
    pub tokens: &'a T,
    pub generator: &'a G,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, T: TokenRepository, G: TokenGenerator> IssueBearerToken<'a, T, G> {
    pub async fn execute(&self, user: &CurrentUser) -> Result<IssuedToken, Error> {
        issue(self.tokens, self.generator, user, TokenKind::Bearer, self.clock.unix()).await
    }
}

/// Déconnexion : révoque le secret présenté (session ou jeton), tout de suite.
pub struct LogOut<'a, T: TokenRepository, G: TokenGenerator> {
    pub tokens: &'a T,
    pub generator: &'a G,
}

impl<'a, T: TokenRepository, G: TokenGenerator> LogOut<'a, T, G> {
    pub async fn execute(&self, secret: &str) -> Result<(), Error> {
        Ok(self.tokens.revoke(&self.generator.digest(secret)).await?)
    }
}

/// Le compte de l'appelant (route `me`).
pub struct GetAccount<'a, A: AccountRepository> {
    pub accounts: &'a A,
}

impl<'a, A: AccountRepository> GetAccount<'a, A> {
    pub async fn execute(&self, user: &CurrentUser) -> Result<Account, Error> {
        self.accounts.find(user.id()).await?.ok_or(Error::Unauthenticated)
    }
}

/// Commande d'opérateur : révoque toutes les sessions et tous les jetons d'un compte (appareil
/// perdu, jeton divulgué).
pub struct RevokeAll<'a, A: AccountRepository, T: TokenRepository> {
    pub accounts: &'a A,
    pub tokens: &'a T,
}

impl<'a, A: AccountRepository, T: TokenRepository> RevokeAll<'a, A, T> {
    pub async fn execute(&self, email: &str) -> Result<u64, Error> {
        let email = Email::new(email)?;
        let record = self.accounts.find_by_email(&email).await?.ok_or_else(|| Error::NotFound(email.as_str().into()))?;
        Ok(self.tokens.revoke_all(record.account.id()).await?)
    }
}
