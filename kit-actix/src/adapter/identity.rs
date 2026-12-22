//! Adaptateurs de l'identité : comptes et jetons sur PostgreSQL (sqlx), hachage **Argon2id**,
//! aléa du système et empreinte **SHA-256** des jetons. Ces crates ne fuient jamais hors d'ici.
//!
//! Un seul adaptateur de persistance pour l'identité, partagé par les deux modes du kit
//! (`TODO_PERSISTENCE=cqrs|orm`) : l'axe enfichable prouvé est celui des todos (voir l'ADR-001).

/// Second facteur : HMAC-SHA-1, boîte AES-256-GCM sous `TODO_MFA_KEY`, dépôt sqlx (ADR-009).
pub mod second_facteur;

use rand_core::{OsRng, RngCore};
use argon2::password_hash::{PasswordHash, PasswordHasher as _, PasswordVerifier as _, SaltString};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use chrono::{DateTime, SecondsFormat, TimeZone, Utc};
use sha2::{Digest, Sha256};
use sqlx::postgres::PgPool;

use crate::domain::comptes::{AccountStore, CompteStocke};
use crate::domain::identity::{CurrentUser, Lock, Locked, ATTEMPTS_FORGOTTEN_AFTER_S, PasswordHasher, TokenGenerator, TokenKind, TokenRepository};
use crate::domain::RepoError;

fn repo(e: sqlx::Error) -> RepoError {
    RepoError::Panne(e.to_string())
}

fn instant(s: i64) -> DateTime<Utc> {
    Utc.timestamp_opt(s, 0).single().unwrap_or(DateTime::<Utc>::MIN_UTC)
}

fn iso(t: DateTime<Utc>) -> String {
    t.to_rfc3339_opts(SecondsFormat::Secs, true)
}

/// Secondes Unix → ISO-8601 (pour l'échéance d'un jeton rendue par l'API).
pub fn iso_de_unix(s: i64) -> String {
    iso(instant(s))
}

// --- Comptes ---

pub struct SqlxAccountRepository {
    pool: PgPool,
}

impl SqlxAccountRepository {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }

    /// Commande d'opérateur `accounts adopt` : rattache au compte les todos sans propriétaire
    /// (antérieurs à la migration 0002). Rend leur nombre.
    /// Un todo sans propriétaire est invisible à tous sous la politique de ligne (ADR-008 §4) :
    /// FORCE est levé DANS cette transaction et rendu avant le COMMIT ; une erreur annule tout, et
    /// aucune autre transaction ne voit la table sans FORCE (verrou exclusif le temps de la commande).
    pub async fn adopt_orphans(&self, account_id: &str) -> Result<u64, RepoError> {
        let mut tx = self.pool.begin().await.map_err(repo)?;
        sqlx::query("ALTER TABLE todos NO FORCE ROW LEVEL SECURITY").execute(&mut *tx).await.map_err(repo)?;
        let r = sqlx::query("UPDATE todos SET owner_id = $1 WHERE owner_id IS NULL")
            .bind(account_id)
            .execute(&mut *tx)
            .await
            .map_err(repo)?;
        sqlx::query("ALTER TABLE todos FORCE ROW LEVEL SECURITY").execute(&mut *tx).await.map_err(repo)?;
        tx.commit().await.map_err(repo)?;
        Ok(r.rows_affected())
    }
}

#[derive(sqlx::FromRow)]
struct AccountRow {
    id: String,
    email_index: String,
    email: String,
    password_hash: Option<String>,
    created_at: DateTime<Utc>,
}

impl From<AccountRow> for CompteStocke {
    fn from(r: AccountRow) -> Self {
        CompteStocke { id: r.id, email_index: r.email_index, email: r.email, password_hash: r.password_hash, created_at: iso(r.created_at) }
    }
}

const COLONNES: &str = "id, email_index, email, password_hash, created_at";

fn horodatage(iso: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(iso).map(|d| d.with_timezone(&Utc)).unwrap_or_else(|_| Utc::now())
}

/// Stockage brut des comptes : il ne voit que des formes stockées (index, courriel clair ou
/// chiffré), jamais une clé. `domain::comptes::AccountProtege` en fait le dépôt du kit.
impl AccountStore for SqlxAccountRepository {
    async fn find_by_index(&self, email_index: &str) -> Result<Option<CompteStocke>, RepoError> {
        let row: Option<AccountRow> = sqlx::query_as(&format!(
            "SELECT {COLONNES} FROM accounts WHERE email_index = $1 AND external_subject IS NULL"
        ))
        .bind(email_index)
        .fetch_optional(&self.pool)
        .await
        .map_err(repo)?;
        Ok(row.map(Into::into))
    }

    async fn find(&self, id: &str) -> Result<Option<CompteStocke>, RepoError> {
        let row: Option<AccountRow> = sqlx::query_as(&format!("SELECT {COLONNES} FROM accounts WHERE id = $1"))
            .bind(id)
            .fetch_optional(&self.pool)
            .await
            .map_err(repo)?;
        Ok(row.map(Into::into))
    }

    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        let r = sqlx::query("DELETE FROM accounts WHERE id = $1").bind(id).execute(&self.pool).await.map_err(repo)?;
        Ok(r.rows_affected() > 0)
    }

    async fn insert(&self, c: &CompteStocke) -> Result<bool, RepoError> {
        let r = sqlx::query(
            "INSERT INTO accounts (id, email_index, email, password_hash, created_at) VALUES ($1, $2, $3, $4, $5)
             ON CONFLICT (email_index) WHERE external_subject IS NULL DO NOTHING",
        )
        .bind(&c.id)
        .bind(&c.email_index)
        .bind(&c.email)
        .bind(&c.password_hash)
        .bind(horodatage(&c.created_at))
        .execute(&self.pool)
        .await
        .map_err(repo)?;
        Ok(r.rows_affected() == 1)
    }

    async fn find_external(&self, issuer: &str, subject: &str) -> Result<Option<CompteStocke>, RepoError> {
        let row: Option<AccountRow> = sqlx::query_as(&format!(
            "SELECT {COLONNES} FROM accounts WHERE external_issuer = $1 AND external_subject = $2"
        ))
        .bind(issuer)
        .bind(subject)
        .fetch_optional(&self.pool)
        .await
        .map_err(repo)?;
        Ok(row.map(Into::into))
    }

    async fn insert_external(&self, c: &CompteStocke, issuer: &str, subject: &str) -> Result<bool, RepoError> {
        let r = sqlx::query(
            "INSERT INTO accounts (id, email_index, email, external_issuer, external_subject, created_at)
             VALUES ($1, $2, $3, $4, $5, $6)
             ON CONFLICT (external_issuer, external_subject) DO NOTHING",
        )
        .bind(&c.id)
        .bind(&c.email_index)
        .bind(&c.email)
        .bind(issuer)
        .bind(subject)
        .bind(horodatage(&c.created_at))
        .execute(&self.pool)
        .await
        .map_err(repo)?;
        Ok(r.rows_affected() == 1)
    }

    async fn set_email(&self, id: &str, email_index: &str, email: &str) -> Result<(), RepoError> {
        sqlx::query("UPDATE accounts SET email_index = $2, email = $3 WHERE id = $1")
            .bind(id)
            .bind(email_index)
            .bind(email)
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        Ok(())
    }

    async fn lot(&self, apres: Option<&str>, limite: u32) -> Result<Vec<CompteStocke>, RepoError> {
        let rows: Vec<AccountRow> = sqlx::query_as(&format!(
            "SELECT {COLONNES} FROM accounts WHERE id > $1 ORDER BY id LIMIT $2"
        ))
        .bind(apres.unwrap_or(""))
        .bind(i64::from(limite))
        .fetch_all(&self.pool)
        .await
        .map_err(repo)?;
        Ok(rows.into_iter().map(Into::into).collect())
    }

    /// `SELECT … FOR UPDATE` : les essais simultanés sur un même sujet passent un par un ; la
    /// règle (`Lock::aged`, `Lock::reserve`) reste celle du domaine, l'adaptateur la sérialise.
    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError> {
        // Ménage des sujets oubliés, au passage : borné, et sans attendre une ligne qu'un autre
        // essai tient (SKIP LOCKED), donc sans interblocage possible avec lui.
        sqlx::query(
            "DELETE FROM login_attempts WHERE subject IN (
               SELECT subject FROM login_attempts
               WHERE updated_at < $1 AND (locked_until IS NULL OR locked_until < $2) AND subject <> $3
               LIMIT 100 FOR UPDATE SKIP LOCKED)",
        )
        .bind(instant(now - ATTEMPTS_FORGOTTEN_AFTER_S))
        .bind(instant(now))
        .bind(subject)
        .execute(&self.pool)
        .await
        .map_err(repo)?;

        let mut tx = self.pool.begin().await.map_err(repo)?;
        sqlx::query(
            "INSERT INTO login_attempts (subject, failures, locked_until, updated_at) VALUES ($1, 0, NULL, $2)
             ON CONFLICT (subject) DO NOTHING",
        )
        .bind(subject)
        .bind(instant(now))
        .execute(&mut *tx)
        .await
        .map_err(repo)?;
        let (failures, until, last): (i32, Option<DateTime<Utc>>, DateTime<Utc>) =
            sqlx::query_as("SELECT failures, locked_until, updated_at FROM login_attempts WHERE subject = $1 FOR UPDATE")
                .bind(subject)
                .fetch_one(&mut *tx)
                .await
                .map_err(repo)?;
        let lock = Lock { failures: failures.max(0) as u32, until: until.map(|t| t.timestamp()) }.aged(last.timestamp(), now);
        let outcome = lock.reserve(now);
        if let Ok(next) = outcome {
            sqlx::query("UPDATE login_attempts SET failures = $2, locked_until = $3, updated_at = $4 WHERE subject = $1")
                .bind(subject)
                .bind(i32::try_from(next.failures).unwrap_or(i32::MAX))
                .bind(next.until.map(instant))
                .bind(instant(now))
                .execute(&mut *tx)
                .await
                .map_err(repo)?;
        }
        tx.commit().await.map_err(repo)?;
        Ok(outcome)
    }

    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError> {
        sqlx::query("DELETE FROM login_attempts WHERE subject = $1").bind(subject).execute(&self.pool).await.map_err(repo)?;
        Ok(())
    }
}

// --- Jetons opaques ---

pub struct SqlxTokenRepository {
    pool: PgPool,
}

impl SqlxTokenRepository {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl TokenRepository for SqlxTokenRepository {
    async fn insert(&self, digest: &str, kind: TokenKind, account_id: &str, now: i64, expires_at: i64) -> Result<(), RepoError> {
        // Ménage au passage : les jetons échus de ce compte ne servent plus à rien.
        sqlx::query("DELETE FROM auth_tokens WHERE account_id = $1 AND expires_at <= $2")
            .bind(account_id)
            .bind(instant(now))
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        sqlx::query("INSERT INTO auth_tokens (digest, kind, account_id, expires_at, created_at) VALUES ($1, $2, $3, $4, $5)")
            .bind(digest)
            .bind(kind.as_str())
            .bind(account_id)
            .bind(instant(expires_at))
            .bind(instant(now))
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        Ok(())
    }

    async fn resolve(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<CurrentUser>, RepoError> {
        let id: Option<String> =
            sqlx::query_scalar("SELECT account_id FROM auth_tokens WHERE digest = $1 AND kind = $2 AND expires_at > $3")
                .bind(digest)
                .bind(kind.as_str())
                .bind(instant(now))
                .fetch_optional(&self.pool)
                .await
                .map_err(repo)?;
        Ok(id.and_then(|id| CurrentUser::new(id).ok()))
    }

    async fn revoke(&self, digest: &str) -> Result<(), RepoError> {
        sqlx::query("DELETE FROM auth_tokens WHERE digest = $1").bind(digest).execute(&self.pool).await.map_err(repo)?;
        Ok(())
    }

    async fn consume(&self, digest: &str, kind: TokenKind, now: i64) -> Result<bool, RepoError> {
        // Une instruction : sous des requêtes simultanées, une seule supprime la ligne.
        let r = sqlx::query("DELETE FROM auth_tokens WHERE digest = $1 AND kind = $2 AND expires_at > $3")
            .bind(digest)
            .bind(kind.as_str())
            .bind(instant(now))
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        Ok(r.rows_affected() == 1)
    }

    async fn issued_at(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<i64>, RepoError> {
        let t: Option<DateTime<Utc>> =
            sqlx::query_scalar("SELECT created_at FROM auth_tokens WHERE digest = $1 AND kind = $2 AND expires_at > $3")
                .bind(digest)
                .bind(kind.as_str())
                .bind(instant(now))
                .fetch_optional(&self.pool)
                .await
                .map_err(repo)?;
        Ok(t.map(|t| t.timestamp()))
    }

    async fn revoke_all(&self, account_id: &str) -> Result<u64, RepoError> {
        let r = sqlx::query("DELETE FROM auth_tokens WHERE account_id = $1")
            .bind(account_id)
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        Ok(r.rows_affected())
    }
}

// --- Hachage des mots de passe ---

/// Argon2id, **m = 19 Mio, t = 2, p = 1** : le plancher recommandé par l'OWASP, tenable sur une
/// offre d'hébergement à 1 CPU. L'empreinte (format PHC) porte ses paramètres : on peut les durcir
/// sans casser les comptes existants. Le calcul part sur le pool de fils bloquants de tokio.
#[derive(Clone)]
pub struct Argon2Hasher {
    dummy: String,
}

fn argon2() -> Argon2<'static> {
    Argon2::new(Algorithm::Argon2id, Version::V0x13, Params::new(19 * 1024, 2, 1, None).expect("paramètres Argon2"))
}

impl Argon2Hasher {
    pub fn new() -> Self {
        let salt = SaltString::generate(&mut OsRng);
        let dummy = argon2()
            .hash_password(b"mot de passe factice, jamais attribue", &salt)
            .expect("empreinte factice")
            .to_string();
        Self { dummy }
    }
}

impl Default for Argon2Hasher {
    fn default() -> Self {
        Self::new()
    }
}

fn verify_blocking(password: &str, hash: &str) -> bool {
    PasswordHash::new(hash).is_ok_and(|h| argon2().verify_password(password.as_bytes(), &h).is_ok())
}

impl PasswordHasher for Argon2Hasher {
    async fn hash(&self, password: &str) -> Result<String, RepoError> {
        let password = password.to_owned();
        tokio::task::spawn_blocking(move || {
            let salt = SaltString::generate(&mut OsRng);
            argon2().hash_password(password.as_bytes(), &salt).map(|h| h.to_string())
        })
        .await
        .map_err(|e| RepoError::Panne(e.to_string()))?
        .map_err(|_| RepoError::Panne("hachage du mot de passe impossible".into()))
    }

    async fn verify(&self, password: &str, hash: &str) -> bool {
        let (password, hash) = (password.to_owned(), hash.to_owned());
        tokio::task::spawn_blocking(move || verify_blocking(&password, &hash)).await.unwrap_or(false)
    }

    async fn verify_dummy(&self, password: &str) {
        let _ = self.verify(password, &self.dummy.clone()).await;
    }
}

// --- Aléa et empreinte des jetons ---

/// 32 octets du générateur du système, encodés en base64url sans remplissage (43 caractères).
/// Empreinte : SHA-256 en hexadécimal. Un secret de 256 bits n'a pas besoin d'un hachage lent.
#[derive(Clone, Copy, Default)]
pub struct RandomTokenGenerator;

impl TokenGenerator for RandomTokenGenerator {
    fn new_secret(&self) -> String {
        let mut bytes = [0u8; 32];
        OsRng.fill_bytes(&mut bytes);
        URL_SAFE_NO_PAD.encode(bytes)
    }

    fn digest(&self, secret: &str) -> String {
        hex::encode(Sha256::digest(secret.as_bytes()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test] // @security SEC-K01 — empreinte Argon2id, vérifiable, jamais le clair
    fn argon2id_roundtrip() {
        let salt = SaltString::generate(&mut OsRng);
        let h = argon2().hash_password(b"un mot de passe", &salt).unwrap().to_string();
        assert!(h.starts_with("$argon2id$v=19$m=19456,t=2,p=1$"));
        assert!(!h.contains("un mot de passe"));
        assert!(verify_blocking("un mot de passe", &h));
        assert!(!verify_blocking("un autre", &h));
        assert!(!verify_blocking("un mot de passe", "pas une empreinte"));
    }

    #[test] // @security SEC-K02 — 256 bits, empreinte stable, valeur absente de l'empreinte
    fn token_secret_and_digest() {
        let g = RandomTokenGenerator;
        let (a, b) = (g.new_secret(), g.new_secret());
        assert_eq!(a.len(), 43);
        assert_ne!(a, b);
        assert_eq!(g.digest(&a), g.digest(&a));
        assert_eq!(g.digest(&a).len(), 64);
        assert_ne!(g.digest(&a), a);
    }
}
