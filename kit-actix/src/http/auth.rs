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
//!   en sort est la même. Les routes par mot de passe répondent alors 403, celles du second
//!   facteur aussi : le second facteur est celui du fournisseur (ADR-009).
//! - Second facteur (ADR-009) : un mot de passe juste n'ouvre, s'il est attendu, qu'une session
//!   PARTIELLE de dix minutes, sur son propre cookie `__Host-todo_preauth` (`todo_preauth` en
//!   développement), avec son cookie anti-falsification ; elle n'ouvre que les routes
//!   `/api/auth/second-factor/*`, jamais un jeton porteur ni une route métier.

use std::future::Future;
use std::pin::Pin;

use actix_web::dev::Payload;
use actix_web::http::header::{self, AUTHORIZATION, COOKIE};
use actix_web::{web, FromRequest, HttpRequest, HttpResponse};
use cookie::{time::Duration as CookieDuration, Cookie, SameSite};
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use utoipa::ToSchema;

use super::{ErrorBody, ErrorList};

use super::reponse::{ascii_visible, corps_json, depuis_erreur, egaux_temps_constant, valeur_cookie, Reponse};
use super::{vers_actix, AppState};
use crate::adapter::identity::second_facteur::{BoiteAes, OutilsReels, SqlxSecondFactorRepository};
use crate::adapter::identity::{iso_de_unix, RandomTokenGenerator, SqlxAccountRepository, SqlxTokenRepository};
use crate::adapter::oidc::OidcError;
use crate::adapter::{RealClock, UuidGenerator};
use crate::application::identity::{
    GetAccount, IssueBearerToken, LogIn, LogInExternal, LogOut, RegisterAccount, ResolveIdentity,
};
use crate::application::second_facteur::{ConfirmEnrolment, StartEnrolment, VerifySecondFactor};
use crate::application::Error;
use crate::domain::identity::{Account, CurrentUser, IdentityMode, IssuedToken, TokenKind, SESSION_TTL_S};
use crate::domain::second_facteur::{Reglage, SESSION_PARTIELLE_S};

pub const ENTETE_CSRF: &str = "X-CSRF-Token";
/// Corps refusé au-delà (413), avant toute lecture complète.
pub const CORPS_MAX: usize = 16 * 1024;

/// Réglages d'identité de l'instance, lus une fois au démarrage.
#[derive(Clone, Debug)]
pub struct IdentityConfig {
    pub mode: IdentityMode,
    pub cookie_secure: bool,
    pub registration_open: bool,
    /// `TODO_SECOND_FACTEUR` : exige (défaut), facultatif ou suspendu (ADR-009).
    pub second_facteur: Reglage,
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
        let second_facteur = Reglage::lire(&std::env::var("TODO_SECOND_FACTEUR").unwrap_or_default())?;
        Ok(Self { mode, cookie_secure, registration_open, second_facteur })
    }

    /// Le préfixe `__Host-` interdit à un autre site du même domaine parent de poser ce cookie à
    /// notre place ; il exige `Secure`, d'où des noms sans préfixe en développement (http).
    pub fn cookie_session(&self) -> &'static str {
        if self.cookie_secure { "__Host-todo_session" } else { "todo_session" }
    }
    pub fn cookie_csrf(&self) -> &'static str {
        if self.cookie_secure { "__Host-todo_csrf" } else { "todo_csrf" }
    }
    /// Session partielle du second facteur (ADR-009).
    pub fn cookie_preauth(&self) -> &'static str {
        if self.cookie_secure { "__Host-todo_preauth" } else { "todo_preauth" }
    }
    /// Ce que la sonde de santé dit du second facteur : le réglage, ou `delegue` en mode `oidc`.
    pub fn second_facteur_affiche(&self) -> &'static str {
        if self.mode == IdentityMode::Internal { self.second_facteur.as_str() } else { "delegue" }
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

/// Ce qu'un adaptateur HTTP lit de la requête pour établir l'identité ; rien d'autre.
pub struct EntreesIdentite<'a> {
    pub methode: &'a str,
    /// En-tête `Authorization`, brut ; présent mais illisible : refus, jamais repli sur le cookie.
    pub authorization: Option<&'a [u8]>,
    pub cookie_session: Option<String>,
    /// Session partielle du second facteur ; seules ses routes la lisent.
    pub cookie_preauth: Option<String>,
    pub cookie_csrf: Option<String>,
    pub entete_csrf: Option<&'a [u8]>,
}

/// Pourquoi l'identité n'est pas établie.
pub enum Refus {
    NonAuthentifie,
    Csrf,
    Erreur(Error),
}

impl From<Refus> for Reponse {
    fn from(r: Refus) -> Self {
        match r {
            Refus::NonAuthentifie => Reponse::erreur(401, "Authentification requise."),
            Refus::Csrf => Reponse::erreur(403, "Jeton anti-falsification absent ou invalide."),
            Refus::Erreur(e) => depuis_erreur(e),
        }
    }
}

fn methode_sure(methode: &str) -> bool {
    matches!(methode, "GET" | "HEAD" | "OPTIONS")
}

/// Double soumission : en-tête égal au cookie, comparé en temps constant.
fn csrf_valide(e: &EntreesIdentite) -> bool {
    if methode_sure(e.methode) {
        return true;
    }
    match (&e.cookie_csrf, e.entete_csrf.and_then(ascii_visible)) {
        (Some(c), Some(h)) => egaux_temps_constant(c, h),
        _ => false,
    }
}

/// Établit l'identité, pour les deux adaptateurs HTTP : jeton porteur, sinon cookie de session
/// (et alors double soumission sur une méthode non sûre).
pub async fn resoudre(state: &AppState, e: EntreesIdentite<'_>) -> Result<Identity, Refus> {
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let resolve = ResolveIdentity { tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
    if let Some(valeur) = e.authorization {
        let secret = ascii_visible(valeur)
            .and_then(|v| v.strip_prefix("Bearer "))
            .map(|s| s.trim().to_string())
            .ok_or(Refus::NonAuthentifie)?;
        return match resolve.execute(&secret, TokenKind::Bearer).await.map_err(Refus::Erreur)? {
            Some(user) => Ok(Identity { user, via: Via::Bearer(secret) }),
            None => Err(Refus::NonAuthentifie),
        };
    }
    let secret = e.cookie_session.clone().ok_or(Refus::NonAuthentifie)?;
    let user = resolve.execute(&secret, TokenKind::Session).await.map_err(Refus::Erreur)?.ok_or(Refus::NonAuthentifie)?;
    if !csrf_valide(&e) {
        return Err(Refus::Csrf);
    }
    Ok(Identity { user, via: Via::Session(secret) })
}

/// Routes du second facteur : la session partielle (cookie propre) d'un des types `partielles`, ou,
/// si `session_permise`, la session complète (enrôlement depuis un compte connecté). Jamais un
/// jeton porteur. Toujours en POST : double soumission comme pour la session.
pub async fn resoudre_second_facteur(
    state: &AppState,
    e: &EntreesIdentite<'_>,
    partielles: &[TokenKind],
    session_permise: bool,
) -> Result<(CurrentUser, String, TokenKind), Refus> {
    let partielle = e.cookie_preauth.clone().filter(|s| !s.is_empty());
    let session = if session_permise { e.cookie_session.clone().filter(|s| !s.is_empty()) } else { None };
    if partielle.is_none() && session.is_none() {
        return Err(Refus::NonAuthentifie);
    }
    if !csrf_valide(e) {
        return Err(Refus::Csrf);
    }
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let resolve = ResolveIdentity { tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
    if let Some(secret) = partielle {
        for kind in partielles {
            if let Some(user) = resolve.execute(&secret, *kind).await.map_err(Refus::Erreur)? {
                return Ok((user, secret, *kind));
            }
        }
    }
    if let Some(secret) = session {
        if let Some(user) = resolve.execute(&secret, TokenKind::Session).await.map_err(Refus::Erreur)? {
            return Ok((user, secret, TokenKind::Session));
        }
    }
    Err(Refus::NonAuthentifie)
}

impl FromRequest for Identity {
    type Error = actix_web::Error;
    type Future = Pin<Box<dyn Future<Output = Result<Self, Self::Error>>>>;

    fn from_request(req: &HttpRequest, _: &mut Payload) -> Self::Future {
        let req = req.clone();
        Box::pin(async move {
            let refus = |r: Refus| -> actix_web::Error {
                actix_web::error::InternalError::from_response("", vers_actix(r.into())).into()
            };
            let state = req.app_data::<web::Data<AppState>>().cloned().ok_or_else(|| refus(Refus::NonAuthentifie))?;
            let entrees = EntreesIdentite {
                methode: req.method().as_str(),
                authorization: req.headers().get(AUTHORIZATION).map(|v| v.as_bytes()),
                cookie_session: cookie(&req, state.identity.cookie_session()),
                cookie_preauth: None,
                cookie_csrf: cookie(&req, state.identity.cookie_csrf()),
                entete_csrf: req.headers().get(ENTETE_CSRF).map(|v| v.as_bytes()),
            };
            resoudre(&state, entrees).await.map_err(refus)
        })
    }
}

/// Valeur d'un cookie d'une requête actix (voir [`valeur_cookie`]).
fn cookie(req: &HttpRequest, nom: &str) -> Option<String> {
    valeur_cookie(req.headers().get_all(COOKIE).map(|v| v.as_bytes()), nom)
}

/// Type de contenu annoncé par une requête actix.
pub(crate) fn type_contenu(req: &HttpRequest) -> Option<&str> {
    req.headers().get(header::CONTENT_TYPE).and_then(|v| v.to_str().ok())
}

/// Corps JSON strict (voir [`corps_json`]), pour une requête actix.
pub fn corps<T: DeserializeOwned>(req: &HttpRequest, body: &[u8]) -> Result<T, HttpResponse> {
    corps_json(type_contenu(req), body).map_err(vers_actix)
}

#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct CredentialsInput {
    #[schema(max_length = 254)]
    email: String,
    #[schema(min_length = 12, max_length = 128)]
    password: String,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct AccountView<'a> {
    id: &'a str,
    email: &'a str,
}

impl<'a> From<&'a Account> for AccountView<'a> {
    fn from(a: &'a Account) -> Self {
        Self { id: a.id(), email: a.email().as_str() }
    }
}

fn etapes() -> utoipa::openapi::schema::Object { valeurs(&["complete", "mfa", "enrolement"]) }

/// Premier temps de la connexion : le compte et l'étape qui suit (ADR-009).
#[derive(Serialize, ToSchema)]
pub(crate) struct LoginView<'a> {
    id: &'a str,
    email: &'a str,
    #[schema(schema_with = etapes)]
    step: &'static str,
}

#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct CodeInput {
    #[schema(max_length = 64)]
    code: String,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct EnrolmentView {
    secret: String,
    #[serde(rename = "otpauthUri")]
    otpauth_uri: String,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct RecoveryCodesView {
    #[serde(rename = "recoveryCodes")]
    recovery_codes: Vec<String>,
}

/// CROCHET DU PROJET (ADR-009) : rendre vrai pour les comptes qui doivent présenter un second
/// facteur même quand l'instance le règle `facultatif` (un rôle d'administration, par exemple).
/// Le kit n'a pas de rôle : aucun compte.
pub fn second_facteur_exige_pour(_compte: &Account) -> bool {
    false
}

fn cookie_efface(nom: &'static str, cfg: &IdentityConfig) -> Cookie<'static> {
    let mut c = Cookie::build((nom, "")).path("/").secure(cfg.cookie_secure).same_site(SameSite::Strict).build();
    c.make_removal();
    c
}

/// Pose les cookies d'une nouvelle session ; le jeton anti-falsification est tiré pour l'occasion.
/// Session complète : son cookie ; session partielle : celui du second facteur (dix minutes).
/// L'autre est effacé : jamais une session d'avant à côté de la nouvelle.
fn poser_session(rep: Reponse, cfg: &IdentityConfig, session: &IssuedToken) -> Reponse {
    use crate::domain::identity::TokenGenerator as _;
    let partielle = session.kind != TokenKind::Session;
    let (nom, autre, duree) = if partielle {
        (cfg.cookie_preauth(), cfg.cookie_session(), CookieDuration::seconds(SESSION_PARTIELLE_S))
    } else {
        (cfg.cookie_session(), cfg.cookie_preauth(), CookieDuration::seconds(SESSION_TTL_S))
    };
    rep.cookie(cookie_efface(autre, cfg)).cookie(
        Cookie::build((nom, session.secret.clone()))
            .path("/")
            .http_only(true)
            .secure(cfg.cookie_secure)
            .same_site(SameSite::Strict)
            .max_age(duree)
            .build(),
    )
    .cookie(
        Cookie::build((cfg.cookie_csrf(), RandomTokenGenerator.new_secret()))
            .path("/")
            .http_only(false)
            .secure(cfg.cookie_secure)
            .same_site(SameSite::Strict)
            .max_age(duree)
            .build(),
    )
}

fn effacer_session(mut rep: Reponse, cfg: &IdentityConfig) -> Reponse {
    for nom in [cfg.cookie_session(), cfg.cookie_preauth(), cfg.cookie_csrf()] {
        rep = rep.cookie(cookie_efface(nom, cfg));
    }
    rep
}

fn second_facteur_delegue() -> Reponse {
    Reponse::erreur(403, "Second facteur délégué au fournisseur d'identité.")
}

fn par_mot_de_passe_refuse() -> Reponse {
    Reponse::erreur(403, "Connexion par mot de passe désactivée : l'authentification est déléguée au fournisseur d'identité.")
}

/// Chaîne à valeurs fermées, décrite en ligne dans le contrat.
fn valeurs(v: &[&str]) -> utoipa::openapi::schema::Object {
    utoipa::openapi::schema::ObjectBuilder::new()
        .schema_type(utoipa::openapi::schema::Type::String)
        .enum_values(Some(v.iter().copied()))
        .build()
}
fn modes() -> utoipa::openapi::schema::Object { valeurs(&["interne", "oidc"]) }
fn bearer() -> utoipa::openapi::schema::Object { valeurs(&["Bearer"]) }

#[derive(Serialize, ToSchema)]
pub(crate) struct AuthConfig {
    #[schema(schema_with = modes)]
    mode: &'static str,
    registration: bool,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct TokenView {
    token: String,
    #[serde(rename = "tokenType")]
    #[schema(schema_with = bearer)]
    token_type: &'static str,
    #[serde(rename = "expiresAt")]
    #[schema(format = DateTime)]
    expires_at: String,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct LogoutResult {
    #[serde(rename = "loggedOut")]
    logged_out: bool,
    /// Identité déléguée : URL de fin de session chez le fournisseur
    #[serde(rename = "endSessionUrl")]
    end_session_url: Option<String>,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct Erased {
    erased: bool,
}

// --- Cœur neutre des routes `/api/auth/*`, partagé par les deux adaptateurs HTTP ---

pub async fn config_n(state: &AppState) -> Reponse {
    Reponse::json(200, &AuthConfig {
        mode: state.identity.mode.as_str(),
        registration: state.identity.mode == IdentityMode::Internal && state.identity.registration_open,
    })
}

pub async fn register_n(state: &AppState, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    if state.identity.mode != IdentityMode::Internal {
        return par_mot_de_passe_refuse();
    }
    if !state.identity.registration_open {
        return Reponse::erreur(403, "L'inscription est fermée sur ce déploiement.");
    }
    let input: CredentialsInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let uc = RegisterAccount { accounts: &accounts, hasher: &state.hasher, ids: &UuidGenerator, clock: &RealClock };
    match uc.execute(&input.email, &input.password).await {
        Ok(a) => Reponse::json(201, &AccountView::from(&a)),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn login_n(state: &AppState, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    if state.identity.mode != IdentityMode::Internal {
        return par_mot_de_passe_refuse();
    }
    let input: CredentialsInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let factors = SqlxSecondFactorRepository::new(state.pool.clone());
    let uc = LogIn {
        accounts: &accounts,
        hasher: &state.hasher,
        tokens: &tokens,
        generator: &RandomTokenGenerator,
        clock: &RealClock,
        factors: &factors,
        reglage: state.identity.second_facteur,
        exige_pour: second_facteur_exige_pour,
    };
    match uc.execute(&input.email, &input.password).await {
        Ok((account, session, etape)) => {
            let vue = LoginView { id: account.id(), email: account.email().as_str(), step: etape.as_str() };
            poser_session(Reponse::json(200, &vue), &state.identity, &session)
        }
        Err(e) => depuis_erreur(e),
    }
}

fn outils() -> &'static OutilsReels {
    &OutilsReels
}

/// `POST /api/auth/second-factor/verify` : second temps de la connexion.
pub async fn verify_n(state: &AppState, e: EntreesIdentite<'_>, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    if state.identity.mode != IdentityMode::Internal {
        return second_facteur_delegue();
    }
    let (user, partielle, _) = match resoudre_second_facteur(state, &e, &[TokenKind::Mfa], false).await {
        Ok(r) => r,
        Err(r) => return r.into(),
    };
    let input: CodeInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let factors = SqlxSecondFactorRepository::new(state.pool.clone());
    let uc = VerifySecondFactor {
        accounts: &accounts,
        factors: &factors,
        boite: state.boite_mfa.as_ref(),
        outils: outils(),
        tokens: &tokens,
        generator: &RandomTokenGenerator,
        clock: &RealClock,
    };
    match uc.execute(&user, &partielle, &input.code).await {
        Ok((account, session)) => poser_session(Reponse::json(200, &AccountView::from(&account)), &state.identity, &session),
        Err(e) => depuis_erreur(e),
    }
}

/// `POST /api/auth/second-factor/enrolment` : secret tiré, rendu une fois.
pub async fn enrolment_n(state: &AppState, e: EntreesIdentite<'_>) -> Reponse {
    if state.identity.mode != IdentityMode::Internal {
        return second_facteur_delegue();
    }
    let (user, _, _) = match resoudre_second_facteur(state, &e, &[TokenKind::Enrolement], true).await {
        Ok(r) => r,
        Err(r) => return r.into(),
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let factors = SqlxSecondFactorRepository::new(state.pool.clone());
    let uc = StartEnrolment::<_, _, BoiteAes> { accounts: &accounts, factors: &factors, boite: state.boite_mfa.as_ref(), outils: outils(), clock: &RealClock };
    match uc.execute(&user).await {
        Ok(en) => Reponse::json(200, &EnrolmentView { secret: en.secret, otpauth_uri: en.lien }),
        Err(e) => depuis_erreur(e),
    }
}

/// `POST /api/auth/second-factor/enrolment/confirm` : premier code, codes de récupération.
pub async fn confirm_n(state: &AppState, e: EntreesIdentite<'_>, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    if state.identity.mode != IdentityMode::Internal {
        return second_facteur_delegue();
    }
    let (user, presentee, kind) = match resoudre_second_facteur(state, &e, &[TokenKind::Enrolement], true).await {
        Ok(r) => r,
        Err(r) => return r.into(),
    };
    let input: CodeInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let factors = SqlxSecondFactorRepository::new(state.pool.clone());
    let uc = ConfirmEnrolment {
        accounts: &accounts,
        factors: &factors,
        boite: state.boite_mfa.as_ref(),
        outils: outils(),
        tokens: &tokens,
        generator: &RandomTokenGenerator,
        clock: &RealClock,
    };
    match uc.execute(&user, &presentee, kind, &input.code).await {
        Ok((codes, session)) => poser_session(Reponse::json(200, &RecoveryCodesView { recovery_codes: codes }), &state.identity, &session),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn token_n(state: &AppState, id: &Identity) -> Reponse {
    let Via::Session(session) = &id.via else {
        return Reponse::erreur(403, "Un jeton porteur s'obtient depuis une session.");
    };
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let uc = IssueBearerToken { tokens: &tokens, generator: &RandomTokenGenerator, clock: &RealClock };
    match uc.execute(&id.user, session).await {
        Ok(t) => Reponse::json(200, &TokenView { token: t.secret, token_type: "Bearer", expires_at: iso_de_unix(t.expires_at) }),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn logout_n(state: &AppState, id: &Identity) -> Reponse {
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let secret = match &id.via {
        Via::Session(s) | Via::Bearer(s) => s.clone(),
    };
    if let Err(e) = (LogOut { tokens: &tokens, generator: &RandomTokenGenerator }).execute(&secret).await {
        return depuis_erreur(e);
    }
    let fin_chez_le_fournisseur = match (&state.oidc, &id.via) {
        (Some(oidc), Via::Session(_)) => oidc.end_session_url().await,
        _ => None,
    };
    let rep = Reponse::json(200, &LogoutResult { logged_out: true, end_session_url: fin_chez_le_fournisseur });
    if matches!(id.via, Via::Session(_)) { effacer_session(rep, &state.identity) } else { rep }
}

pub async fn effacer_n(state: &AppState, id: &Identity, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    if !matches!(id.via, Via::Session(_)) {
        return Reponse::erreur(403, "L'effacement se demande depuis une session.");
    }
    let input: EffacementInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    if input.confirmation.trim() != PHRASE_EFFACEMENT {
        return depuis_erreur(Error::Validation(vec![format!("Recopiez « {PHRASE_EFFACEMENT} » pour confirmer.")]));
    }
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let uc = crate::application::protection::EffacerPersonne {
        accounts: &accounts,
        protecteur: super::protecteur(state),
        retention_s: crate::application::protection::RETENTION_JOURNAL_S,
    };
    match uc.execute(id.user.id()).await {
        Ok(_) => effacer_session(Reponse::json(200, &Erased { erased: true }), &state.identity),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn me_n(state: &AppState, id: &Identity) -> Reponse {
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    match (GetAccount { accounts: &accounts }).execute(&id.user).await {
        Ok(a) => Reponse::json(200, &AccountView::from(&a)),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn oidc_start_n(state: &AppState) -> Reponse {
    let Some(oidc) = &state.oidc else {
        return Reponse::erreur(404, "Authentification déléguée non configurée.");
    };
    use crate::domain::Clock as _;
    match oidc.start(&state.pool, RealClock.unix()).await {
        Ok(url) => Reponse::redirection(&url),
        Err(e) => {
            eprintln!("oidc : démarrage impossible : {e:?}");
            Reponse::erreur(503, "Fournisseur d'identité injoignable.")
        }
    }
}

/// Retour du fournisseur. Succès : session posée, retour à l'accueil. Échec : retour à l'accueil
/// avec un marqueur dans le fragment (jamais dans le journal d'accès), sans détail.
pub async fn oidc_callback_n(state: &AppState, code: &str, etat: &str) -> Reponse {
    let Some(oidc) = &state.oidc else {
        return Reponse::erreur(404, "Authentification déléguée non configurée.");
    };
    use crate::domain::Clock as _;
    let identite = match oidc.finish(&state.pool, code, etat, RealClock.unix()).await {
        Ok(i) => i,
        Err(OidcError::Unavailable(m)) => {
            eprintln!("oidc : fournisseur ou base indisponible : {m}");
            return Reponse::redirection("/#connexion-indisponible");
        }
        Err(e) => {
            eprintln!("oidc : retour refusé : {e:?}");
            return Reponse::redirection("/#connexion-refusee");
        }
    };
    let store = SqlxAccountRepository::new(state.pool.clone());
    let accounts = super::comptes(state, &store);
    let tokens = SqlxTokenRepository::new(state.pool.clone());
    let uc = LogInExternal { accounts: &accounts, tokens: &tokens, generator: &RandomTokenGenerator, ids: &UuidGenerator, clock: &RealClock };
    match uc.execute(&identite).await {
        Ok((_, session)) => poser_session(Reponse::redirection("/"), &state.identity, &session),
        Err(e) => {
            eprintln!("oidc : ouverture de session impossible : {e:?}");
            Reponse::redirection("/#connexion-indisponible")
        }
    }
}

// --- Adaptateur actix : annotations du contrat et traduction ---

#[utoipa::path(get, path = "/api/auth/config", operation_id = "authConfig", responses((status = 200, body = AuthConfig)))]
async fn config(state: web::Data<AppState>) -> HttpResponse {
    vers_actix(config_n(&state).await)
}

#[utoipa::path(post, path = "/api/auth/register", operation_id = "register", request_body = CredentialsInput,
    responses((status = 201, body = AccountView), (status = 400, body = ErrorList), (status = 403, body = ErrorBody),
        (status = 409, body = ErrorBody), (status = 413)))]
async fn register(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(register_n(&state, type_contenu(&req), &body).await)
}

#[utoipa::path(post, path = "/api/auth/login", operation_id = "login", request_body = CredentialsInput,
    responses((status = 200, body = LoginView), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody),
        (status = 429, body = ErrorBody, headers(("Retry-After" = i64, description = "Secondes avant le prochain essai")))))]
async fn login(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(login_n(&state, type_contenu(&req), &body).await)
}

/// Les entrées d'identité d'une route du second facteur (cookie partiel compris).
fn entrees_second_facteur<'a>(req: &'a HttpRequest, state: &AppState) -> EntreesIdentite<'a> {
    EntreesIdentite {
        methode: req.method().as_str(),
        authorization: None,
        cookie_session: cookie(req, state.identity.cookie_session()),
        cookie_preauth: cookie(req, state.identity.cookie_preauth()),
        cookie_csrf: cookie(req, state.identity.cookie_csrf()),
        entete_csrf: req.headers().get(ENTETE_CSRF).map(|v| v.as_bytes()),
    }
}

/// Second temps de la connexion (ADR-009) : code de l'application d'authentification (6 chiffres)
/// ou code de récupération. Consomme la session partielle et ouvre la session.
#[utoipa::path(post, path = "/api/auth/second-factor/verify", operation_id = "verifySecondFactor",
    security(("preauthCookie" = [], "csrfHeader" = [])), request_body = CodeInput,
    responses((status = 200, body = AccountView), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody),
        (status = 429, body = ErrorBody, headers(("Retry-After" = i64, description = "Secondes avant le prochain essai")))))]
async fn second_facteur_verify(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(verify_n(&state, entrees_second_facteur(&req, &state), type_contenu(&req), &body).await)
}

/// Tire un secret TOTP, rendu une seule fois ; le facteur reste inactif jusqu'à la confirmation.
#[utoipa::path(post, path = "/api/auth/second-factor/enrolment", operation_id = "startSecondFactorEnrolment",
    security(("preauthCookie" = [], "csrfHeader" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = EnrolmentView), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody),
        (status = 409, body = ErrorBody)))]
async fn second_facteur_enrolment(state: web::Data<AppState>, req: HttpRequest) -> HttpResponse {
    vers_actix(enrolment_n(&state, entrees_second_facteur(&req, &state)).await)
}

/// Active le facteur sur son premier code juste, remet dix codes de récupération, ouvre une session.
#[utoipa::path(post, path = "/api/auth/second-factor/enrolment/confirm", operation_id = "confirmSecondFactorEnrolment",
    security(("preauthCookie" = [], "csrfHeader" = []), ("sessionCookie" = [], "csrfHeader" = [])), request_body = CodeInput,
    responses((status = 200, body = RecoveryCodesView), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody), (status = 409, body = ErrorBody),
        (status = 429, body = ErrorBody, headers(("Retry-After" = i64, description = "Secondes avant le prochain essai")))))]
async fn second_facteur_confirm(state: web::Data<AppState>, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(confirm_n(&state, entrees_second_facteur(&req, &state), type_contenu(&req), &body).await)
}

/// Jeton porteur pour un client d'API : **seulement depuis une session** (cookie et en-tête
/// anti-falsification). Aucune route ne délivre de jeton sur le seul mot de passe.
#[utoipa::path(post, path = "/api/auth/token", operation_id = "issueToken",
    security(("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = TokenView), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody)))]
async fn token(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    vers_actix(token_n(&state, &id).await)
}

#[utoipa::path(post, path = "/api/auth/logout", operation_id = "logout", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = LogoutResult), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody)))]
async fn logout(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    vers_actix(logout_n(&state, &id).await)
}

#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
pub(crate) struct EffacementInput {
    confirmation: String,
}

/// Phrase à recopier pour effacer son compte : un clic égaré n'efface rien.
pub const PHRASE_EFFACEMENT: &str = "effacer mon compte";

/// `DELETE /api/auth/me` — droit à l'effacement, par la personne elle-même, **depuis une session**
/// (un jeton porteur volé n'efface pas un compte) et avec la phrase de confirmation. La clé de la
/// personne est détruite d'abord : ses données deviennent illisibles, sauvegardes comprises.
#[utoipa::path(delete, path = "/api/auth/me", operation_id = "eraseAccount",
    security(("sessionCookie" = [], "csrfHeader" = [])), request_body = EffacementInput,
    responses((status = 200, body = Erased), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody), (status = 413)))]
async fn effacer(state: web::Data<AppState>, id: Identity, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(effacer_n(&state, &id, type_contenu(&req), &body).await)
}

#[utoipa::path(get, path = "/api/auth/me", operation_id = "me", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = AccountView), (status = 401, body = ErrorBody)))]
async fn me(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    vers_actix(me_n(&state, &id).await)
}

#[utoipa::path(get, path = "/api/auth/oidc/start", operation_id = "oidcStart",
    responses((status = 303), (status = 404, body = ErrorBody), (status = 503, body = ErrorBody)))]
async fn oidc_start(state: web::Data<AppState>) -> HttpResponse {
    vers_actix(oidc_start_n(&state).await)
}

#[derive(Deserialize)]
pub struct Retour {
    pub code: Option<String>,
    pub state: Option<String>,
}

#[utoipa::path(get, path = "/api/auth/oidc/callback", operation_id = "oidcCallback",
    params(("code" = Option<String>, Query), ("state" = Option<String>, Query)),
    responses((status = 303), (status = 404, body = ErrorBody)))]
async fn oidc_callback(state: web::Data<AppState>, q: web::Query<Retour>) -> HttpResponse {
    let (code, etat) = (q.code.clone().unwrap_or_default(), q.state.clone().unwrap_or_default());
    vers_actix(oidc_callback_n(&state, &code, &etat).await)
}

/// Routes `/api/auth/*`.
pub fn configure(cfg: &mut web::ServiceConfig) {
    cfg.route("/api/auth/config", web::get().to(config))
        .route("/api/auth/register", web::post().to(register))
        .route("/api/auth/login", web::post().to(login))
        .route("/api/auth/token", web::post().to(token))
        .route("/api/auth/second-factor/verify", web::post().to(second_facteur_verify))
        .route("/api/auth/second-factor/enrolment", web::post().to(second_facteur_enrolment))
        .route("/api/auth/second-factor/enrolment/confirm", web::post().to(second_facteur_confirm))
        .route("/api/auth/logout", web::post().to(logout))
        .route("/api/auth/me", web::get().to(me))
        .route("/api/auth/me", web::delete().to(effacer))
        .route("/api/auth/oidc/start", web::get().to(oidc_start))
        .route("/api/auth/oidc/callback", web::get().to(oidc_callback));
}
