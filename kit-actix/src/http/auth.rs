//! Adaptateur HTTP de l'identité : établit le [`CurrentUser`] depuis la **session** (cookie) ou
//! un **jeton porteur**, jamais depuis le corps d'une requête ; routes `/api/auth/*`.
//!
//! - Session : cookie `__Host-todo_session` (`HttpOnly; Secure; SameSite=Strict; Path=/`, sans
//!   `Domain`), 12 h. Hors production (`TODO_ENV=development`, http) : `todo_session`, sans `Secure`.
//! - Protection contre la requête forgée, par **double soumission** : toute requête non sûre
//!   authentifiée par cookie porte l'en-tête `X-CSRF-Token`, égal au cookie `…todo_csrf` (lisible
//!   par la page, pas par un autre site), comparé en temps constant. S'ajoute à `SameSite=Strict`.
//!   Un jeton porteur n'est pas ambiant : il n'y est pas soumis.
//! - Jeton porteur : `Authorization: Bearer …`, 30 jours, délivré **seulement depuis une session**.
//! - Mode `oidc` : l'authentification est déléguée (adaptateur `adapter::oidc`) ; la session qui
//!   en sort est la même. Les routes par mot de passe répondent alors 403.

use std::future::Future;
use std::pin::Pin;

use actix_web::cookie::{time::Duration as CookieDuration, Cookie, SameSite};
use actix_web::dev::Payload;
use actix_web::http::header::{self, AUTHORIZATION};
use actix_web::{web, FromRequest, HttpRequest, HttpResponse, HttpResponseBuilder};
use serde::{de::DeserializeOwned, Deserialize, Serialize};

use super::{err_response, AppState};
use crate::adapter::identity::{iso_de_unix, RandomTokenGenerator, SqlxAccountRepository, SqlxTokenRepository};
use crate::adapter::oidc::OidcError;
use crate::adapter::{RealClock, UuidGenerator};
use crate::application::identity::{
    GetAccount, IssueBearerToken, LogIn, LogInExternal, LogOut, RegisterAccount, ResolveIdentity,
};
use crate::application::Error;
use crate::domain::identity::{Account, CurrentUser, IdentityMode, IssuedToken, TokenKind, SESSION_TTL_S};

pub const ENTETE_CSRF: &str = "X-CSRF-Token";
/// Corps refusé au-delà (413), avant toute lecture complète.
pub const CORPS_MAX: usize = 16 * 1024;

/// Réglages d'identité de l'instance, lus une fois au démarrage.
#[derive(Clone, Debug)]
pub struct IdentityConfig {
    pub mode: IdentityMode,
    pub cookie_secure: bool,
    pub registration_open: bool,
}

impl IdentityConfig {
    pub fn from_env() -> Result<Self, String> {
        let mode = match std::env::var("TODO_IDENTITE").unwrap_or_default().trim().to_lowercase().as_str() {
            "" | "interne" => IdentityMode::Internal,
            "oidc" => IdentityMode::Delegated,
            autre => return Err(format!("TODO_IDENTITE invalide : « {autre} » (attendu : interne ou oidc)")),
        };
        let developpement = std::env::var("TODO_ENV").as_deref() == Ok("development");
        let cookie_secure = match std::env::var("TODO_COOKIE_SECURE").as_deref() {
            Ok("0") => false,
            Ok("1") => true,
            Ok(autre) => return Err(format!("TODO_COOKIE_SECURE invalide : « {autre} » (attendu : 0 ou 1)")),
            Err(_) => !developpement,
        };
        let registration_open = match std::env::var("TODO_REGISTRATION").unwrap_or_default().trim() {
            "" | "closed" => false,
            "open" => true,
            autre => return Err(format!("TODO_REGISTRATION invalide : « {autre} » (attendu : open ou closed)")),
        };
        Ok(Self { mode, cookie_secure, registration_open })
    }

    /// Le préfixe `__Host-` interdit à un autre site du même domaine parent de poser ce cookie à
    /// notre place ; il exige `Secure`, d'où des noms sans préfixe en développement (http).
    pub fn cookie_session(&self) -> &'static str {
        if self.cookie_secure { "__Host-todo_session" } else { "todo_session" }
    }
    pub fn cookie_csrf(&self) -> &'static str {
        if self.cookie_secure { "__Host-todo_csrf" } else { "todo_csrf" }
    }
}

/// Comment l'appelant s'est identifié ; porte le secret présenté (pour la déconnexion).
pub enum Via {
    Session(String),
    Bearer(String),
}

/// Extracteur : l'identité établie, sinon **401** (jamais de détail sur la cause). Placé en
/// premier argument d'un gestionnaire, il passe avant toute lecture du corps.
pub struct Identity {
    pub user: CurrentUser,
    pub via: Via,
}

fn erreur(statut: actix_web::http::StatusCode, message: &str) -> actix_web::Error {
    actix_web::error::InternalError::from_response("", HttpResponse::build(statut).json(serde_json::json!({ "error": message })))
        .into()
}

fn non_authentifie() -> actix_web::Error {
    erreur(actix_web::http::StatusCode::UNAUTHORIZED, "Authentification requise.")
}

fn methode_sure(req: &HttpRequest) -> bool {
    matches!(req.method().as_str(), "GET" | "HEAD" | "OPTIONS")
}

/// Double soumission : en-tête égal au cookie, comparé en temps constant.
fn csrf_valide(req: &HttpRequest, cfg: &IdentityConfig) -> bool {
    if methode_sure(req) {
        return true;
    }
    let cookie = req.cookie(cfg.cookie_csrf()).map(|c| c.value().to_string());
    let entete = req.headers().get(ENTETE_CSRF).and_then(|v| v.to_str().ok()).map(str::to_string);
    match (cookie, entete) {
        (Some(c), Some(e)) if !c.is_empty() && c.len() == e.len() => {
            c.bytes().zip(e.bytes()).fold(0u8, |a, (x, y)| a | (x ^ y)) == 0
        }
        _ => false,
    }
}

impl FromRequest for Identity {
    type Error = actix_web::Error;
    type Future = Pin<Box<dyn Future<Output = Result<Self, Self::Error>>>>;

    fn from_request(req: &HttpRequest, _: &mut Payload) -> Self::Future {
        let req = req.clone();
        Box::pin(async move {
            let state = req.app_data::<web::Data<AppState>>().cloned().ok_or_else(non_authentifie)?;
            let tokens = SqlxTokenRepository::new(state.pool.clone());
            let resolve = ResolveIdentity { tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
            let ko = |e: Error| -> actix_web::Error { actix_web::error::InternalError::from_response("", err_response(e)).into() };

            if let Some(valeur) = req.headers().get(AUTHORIZATION) {
                let secret = valeur
                    .to_str()
                    .ok()
                    .and_then(|v| v.strip_prefix("Bearer "))
                    .map(|s| s.trim().to_string())
                    .ok_or_else(non_authentifie)?;
                return match resolve.execute(&secret, TokenKind::Bearer).await.map_err(ko)? {
                    Some(user) => Ok(Identity { user, via: Via::Bearer(secret) }),
                    None => Err(non_authentifie()),
                };
            }
            let secret = req.cookie(state.identity.cookie_session()).map(|c| c.value().to_string()).ok_or_else(non_authentifie)?;
            let user = resolve.execute(&secret, TokenKind::Session).await.map_err(ko)?.ok_or_else(non_authentifie)?;
            if !csrf_valide(&req, &state.identity) {
                return Err(erreur(actix_web::http::StatusCode::FORBIDDEN, "Jeton anti-falsification absent ou invalide."));
            }
            Ok(Identity { user, via: Via::Session(secret) })
        })
    }
}

/// Corps JSON strict : annoncé en `application/json`, champs inconnus refusés. Le message ne
/// recopie jamais le corps reçu (un mot de passe ne doit pas revenir dans une erreur).
pub fn corps<T: DeserializeOwned>(req: &HttpRequest, body: &[u8]) -> Result<T, HttpResponse> {
    let json = req
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.split(';').next().unwrap_or("").trim().eq_ignore_ascii_case("application/json"));
    let invalide = || HttpResponse::BadRequest().json(serde_json::json!({ "errors": ["Corps JSON invalide ou champ inconnu."] }));
    if !json {
        return Err(invalide());
    }
    serde_json::from_slice(body).map_err(|_| invalide())
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CredentialsInput {
    email: String,
    password: String,
}

#[derive(Serialize)]
struct AccountView<'a> {
    id: &'a str,
    email: &'a str,
}

impl<'a> From<&'a Account> for AccountView<'a> {
    fn from(a: &'a Account) -> Self {
        Self { id: a.id(), email: a.email().as_str() }
    }
}

/// Pose les cookies d'une nouvelle session ; le jeton anti-falsification est tiré pour l'occasion.
fn poser_session(rep: &mut HttpResponseBuilder, cfg: &IdentityConfig, session: &IssuedToken) {
    use crate::domain::identity::TokenGenerator as _;
    let duree = CookieDuration::seconds(SESSION_TTL_S);
    rep.cookie(
        Cookie::build(cfg.cookie_session(), session.secret.clone())
            .path("/")
            .http_only(true)
            .secure(cfg.cookie_secure)
            .same_site(SameSite::Strict)
            .max_age(duree)
            .finish(),
    );
    rep.cookie(
        Cookie::build(cfg.cookie_csrf(), RandomTokenGenerator.new_secret())
            .path("/")
            .http_only(false)
            .secure(cfg.cookie_secure)
            .same_site(SameSite::Strict)
            .max_age(duree)
            .finish(),
    );
}

fn effacer_session(rep: &mut HttpResponseBuilder, cfg: &IdentityConfig) {
    for nom in [cfg.cookie_session(), cfg.cookie_csrf()] {
        let mut c = Cookie::build(nom, "").path("/").secure(cfg.cookie_secure).same_site(SameSite::Strict).finish();
        c.make_removal();
        rep.cookie(c);
    }
}

fn par_mot_de_passe_refuse() -> HttpResponse {
    HttpResponse::Forbidden().json(serde_json::json!({
        "error": "Connexion par mot de passe désactivée : l'authentification est déléguée au fournisseur d'identité."
    }))
}

async fn config(state: web::Data<AppState>) -> HttpResponse {
    HttpResponse::Ok().json(serde_json::json!({
        "mode": state.identity.mode.as_str(),
        "registration": state.identity.mode == IdentityMode::Internal && state.identity.registration_open,
    }))
}

async fn register(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    if state.identity.mode != IdentityMode::Internal {
        return par_mot_de_passe_refuse();
    }
    if !state.identity.registration_open {
        return HttpResponse::Forbidden().json(serde_json::json!({ "error": "L'inscription est fermée sur ce déploiement." }));
    }
    let input: CredentialsInput = match corps(&req, &body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(&state, &store);
    let uc = RegisterAccount { accounts: &accounts, hasher: &state.hasher, ids: &UuidGenerator, clock: &RealClock };
    match uc.execute(&input.email, &input.password).await {
        Ok(a) => HttpResponse::Created().json(AccountView::from(&a)),
        Err(e) => err_response(e),
    }
}

async fn login(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    if state.identity.mode != IdentityMode::Internal {
        return par_mot_de_passe_refuse();
    }
    let input: CredentialsInput = match corps(&req, &body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(&state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let uc = LogIn { accounts: &accounts, hasher: &state.hasher, tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
    match uc.execute(&input.email, &input.password).await {
        Ok((account, session)) => {
            let mut rep = HttpResponse::Ok();
            poser_session(&mut rep, &state.identity, &session);
            rep.json(AccountView::from(&account))
        }
        Err(e) => err_response(e),
    }
}

/// Jeton porteur pour un client d'API : **seulement depuis une session** (cookie et en-tête
/// anti-falsification). Aucune route ne délivre de jeton sur le seul mot de passe.
async fn token(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    if !matches!(id.via, Via::Session(_)) {
        return HttpResponse::Forbidden().json(serde_json::json!({ "error": "Un jeton porteur s'obtient depuis une session." }));
    }
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let uc = IssueBearerToken { tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
    match uc.execute(&id.user).await {
        Ok(t) => HttpResponse::Ok().json(serde_json::json!({
            "token": t.secret, "tokenType": "Bearer", "expiresAt": iso_de_unix(t.expires_at),
        })),
        Err(e) => err_response(e),
    }
}

async fn logout(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let secret = match &id.via {
        Via::Session(s) | Via::Bearer(s) => s.clone(),
    };
    if let Err(e) = (LogOut { tokens: &tokens, generator: &RandomTokenGenerator }).execute(&secret).await {
        return err_response(e);
    }
    let fin_chez_le_fournisseur = match (&state.oidc, &id.via) {
        (Some(oidc), Via::Session(_)) => oidc.end_session_url().await,
        _ => None,
    };
    let mut rep = HttpResponse::Ok();
    if matches!(id.via, Via::Session(_)) {
        effacer_session(&mut rep, &state.identity);
    }
    rep.json(serde_json::json!({ "loggedOut": true, "endSessionUrl": fin_chez_le_fournisseur }))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct EffacementInput {
    confirmation: String,
}

/// Phrase à recopier pour effacer son compte : un clic égaré n'efface rien.
pub const PHRASE_EFFACEMENT: &str = "effacer mon compte";

/// `DELETE /api/auth/me` — droit à l'effacement, par la personne elle-même, **depuis une session**
/// (un jeton porteur volé n'efface pas un compte) et avec la phrase de confirmation. La clé de la
/// personne est détruite d'abord : ses données deviennent illisibles, sauvegardes comprises.
async fn effacer(state: web::Data<AppState>, id: Identity, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    if !matches!(id.via, Via::Session(_)) {
        return HttpResponse::Forbidden().json(serde_json::json!({ "error": "L'effacement se demande depuis une session." }));
    }
    let input: EffacementInput = match corps(&req, &body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    if input.confirmation.trim() != PHRASE_EFFACEMENT {
        return err_response(Error::Validation(vec![format!("Recopiez « {PHRASE_EFFACEMENT} » pour confirmer.")]));
    }
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(&state, &store);
    let uc = crate::application::protection::EffacerPersonne {
        accounts: &accounts,
        protecteur: super::protecteur(&state),
        retention_s: crate::application::protection::RETENTION_JOURNAL_S,
    };
    match uc.execute(id.user.id()).await {
        Ok(_) => {
            let mut rep = HttpResponse::Ok();
            effacer_session(&mut rep, &state.identity);
            rep.json(serde_json::json!({ "erased": true }))
        }
        Err(e) => err_response(e),
    }
}

async fn me(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(&state, &store);
    match (GetAccount { accounts: &accounts }).execute(&id.user).await {
        Ok(a) => HttpResponse::Ok().json(AccountView::from(&a)),
        Err(e) => err_response(e),
    }
}

// --- Authentification déléguée (OpenID Connect) ---

fn redirection(vers: &str) -> HttpResponse {
    HttpResponse::SeeOther().insert_header((header::LOCATION, vers.to_string())).finish()
}

async fn oidc_start(state: web::Data<AppState>) -> HttpResponse {
    let Some(oidc) = &state.oidc else {
        return HttpResponse::NotFound().json(serde_json::json!({ "error": "Authentification déléguée non configurée." }));
    };
    use crate::domain::Clock as _;
    match oidc.start(&state.pool, RealClock.unix()).await {
        Ok(url) => redirection(&url),
        Err(e) => {
            eprintln!("oidc : démarrage impossible : {e:?}");
            HttpResponse::ServiceUnavailable().json(serde_json::json!({ "error": "Fournisseur d'identité injoignable." }))
        }
    }
}

#[derive(Deserialize)]
struct Retour {
    code: Option<String>,
    state: Option<String>,
}

/// Retour du fournisseur. Succès : session posée, retour à l'accueil. Échec : retour à l'accueil
/// avec un marqueur dans le fragment (jamais dans le journal d'accès), sans détail.
async fn oidc_callback(state: web::Data<AppState>, q: web::Query<Retour>) -> HttpResponse {
    let Some(oidc) = &state.oidc else {
        return HttpResponse::NotFound().json(serde_json::json!({ "error": "Authentification déléguée non configurée." }));
    };
    use crate::domain::Clock as _;
    let (code, etat) = (q.code.clone().unwrap_or_default(), q.state.clone().unwrap_or_default());
    let identite = match oidc.finish(&state.pool, &code, &etat, RealClock.unix()).await {
        Ok(i) => i,
        Err(OidcError::Unavailable(m)) => {
            eprintln!("oidc : fournisseur ou base indisponible : {m}");
            return redirection("/#connexion-indisponible");
        }
        Err(e) => {
            eprintln!("oidc : retour refusé : {e:?}");
            return redirection("/#connexion-refusee");
        }
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(&state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let uc = LogInExternal { accounts: &accounts, tokens: &tokens, generator: &RandomTokenGenerator, ids: &UuidGenerator, clock: &RealClock };
    match uc.execute(&identite).await {
        Ok((_, session)) => {
            let mut rep = HttpResponse::SeeOther();
            poser_session(&mut rep, &state.identity, &session);
            rep.insert_header((header::LOCATION, "/")).finish()
        }
        Err(e) => {
            eprintln!("oidc : ouverture de session impossible : {e:?}");
            redirection("/#connexion-indisponible")
        }
    }
}

/// Routes `/api/auth/*`.
pub fn configure(cfg: &mut web::ServiceConfig) {
    cfg.route("/api/auth/config", web::get().to(config))
        .route("/api/auth/register", web::post().to(register))
        .route("/api/auth/login", web::post().to(login))
        .route("/api/auth/token", web::post().to(token))
        .route("/api/auth/logout", web::post().to(logout))
        .route("/api/auth/me", web::get().to(me))
        .route("/api/auth/me", web::delete().to(effacer))
        .route("/api/auth/oidc/start", web::get().to(oidc_start))
        .route("/api/auth/oidc/callback", web::get().to(oidc_callback));
}
