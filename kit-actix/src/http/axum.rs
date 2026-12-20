//! Second adaptateur HTTP : **Axum** (`TODO_HTTP=axum`). Mêmes routes, mêmes cas d'usage, même
//! contrat que l'adaptateur actix : chaque gestionnaire lit la requête, appelle le cœur neutre
//! (`super::*_n`, `super::auth::*_n`, `super::mesure::*_n`) et traduit sa [`Reponse`]. L'identité
//! (jeton porteur, cookie de session, double soumission) est établie par le même
//! [`super::auth::resoudre`]. Ne connaît aucun adaptateur concret : la composition reste dans
//! `super` (gate `architecture`, règle A4).
//!
//! Les cas d'usage d'identité prennent l'horloge par `&dyn Clock`, qui n'est pas `Sync` : leurs
//! futurs ne sont pas `Send`, ce qu'Axum exige. Le cœur neutre de chaque route s'exécute donc sur
//! le réservoir de fils bloquants de tokio ([`neutre`]), là où le hachage Argon2id a sa place,
//! sans rien changer au domaine ni à l'application.
//!
//! Comme actix : corps limités à 16 Kio (413), en-têtes de sécurité sur toutes les réponses,
//! journal d'une ligne par réponse 5xx (code, méthode, gabarit de route), front statique servi
//! depuis `PUBLIC_DIR` seulement, fichiers cachés jamais servis.

use ::axum::body::{Body, Bytes};
use ::axum::extract::rejection::{BytesRejection, PathRejection, QueryRejection};
use ::axum::extract::{DefaultBodyLimit, FromRequestParts, MatchedPath, Path, Query, Request, State};
use ::axum::http::header::{AUTHORIZATION, CONTENT_TYPE, COOKIE, SET_COOKIE};
use ::axum::http::request::Parts;
use ::axum::http::{HeaderMap, HeaderName, HeaderValue, StatusCode};
use ::axum::middleware::{self, Next};
use ::axum::response::{IntoResponse, Response};
use ::axum::routing::{get, post};
use ::axum::{Json, Router};
use tower_http::services::ServeDir;

use super::auth::{self, EntreesIdentite, Identity, Retour, CORPS_MAX, ENTETE_CSRF};
use super::mesure::{self, PersonneInput};
use super::reponse::{Reponse, EN_TETES_SECURITE};
use super::AppState;

/// Traduction d'une réponse neutre en réponse Axum.
fn vers_axum(r: Reponse) -> Response {
    let json = r.corps.is_some();
    let mut rep = Response::new(r.corps.map(Body::from).unwrap_or_else(Body::empty));
    *rep.status_mut() = StatusCode::from_u16(r.statut).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    let h = rep.headers_mut();
    if json {
        h.insert(CONTENT_TYPE, HeaderValue::from_static("application/json"));
    }
    for c in r.cookies {
        if let Ok(v) = HeaderValue::from_str(&c.to_string()) {
            h.append(SET_COOKIE, v);
        }
    }
    for (nom, valeur) in r.entetes {
        if let (Ok(n), Ok(v)) = (HeaderName::from_bytes(nom.as_bytes()), HeaderValue::from_str(&valeur)) {
            h.insert(n, v);
        }
    }
    rep
}

/// Exécute un cœur neutre sur un fil bloquant de tokio : son futur n'a pas à être `Send`. Une
/// panique y devient une 500 générique (journalisée par l'enveloppe), jamais une connexion coupée.
async fn neutre<R, F, Fut>(f: F) -> Result<R, Response>
where
    R: Send + 'static,
    F: FnOnce() -> Fut + Send + 'static,
    Fut: std::future::Future<Output = R>,
{
    let rt = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || rt.block_on(f()))
        .await
        .map_err(|_| vers_axum(Reponse::erreur(500, "Erreur interne.")))
}

/// Comme [`neutre`], pour un cœur qui rend une [`Reponse`].
async fn repondre<F, Fut>(f: F) -> Response
where
    F: FnOnce() -> Fut + Send + 'static,
    Fut: std::future::Future<Output = Reponse>,
{
    match neutre(f).await {
        Ok(r) => vers_axum(r),
        Err(r) => r,
    }
}

/// Valeur d'un cookie de la requête (en-têtes `Cookie`, paires `nom=valeur` séparées par `;`).
fn cookie(entetes: &HeaderMap, nom: &str) -> Option<String> {
    entetes
        .get_all(COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(';'))
        .filter_map(|paire| paire.trim().split_once('='))
        .find(|(n, _)| *n == nom)
        .map(|(_, v)| v.to_string())
}

fn type_contenu(entetes: &HeaderMap) -> Option<&str> {
    entetes.get(CONTENT_TYPE).and_then(|v| v.to_str().ok())
}

/// Extracteur : l'identité établie, sinon 401 ou 403, avant toute lecture du corps.
pub struct Ident(Identity);

impl FromRequestParts<AppState> for Ident {
    type Rejection = Response;

    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, Self::Rejection> {
        let methode = parts.method.as_str().to_string();
        let authorization = parts.headers.get(AUTHORIZATION).map(|v| v.as_bytes().to_vec());
        let cookie_session = cookie(&parts.headers, state.identity.cookie_session());
        let cookie_csrf = cookie(&parts.headers, state.identity.cookie_csrf());
        let entete_csrf = parts.headers.get(ENTETE_CSRF).map(|v| v.as_bytes().to_vec());
        let state = state.clone();
        let resultat = neutre(move || async move {
            let entrees = EntreesIdentite {
                methode: &methode,
                authorization: authorization.as_deref(),
                cookie_session,
                cookie_csrf,
                entete_csrf: entete_csrf.as_deref(),
            };
            auth::resoudre(&state, entrees).await.map_err(Reponse::from)
        })
        .await?;
        resultat.map(Ident).map_err(vers_axum)
    }
}

/// Corps lu dans la limite ; au-delà, 413 sans corps (comme actix, avant toute désérialisation).
fn corps_lu(corps: Result<Bytes, BytesRejection>) -> Result<Bytes, Response> {
    corps.map_err(|r| {
        let statut = if r.status() == StatusCode::PAYLOAD_TOO_LARGE { 413 } else { 400 };
        vers_axum(Reponse::vide(statut))
    })
}

/// Identifiant de chemin ; illisible (encodage invalide) : introuvable, comme un autre.
fn chemin(p: Result<Path<String>, PathRejection>) -> Result<String, Response> {
    p.map(|Path(id)| id).map_err(|_| vers_axum(Reponse::erreur(404, "Tâche introuvable.")))
}

// --- Santé et Todo ---

async fn sante(State(s): State<AppState>) -> Response {
    repondre(move || async move { super::sante_n(&s).await }).await
}

async fn lister(State(s): State<AppState>, Ident(id): Ident) -> Response {
    repondre(move || async move { super::lister_n(&s, &id).await }).await
}

async fn creer(State(s): State<AppState>, Ident(id): Ident, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => { let ct = type_contenu(&entetes).map(str::to_string); repondre(move || async move { super::creer_n(&s, &id, ct.as_deref(), &c).await }).await }
        Err(r) => r,
    }
}

async fn lire(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => repondre(move || async move { super::lire_n(&s, &id, &todo).await }).await,
        Err(r) => r,
    }
}

async fn basculer(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => repondre(move || async move { super::basculer_n(&s, &id, &todo).await }).await,
        Err(r) => r,
    }
}

async fn supprimer(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => repondre(move || async move { super::supprimer_n(&s, &id, &todo).await }).await,
        Err(r) => r,
    }
}

// --- Identité ---

async fn config(State(s): State<AppState>) -> Response {
    repondre(move || async move { auth::config_n(&s).await }).await
}

async fn inscrire(State(s): State<AppState>, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => { let ct = type_contenu(&entetes).map(str::to_string); repondre(move || async move { auth::register_n(&s, ct.as_deref(), &c).await }).await }
        Err(r) => r,
    }
}

async fn connecter(State(s): State<AppState>, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => { let ct = type_contenu(&entetes).map(str::to_string); repondre(move || async move { auth::login_n(&s, ct.as_deref(), &c).await }).await }
        Err(r) => r,
    }
}

async fn jeton(State(s): State<AppState>, Ident(id): Ident) -> Response {
    repondre(move || async move { auth::token_n(&s, &id).await }).await
}

async fn deconnecter(State(s): State<AppState>, Ident(id): Ident) -> Response {
    repondre(move || async move { auth::logout_n(&s, &id).await }).await
}

async fn moi(State(s): State<AppState>, Ident(id): Ident) -> Response {
    repondre(move || async move { auth::me_n(&s, &id).await }).await
}

async fn effacer(State(s): State<AppState>, Ident(id): Ident, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => { let ct = type_contenu(&entetes).map(str::to_string); repondre(move || async move { auth::effacer_n(&s, &id, ct.as_deref(), &c).await }).await }
        Err(r) => r,
    }
}

async fn oidc_debut(State(s): State<AppState>) -> Response {
    repondre(move || async move { auth::oidc_start_n(&s).await }).await
}

async fn oidc_retour(State(s): State<AppState>, q: Result<Query<Retour>, QueryRejection>) -> Response {
    let Ok(Query(q)) = q else {
        return vers_axum(Reponse::vide(400));
    };
    let (code, etat) = (q.code.unwrap_or_default(), q.state.unwrap_or_default());
    repondre(move || async move { auth::oidc_callback_n(&s, &code, &etat).await }).await
}

// --- Module de mesure (hors contrat, monté si CHIFFREMENT est posé) ---

async fn personne_ecrire(State(s): State<AppState>, corps: Result<Json<PersonneInput>, ::axum::extract::rejection::JsonRejection>) -> Response {
    match corps {
        Ok(Json(p)) => repondre(move || async move { mesure::ecrire_n(&s, &p).await }).await,
        Err(r) => r.into_response(),
    }
}

async fn personne_relire(State(s): State<AppState>, Path(id): Path<String>) -> Response {
    repondre(move || async move { mesure::relire_n(&s, &id).await }).await
}

async fn mesure_compteurs(State(s): State<AppState>) -> Response {
    repondre(move || async move { mesure::compteurs_n(&s).await }).await
}

// --- Enveloppe : en-têtes de sécurité, journal des 5xx, fichiers cachés ---

/// Gabarit de la route servie, posé sur la réponse pour le journal des 5xx.
#[derive(Clone)]
struct Motif(String);

async fn noter_motif(motif: MatchedPath, req: Request, next: Next) -> Response {
    let motif = motif.as_str().to_string();
    let mut rep = next.run(req).await;
    rep.extensions_mut().insert(Motif(motif));
    rep
}

/// En-têtes de sécurité sur toutes les réponses ; une ligne `réponse 5xx <code> <méthode> <motif>`
/// par erreur du serveur, jamais le chemin réel ni la requête (CWE-532). Les fichiers cachés
/// (`.env`, `.git`), même encodés, sont introuvables avant d'atteindre le front statique.
async fn enveloppe(req: Request, next: Next) -> Response {
    let methode = req.method().clone();
    let cache = req
        .uri()
        .path()
        .to_ascii_lowercase()
        .split('/')
        .any(|segment| segment.starts_with('.') || segment.starts_with("%2e"));
    let mut rep = if cache { StatusCode::NOT_FOUND.into_response() } else { next.run(req).await };
    let h = rep.headers_mut();
    for (nom, valeur) in EN_TETES_SECURITE {
        if let Ok(nom) = HeaderName::from_bytes(nom.to_ascii_lowercase().as_bytes()) {
            h.entry(nom).or_insert(HeaderValue::from_static(valeur));
        }
    }
    if rep.status().is_server_error() {
        let motif = rep.extensions().get::<Motif>().map(|m| m.0.clone()).unwrap_or_else(|| "(hors route)".into());
        eprintln!("réponse 5xx {} {} {}", rep.status().as_u16(), methode, motif);
    }
    rep
}

/// L'application Axum complète : API, module de mesure s'il est monté, front statique.
pub fn routeur(state: AppState, public: &str) -> Router {
    let mut api = Router::new()
        .route("/api/health", get(sante))
        .route("/api/auth/config", get(config))
        .route("/api/auth/register", post(inscrire))
        .route("/api/auth/login", post(connecter))
        .route("/api/auth/token", post(jeton))
        .route("/api/auth/logout", post(deconnecter))
        .route("/api/auth/me", get(moi).delete(effacer))
        .route("/api/auth/oidc/start", get(oidc_debut))
        .route("/api/auth/oidc/callback", get(oidc_retour))
        .route("/api/todos", get(lister).post(creer))
        .route("/api/todos/{id}", get(lire).patch(basculer).delete(supprimer));
    if state.mesure.is_some() {
        api = api
            .route("/api/personnes", post(personne_ecrire))
            .route("/api/personnes/{id}", get(personne_relire))
            .route("/api/mesure/compteurs", get(mesure_compteurs));
    }
    api.route_layer(middleware::from_fn(noter_motif))
        .layer(DefaultBodyLimit::max(CORPS_MAX))
        .fallback_service(ServeDir::new(public).append_index_html_on_directories(true))
        .layer(middleware::from_fn(enveloppe))
        .with_state(state)
}

/// Écoute et sert jusqu'à l'arrêt.
pub async fn servir(state: AppState, host: &str, port: u16, public: &str) -> std::io::Result<()> {
    let ecoute = tokio::net::TcpListener::bind((host, port)).await?;
    ::axum::serve(ecoute, routeur(state, public)).await
}
