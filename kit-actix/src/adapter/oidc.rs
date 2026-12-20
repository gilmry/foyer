//! Adaptateur d'**authentification déléguée** — OpenID Connect (Keycloak, ou tout fournisseur
//! conforme), activé par `TODO_IDENTITE=oidc`.
//!
//! Flux « code d'autorisation » avec **PKCE (S256)**, mené par le serveur : le navigateur ne voit
//! jamais ni le code échangé, ni le jeton d'identité, ni le secret du client. Au retour, le jeton
//! d'identité est vérifié ici (signature par la clé publique du fournisseur, émetteur, audience,
//! échéance, nonce) ; l'application ne reçoit qu'une [`ExternalIdentity`] et ouvre sa propre
//! session opaque, la même qu'en mode interne.
//!
//! Configuration (environnement) :
//! - `OIDC_ISSUER` — émetteur, tel qu'il figure dans les jetons (ex. `https://sso.exemple.org/realms/kit`) ;
//! - `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` — client confidentiel déclaré chez le fournisseur ;
//! - `OIDC_REDIRECT_URI` — adresse de retour, `…/api/auth/oidc/callback` ;
//! - `OIDC_URL_INTERNE` (facultatif) — base par laquelle **le serveur** joint le fournisseur quand
//!   elle diffère de celle du navigateur (réseau de conteneurs). L'émetteur attendu reste `OIDC_ISSUER`.

use std::sync::Arc;
use std::time::{Duration, Instant};

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use chrono::{TimeZone, Utc};
use jsonwebtoken::jwk::JwkSet;
use jsonwebtoken::{decode, decode_header, Algorithm, DecodingKey, Validation};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use sqlx::postgres::PgPool;
use tokio::sync::Mutex;

use crate::domain::identity::{ExternalIdentity, TokenGenerator};

use super::identity::RandomTokenGenerator;

/// Durée de vie d'une demande d'authentification en cours.
const REQUEST_TTL_S: i64 = 600;
/// Les clés publiques du fournisseur sont relues au plus toutes les dix minutes, ou tout de suite
/// si un jeton porte un identifiant de clé inconnu (rotation).
const JWKS_TTL: Duration = Duration::from_secs(600);

#[derive(Clone, Debug)]
pub struct OidcConfig {
    pub issuer: String,
    pub client_id: String,
    pub client_secret: String,
    pub redirect_uri: String,
    pub internal_base: Option<String>,
}

fn requise(nom: &str) -> Result<String, String> {
    match std::env::var(nom) {
        Ok(v) if !v.trim().is_empty() => Ok(v.trim().to_string()),
        _ => Err(format!("{nom} manquante (exigée par TODO_IDENTITE=oidc)")),
    }
}

impl OidcConfig {
    pub fn from_env() -> Result<Self, String> {
        Ok(Self {
            issuer: requise("OIDC_ISSUER")?.trim_end_matches('/').to_string(),
            client_id: requise("OIDC_CLIENT_ID")?,
            client_secret: requise("OIDC_CLIENT_SECRET")?,
            redirect_uri: requise("OIDC_REDIRECT_URI")?,
            internal_base: std::env::var("OIDC_URL_INTERNE")
                .ok()
                .map(|v| v.trim().trim_end_matches('/').to_string())
                .filter(|v| !v.is_empty()),
        })
    }

    /// Adresse vue par le serveur : l'émetteur public est remplacé par la base interne.
    fn interne(&self, url: &str) -> String {
        match &self.internal_base {
            Some(base) => match url.strip_prefix(&self.issuer) {
                Some(reste) => format!("{base}{reste}"),
                None => url.to_string(),
            },
            None => url.to_string(),
        }
    }
}

/// Erreur du flux délégué. Le message reste côté serveur (journal) ; le navigateur reçoit une
/// réponse générique, sans détail du fournisseur.
#[derive(Debug)]
pub enum OidcError {
    /// Demande inconnue, échue ou déjà utilisée, ou paramètres de retour manquants.
    Request(String),
    /// Le fournisseur a refusé, ou le jeton d'identité n'a pas passé la vérification.
    Rejected(String),
    /// Fournisseur injoignable, base indisponible.
    Unavailable(String),
}

#[derive(Deserialize, Clone)]
struct Discovery {
    issuer: String,
    authorization_endpoint: String,
    token_endpoint: String,
    jwks_uri: String,
    #[serde(default)]
    end_session_endpoint: Option<String>,
}

#[derive(Deserialize)]
struct TokenResponse {
    id_token: String,
}

#[derive(Deserialize)]
struct Claims {
    sub: String,
    #[serde(default)]
    email: Option<String>,
    #[serde(default)]
    email_verified: Option<bool>,
    #[serde(default)]
    nonce: Option<String>,
}

struct Cache {
    discovery: Option<Discovery>,
    jwks: Option<(JwkSet, Instant)>,
}

/// Client OpenID Connect du processus. Partagé entre les fils (cache de la découverte et des
/// clés publiques derrière un verrou asynchrone).
#[derive(Clone)]
pub struct OidcClient {
    cfg: OidcConfig,
    http: reqwest::Client,
    cache: Arc<Mutex<Cache>>,
}

fn unavailable(e: impl std::fmt::Display) -> OidcError {
    OidcError::Unavailable(e.to_string())
}

fn pkce_challenge(verifier: &str) -> String {
    URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

impl OidcClient {
    pub fn new(cfg: OidcConfig) -> Result<Self, String> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|e| e.to_string())?;
        Ok(Self { cfg, http, cache: Arc::new(Mutex::new(Cache { discovery: None, jwks: None })) })
    }

    pub fn config(&self) -> &OidcConfig {
        &self.cfg
    }

    async fn discovery(&self) -> Result<Discovery, OidcError> {
        if let Some(d) = self.cache.lock().await.discovery.clone() {
            return Ok(d);
        }
        let url = self.cfg.interne(&format!("{}/.well-known/openid-configuration", self.cfg.issuer));
        let d: Discovery = self
            .http
            .get(url)
            .send()
            .await
            .and_then(|r| r.error_for_status())
            .map_err(unavailable)?
            .json()
            .await
            .map_err(unavailable)?;
        if d.issuer.trim_end_matches('/') != self.cfg.issuer {
            return Err(OidcError::Rejected(format!(
                "émetteur annoncé par le fournisseur ({}) différent d'OIDC_ISSUER",
                d.issuer
            )));
        }
        self.cache.lock().await.discovery = Some(d.clone());
        Ok(d)
    }

    async fn jwks(&self, d: &Discovery, refresh: bool) -> Result<JwkSet, OidcError> {
        if !refresh {
            if let Some((set, at)) = &self.cache.lock().await.jwks {
                if at.elapsed() < JWKS_TTL {
                    return Ok(set.clone());
                }
            }
        }
        let set: JwkSet = self
            .http
            .get(self.cfg.interne(&d.jwks_uri))
            .send()
            .await
            .and_then(|r| r.error_for_status())
            .map_err(unavailable)?
            .json()
            .await
            .map_err(unavailable)?;
        self.cache.lock().await.jwks = Some((set.clone(), Instant::now()));
        Ok(set)
    }

    /// Commence une authentification : enregistre la demande (état en empreinte, vérificateur
    /// PKCE, nonce) et rend l'adresse du fournisseur vers laquelle rediriger le navigateur.
    pub async fn start(&self, pool: &PgPool, now: i64) -> Result<String, OidcError> {
        let d = self.discovery().await?;
        let g = RandomTokenGenerator;
        let (state, verifier, nonce) = (g.new_secret(), g.new_secret(), g.new_secret());
        sqlx::query("DELETE FROM oidc_requests WHERE expires_at <= $1")
            .bind(Utc.timestamp_opt(now, 0).single())
            .execute(pool)
            .await
            .map_err(unavailable)?;
        sqlx::query("INSERT INTO oidc_requests (state_digest, code_verifier, nonce, expires_at) VALUES ($1, $2, $3, $4)")
            .bind(g.digest(&state))
            .bind(&verifier)
            .bind(&nonce)
            .bind(Utc.timestamp_opt(now + REQUEST_TTL_S, 0).single())
            .execute(pool)
            .await
            .map_err(unavailable)?;
        let mut url = reqwest::Url::parse(&d.authorization_endpoint).map_err(unavailable)?;
        url.query_pairs_mut()
            .append_pair("response_type", "code")
            .append_pair("client_id", &self.cfg.client_id)
            .append_pair("redirect_uri", &self.cfg.redirect_uri)
            .append_pair("scope", "openid email")
            .append_pair("state", &state)
            .append_pair("nonce", &nonce)
            .append_pair("code_challenge", &pkce_challenge(&verifier))
            .append_pair("code_challenge_method", "S256");
        Ok(url.to_string())
    }

    /// Termine l'authentification au retour du fournisseur. La demande est consommée d'un seul
    /// geste (`DELETE … RETURNING`) : un même retour rejoué, ou deux retours simultanés, n'en
    /// admettent qu'un.
    pub async fn finish(&self, pool: &PgPool, code: &str, state: &str, now: i64) -> Result<ExternalIdentity, OidcError> {
        if code.is_empty() || state.is_empty() || code.len() > 2048 || state.len() > 128 {
            return Err(OidcError::Request("code ou état absent".into()));
        }
        let row: Option<(String, String, chrono::DateTime<Utc>)> = sqlx::query_as(
            "DELETE FROM oidc_requests WHERE state_digest = $1 RETURNING code_verifier, nonce, expires_at",
        )
        .bind(RandomTokenGenerator.digest(state))
        .fetch_optional(pool)
        .await
        .map_err(unavailable)?;
        let Some((verifier, nonce, expires_at)) = row else {
            return Err(OidcError::Request("demande inconnue ou déjà utilisée".into()));
        };
        if expires_at.timestamp() <= now {
            return Err(OidcError::Request("demande échue".into()));
        }
        let d = self.discovery().await?;
        let reponse = self
            .http
            .post(self.cfg.interne(&d.token_endpoint))
            .basic_auth(&self.cfg.client_id, Some(&self.cfg.client_secret))
            .form(&[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("redirect_uri", &self.cfg.redirect_uri),
                ("code_verifier", &verifier),
            ])
            .send()
            .await
            .map_err(unavailable)?;
        if !reponse.status().is_success() {
            return Err(OidcError::Rejected(format!("échange du code refusé ({})", reponse.status())));
        }
        let tokens: TokenResponse = reponse.json().await.map_err(unavailable)?;
        let claims = self.verify_id_token(&d, &tokens.id_token).await?;
        if claims.nonce.as_deref() != Some(nonce.as_str()) {
            return Err(OidcError::Rejected("nonce absent ou différent".into()));
        }
        // Un courriel explicitement non vérifié par le fournisseur n'est pas retenu.
        if claims.email_verified == Some(false) {
            return Err(OidcError::Rejected("courriel non vérifié par le fournisseur".into()));
        }
        ExternalIdentity::new(self.cfg.issuer.clone(), claims.sub, claims.email.as_deref().unwrap_or(""))
            .map_err(|e| OidcError::Rejected(format!("{e:?}")))
    }

    async fn verify_id_token(&self, d: &Discovery, id_token: &str) -> Result<Claims, OidcError> {
        let header = decode_header(id_token).map_err(|e| OidcError::Rejected(e.to_string()))?;
        // Signatures asymétriques seulement : ni `none`, ni HMAC (qui ferait du secret du client
        // une clé de signature).
        if !matches!(header.alg, Algorithm::RS256 | Algorithm::RS384 | Algorithm::RS512 | Algorithm::ES256 | Algorithm::ES384 | Algorithm::PS256) {
            return Err(OidcError::Rejected(format!("algorithme refusé : {:?}", header.alg)));
        }
        let kid = header.kid.clone().unwrap_or_default();
        let mut set = self.jwks(d, false).await?;
        if set.find(&kid).is_none() {
            set = self.jwks(d, true).await?;
        }
        let jwk = set.find(&kid).ok_or_else(|| OidcError::Rejected("clé de signature inconnue".into()))?;
        let key = DecodingKey::from_jwk(jwk).map_err(|e| OidcError::Rejected(e.to_string()))?;
        let mut validation = Validation::new(header.alg);
        validation.set_issuer(&[&self.cfg.issuer]);
        validation.set_audience(&[&self.cfg.client_id]);
        validation.set_required_spec_claims(&["exp", "iss", "aud", "sub"]);
        validation.leeway = 30;
        decode::<Claims>(id_token, &key, &validation)
            .map(|t| t.claims)
            .map_err(|e| OidcError::Rejected(e.to_string()))
    }

    /// Adresse de déconnexion chez le fournisseur (« RP-initiated logout »), si elle existe : le
    /// front y envoie le navigateur après la révocation de la session locale.
    pub async fn end_session_url(&self) -> Option<String> {
        let d = self.discovery().await.ok()?;
        let mut url = reqwest::Url::parse(d.end_session_endpoint.as_deref()?).ok()?;
        url.query_pairs_mut().append_pair("client_id", &self.cfg.client_id);
        Some(url.to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test] // SEC-K09 RFC 7636, annexe B : vecteur officiel du défi PKCE S256
    fn pkce_rfc7636_vector() {
        assert_eq!(
            pkce_challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
    }

    #[test]
    fn internal_base_rewrites_only_the_issuer_prefix() {
        let cfg = OidcConfig {
            issuer: "http://localhost:8180/realms/kit".into(),
            client_id: "c".into(),
            client_secret: "s".into(),
            redirect_uri: "r".into(),
            internal_base: Some("http://keycloak:8080/realms/kit".into()),
        };
        assert_eq!(
            cfg.interne("http://localhost:8180/realms/kit/protocol/openid-connect/token"),
            "http://keycloak:8080/realms/kit/protocol/openid-connect/token"
        );
        assert_eq!(cfg.interne("https://ailleurs.test/x"), "https://ailleurs.test/x");
    }
}
