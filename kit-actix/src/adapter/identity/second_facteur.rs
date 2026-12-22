//! Adaptateurs du second facteur (ADR-009) : HMAC-SHA-1 du TOTP et aléa du système, boîte
//! AES-256-GCM sous la clé d'instance `TODO_MFA_KEY` (rotation par `TODO_MFA_KEY_ANCIENNES`),
//! empreintes HMAC-SHA-256 des codes de récupération, dépôt PostgreSQL (sqlx). Ces crates ne
//! fuient jamais hors d'ici.
//!
//! Le secret TOTP ne passe PAS par le port `Chiffreur` de la protection par personne : c'est un
//! secret d'authentification de l'instance, lu à chaque connexion avant que la personne soit
//! identifiée tout à fait, et effacé avec le compte (clé étrangère `ON DELETE CASCADE`). Le faire
//! dépendre du coffre de clés lierait la connexion à OpenBao ; la boîte est celle de kit-fastapi,
//! au même format (nonce, chiffré, étiquette ; le compte en donnée associée).

use aes_gcm::aead::{Aead, AeadCore, KeyInit, OsRng, Payload};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use chrono::{DateTime, TimeZone, Utc};
use hmac::{Hmac, Mac};
use rand_core::RngCore;
use sha2::{Digest, Sha256};
use sqlx::postgres::PgPool;
use sqlx::Row;

use crate::domain::second_facteur::{BoiteASecret, OutilsSecondFacteur, Reglage, SecondFactor, SecondFactorRepository, ALPHABET, LONGUEUR_CODE, SECRET_OCTETS};
use crate::domain::RepoError;

fn repo(e: sqlx::Error) -> RepoError {
    RepoError::Panne(e.to_string())
}

fn instant(s: i64) -> DateTime<Utc> {
    Utc.timestamp_opt(s, 0).single().unwrap_or(DateTime::<Utc>::MIN_UTC)
}

/// HMAC-SHA-1 (RustCrypto) et générateur du système.
#[derive(Clone, Copy, Default)]
pub struct OutilsReels;

impl OutilsSecondFacteur for OutilsReels {
    fn hmac_sha1(&self, cle: &[u8], message: &[u8]) -> [u8; 20] {
        let mut mac = <Hmac<sha1::Sha1> as Mac>::new_from_slice(cle).expect("HMAC accepte toute longueur de clé");
        mac.update(message);
        mac.finalize().into_bytes().into()
    }

    fn secret_totp(&self) -> Vec<u8> {
        let mut secret = vec![0u8; SECRET_OCTETS];
        OsRng.fill_bytes(&mut secret);
        secret
    }

    /// Tirage sans biais : un octet n'est retenu que sous le plus grand multiple de 31.
    fn code_de_recuperation(&self) -> String {
        let alphabet: Vec<char> = ALPHABET.chars().collect();
        let plafond = 256 - 256 % alphabet.len();
        let mut code = String::new();
        while code.chars().count() < LONGUEUR_CODE {
            let mut b = [0u8; 1];
            OsRng.fill_bytes(&mut b);
            if (b[0] as usize) < plafond {
                code.push(alphabet[b[0] as usize % alphabet.len()]);
            }
        }
        code
    }
}

/// Erreur de configuration du second facteur (le serveur ne démarre pas).
pub type ErreurConfig = String;

/// Réglage de l'instance (`TODO_SECOND_FACTEUR`, défaut `exige`).
pub fn reglage_depuis_env() -> Result<Reglage, ErreurConfig> {
    Reglage::lire(&std::env::var("TODO_SECOND_FACTEUR").unwrap_or_default())
}

fn cle_hex(nom: &str, valeur: &str) -> Result<[u8; 32], ErreurConfig> {
    let octets = hex::decode(valeur.trim()).map_err(|_| format!("{nom} doit compter 64 caractères hexadécimaux (32 octets)."))?;
    octets.try_into().map_err(|_| format!("{nom} doit compter 64 caractères hexadécimaux (32 octets)."))
}

/// Boîte AES-256-GCM : la clé courante chiffre, toutes déchiffrent (rotation).
#[derive(Clone)]
pub struct BoiteAes {
    /// (identifiant, clé), la courante d'abord.
    cles: Vec<(String, [u8; 32])>,
}

impl BoiteAes {
    pub fn new(cles: Vec<[u8; 32]>) -> Self {
        let cles = cles.into_iter().map(|c| (hex::encode(&Sha256::digest(c)[..8]), c)).collect();
        Self { cles }
    }

    /// Les clés de `TODO_MFA_KEY` puis `TODO_MFA_KEY_ANCIENNES` (séparées par des virgules) ;
    /// `None` sous `suspendu` sans clé. Exigée sinon : sans elle, le serveur ne démarre pas.
    pub fn depuis_env(reglage: Reglage) -> Result<Option<Self>, ErreurConfig> {
        let courante = std::env::var("TODO_MFA_KEY").unwrap_or_default();
        if courante.trim().is_empty() {
            if reglage == Reglage::Suspendu {
                return Ok(None);
            }
            return Err("TODO_MFA_KEY est absente : elle est exigée sauf sous TODO_SECOND_FACTEUR=suspendu.".into());
        }
        let mut cles = vec![cle_hex("TODO_MFA_KEY", &courante)?];
        for ancienne in std::env::var("TODO_MFA_KEY_ANCIENNES").unwrap_or_default().split(',') {
            if !ancienne.trim().is_empty() {
                cles.push(cle_hex("TODO_MFA_KEY_ANCIENNES", ancienne)?);
            }
        }
        Ok(Some(Self::new(cles)))
    }
}

impl BoiteASecret for BoiteAes {
    fn chiffrer(&self, secret: &[u8], compte: &str) -> Result<(Vec<u8>, String), RepoError> {
        let (id, cle) = &self.cles[0];
        let aead = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(cle));
        let nonce = Aes256Gcm::generate_nonce(&mut OsRng);
        let chiffre = aead
            .encrypt(&nonce, Payload { msg: secret, aad: compte.as_bytes() })
            .map_err(|_| RepoError::Panne("chiffrement du secret TOTP impossible".into()))?;
        let mut sortie = nonce.to_vec();
        sortie.extend_from_slice(&chiffre);
        Ok((sortie, id.clone()))
    }

    fn dechiffrer(&self, chiffre: &[u8], cle_id: &str, compte: &str) -> Option<Vec<u8>> {
        let (_, cle) = self.cles.iter().find(|(id, _)| id == cle_id)?;
        if chiffre.len() < 12 + 16 {
            return None;
        }
        let (nonce, reste) = chiffre.split_at(12);
        Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(cle)).decrypt(Nonce::from_slice(nonce), Payload { msg: reste, aad: compte.as_bytes() }).ok()
    }

    fn empreintes_code(&self, code: &str) -> Vec<String> {
        self.cles
            .iter()
            .map(|(_, cle)| {
                let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(cle).expect("HMAC accepte toute longueur de clé");
                mac.update(b"recuperation:");
                mac.update(code.as_bytes());
                hex::encode(mac.finalize().into_bytes())
            })
            .collect()
    }
}

/// Facteurs et codes de récupération sur PostgreSQL. Chaque consommation est UNE instruction
/// conditionnelle (`UPDATE … WHERE …`) : sous des requêtes simultanées, une seule réussit.
pub struct SqlxSecondFactorRepository {
    pool: PgPool,
}

impl SqlxSecondFactorRepository {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }

    async fn lire(&self, account_id: &str, actif: bool) -> Result<Option<SecondFactor>, RepoError> {
        let ligne = sqlx::query(
            "SELECT secret_encrypted, key_id, last_step, created_at FROM second_factors WHERE account_id = $1 AND active = $2",
        )
        .bind(account_id)
        .bind(actif)
        .fetch_optional(&self.pool)
        .await
        .map_err(repo)?;
        Ok(ligne.map(|l| SecondFactor {
            account_id: account_id.to_string(),
            secret_chiffre: l.get("secret_encrypted"),
            cle_id: l.get("key_id"),
            dernier_pas: l.get("last_step"),
            actif,
            cree_le: l.get::<DateTime<Utc>, _>("created_at").timestamp(),
        }))
    }
}

impl SecondFactorRepository for SqlxSecondFactorRepository {
    async fn active(&self, account_id: &str) -> Result<Option<SecondFactor>, RepoError> {
        self.lire(account_id, true).await
    }

    async fn pending(&self, account_id: &str) -> Result<Option<SecondFactor>, RepoError> {
        self.lire(account_id, false).await
    }

    async fn open_enrolment(&self, f: &SecondFactor) -> Result<(), RepoError> {
        sqlx::query(
            "INSERT INTO second_factors (account_id, active, secret_encrypted, key_id, last_step, created_at, activated_at) \
             VALUES ($1, false, $2, $3, NULL, $4, NULL) \
             ON CONFLICT (account_id, active) DO UPDATE SET secret_encrypted = EXCLUDED.secret_encrypted, \
             key_id = EXCLUDED.key_id, last_step = NULL, created_at = EXCLUDED.created_at",
        )
        .bind(&f.account_id)
        .bind(&f.secret_chiffre)
        .bind(&f.cle_id)
        .bind(instant(f.cree_le))
        .execute(&self.pool)
        .await
        .map_err(repo)?;
        Ok(())
    }

    async fn activate(&self, account_id: &str, pas: i64, ouvert_apres: i64, now: i64) -> Result<bool, RepoError> {
        // Une seule ligne active par compte (clé primaire) : une confirmation simultanée trouve la
        // ligne déjà active et n'en modifie aucune.
        let r = sqlx::query(
            "UPDATE second_factors SET active = true, activated_at = $4, last_step = $2 \
             WHERE account_id = $1 AND active = false AND created_at > $3 \
             AND NOT EXISTS (SELECT 1 FROM second_factors a WHERE a.account_id = $1 AND a.active)",
        )
        .bind(account_id)
        .bind(pas)
        .bind(instant(ouvert_apres))
        .bind(instant(now))
        .execute(&self.pool)
        .await;
        match r {
            Ok(r) => Ok(r.rows_affected() == 1),
            // Violation de la clé primaire : une activation simultanée a gagné.
            Err(sqlx::Error::Database(e)) if e.code().as_deref() == Some("23505") => Ok(false),
            Err(e) => Err(repo(e)),
        }
    }

    async fn accept_step(&self, account_id: &str, pas: i64) -> Result<bool, RepoError> {
        let r = sqlx::query(
            "UPDATE second_factors SET last_step = $2 WHERE account_id = $1 AND active AND (last_step IS NULL OR last_step < $2)",
        )
        .bind(account_id)
        .bind(pas)
        .execute(&self.pool)
        .await
        .map_err(repo)?;
        Ok(r.rows_affected() == 1)
    }

    async fn replace_codes(&self, account_id: &str, empreintes: &[String], _now: i64) -> Result<(), RepoError> {
        let mut tx = self.pool.begin().await.map_err(repo)?;
        sqlx::query("DELETE FROM recovery_codes WHERE account_id = $1").bind(account_id).execute(&mut *tx).await.map_err(repo)?;
        for e in empreintes {
            sqlx::query("INSERT INTO recovery_codes (code_hash, account_id, used_at) VALUES ($1, $2, NULL)")
                .bind(e)
                .bind(account_id)
                .execute(&mut *tx)
                .await
                .map_err(repo)?;
        }
        tx.commit().await.map_err(repo)
    }

    async fn use_code(&self, account_id: &str, empreintes: &[String], now: i64) -> Result<bool, RepoError> {
        let r = sqlx::query("UPDATE recovery_codes SET used_at = $3 WHERE account_id = $1 AND code_hash = ANY($2) AND used_at IS NULL")
            .bind(account_id)
            .bind(empreintes)
            .bind(instant(now))
            .execute(&self.pool)
            .await
            .map_err(repo)?;
        Ok(r.rows_affected() >= 1)
    }

    async fn delete(&self, account_id: &str) -> Result<bool, RepoError> {
        let mut tx = self.pool.begin().await.map_err(repo)?;
        sqlx::query("DELETE FROM recovery_codes WHERE account_id = $1").bind(account_id).execute(&mut *tx).await.map_err(repo)?;
        let r = sqlx::query("DELETE FROM second_factors WHERE account_id = $1").bind(account_id).execute(&mut *tx).await.map_err(repo)?;
        tx.commit().await.map_err(repo)?;
        Ok(r.rows_affected() >= 1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::second_facteur::{code_totp, normaliser_code};

    #[test] // @security SEC-K25 — HMAC-SHA-1 réel contre la RFC 6238 (T = 59 s)
    fn hmac_sha1_reel() {
        assert_eq!(code_totp(&OutilsReels, b"12345678901234567890", 1), "287082");
    }

    #[test] // @security SEC-K24 — secret chiffré, lié au compte, rotation des clés
    fn boite_aes() {
        let ancienne = BoiteAes::new(vec![[1; 32]]);
        let (chiffre, id) = ancienne.chiffrer(b"secret", "compte-a").unwrap();
        assert_eq!(ancienne.dechiffrer(&chiffre, &id, "compte-a").as_deref(), Some(&b"secret"[..]));
        assert!(ancienne.dechiffrer(&chiffre, &id, "compte-b").is_none(), "autre compte");
        let mut altere = chiffre.clone();
        altere[20] ^= 1;
        assert!(ancienne.dechiffrer(&altere, &id, "compte-a").is_none(), "octet changé");
        let tournee = BoiteAes::new(vec![[2; 32], [1; 32]]);
        assert_eq!(tournee.dechiffrer(&chiffre, &id, "compte-a").as_deref(), Some(&b"secret"[..]), "ancienne clé encore lue");
        assert_eq!(tournee.empreintes_code("abc")[1], ancienne.empreintes_code("abc")[0]);
        assert!(BoiteAes::new(vec![[2; 32]]).dechiffrer(&chiffre, &id, "compte-a").is_none(), "clé retirée");
    }

    #[test] // @edge — codes tirés dans l'alphabet, à la bonne longueur
    fn codes_tires() {
        for _ in 0..50 {
            let c = OutilsReels.code_de_recuperation();
            assert_eq!(normaliser_code(&c).as_deref(), Some(c.as_str()));
        }
        assert_eq!(OutilsReels.secret_totp().len(), SECRET_OCTETS);
    }
}
