//! Second adaptateur HTTP : **Axum** (`TODO_HTTP=axum`). Mêmes routes, mêmes cas d'usage, même
//! contrat que l'adaptateur actix : chaque gestionnaire lit la requête, appelle le cœur neutre
//! (`super::*_n`, `super::auth::*_n`, `super::mesure::*_n`) et traduit sa [`Reponse`]. L'identité
//! (jeton porteur, cookie de session, double soumission) est établie par le même
//! [`super::auth::resoudre`]. Ne connaît aucun adaptateur concret : la composition reste dans
//! `super` (gate `architecture`, règle A4).
//!
//! Comme actix : corps limités à 16 Kio (413), en-têtes de sécurité sur toutes les réponses,
//! journal d'une ligne par réponse (méthode, gabarit de route, version, code), front statique servi
//! depuis `PUBLIC_DIR` seulement, fichiers cachés jamais servis.

use ::axum::body::{Body, Bytes};
use ::axum::extract::rejection::{BytesRejection, PathRejection, QueryRejection};
use ::axum::extract::{DefaultBodyLimit, FromRequestParts, MatchedPath, Path, Query, Request, State};
use ::axum::http::header::{AUTHORIZATION, CONTENT_TYPE, COOKIE, SET_COOKIE};
use ::axum::http::request::Parts;
use ::axum::http::{HeaderMap, HeaderName, HeaderValue, Method, StatusCode};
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
        let entrees = EntreesIdentite {
            methode: parts.method.as_str(),
            authorization: parts.headers.get(AUTHORIZATION).map(|v| v.as_bytes()),
            cookie_session: cookie(&parts.headers, state.identity.cookie_session()),
            cookie_preauth: None,
            cookie_csrf: cookie(&parts.headers, state.identity.cookie_csrf()),
            entete_csrf: parts.headers.get(ENTETE_CSRF).map(|v| v.as_bytes()),
        };
        auth::resoudre(state, entrees).await.map(Ident).map_err(|r| vers_axum(r.into()))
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
    vers_axum(super::sante_n(&s).await)
}

async fn lister(State(s): State<AppState>, Ident(id): Ident) -> Response {
    vers_axum(super::lister_n(&s, &id).await)
}

async fn creer(State(s): State<AppState>, Ident(id): Ident, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(super::creer_n(&s, &id, type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn lire(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => vers_axum(super::lire_n(&s, &id, &todo).await),
        Err(r) => r,
    }
}

async fn basculer(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => vers_axum(super::basculer_n(&s, &id, &todo).await),
        Err(r) => r,
    }
}

async fn supprimer(State(s): State<AppState>, Ident(id): Ident, p: Result<Path<String>, PathRejection>) -> Response {
    match chemin(p) {
        Ok(todo) => vers_axum(super::supprimer_n(&s, &id, &todo).await),
        Err(r) => r,
    }
}

// --- Identité ---

async fn config(State(s): State<AppState>) -> Response {
    vers_axum(auth::config_n(&s).await)
}

async fn inscrire(State(s): State<AppState>, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(auth::register_n(&s, type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn connecter(State(s): State<AppState>, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(auth::login_n(&s, type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn jeton(State(s): State<AppState>, Ident(id): Ident) -> Response {
    vers_axum(auth::token_n(&s, &id).await)
}

/// Entrées d'identité d'une route du second facteur : cookies de session, partiel et
/// anti-falsification ; jamais l'en-tête `Authorization` (un jeton porteur n'y vaut rien).
fn entrees_second_facteur<'a>(methode: &'a Method, entetes: &'a HeaderMap, s: &AppState) -> EntreesIdentite<'a> {
    EntreesIdentite {
        methode: methode.as_str(),
        authorization: None,
        cookie_session: cookie(entetes, s.identity.cookie_session()),
        cookie_preauth: cookie(entetes, s.identity.cookie_preauth()),
        cookie_csrf: cookie(entetes, s.identity.cookie_csrf()),
        entete_csrf: entetes.get(ENTETE_CSRF).map(|v| v.as_bytes()),
    }
}

async fn second_facteur_verifier(State(s): State<AppState>, methode: Method, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(auth::verify_n(&s, entrees_second_facteur(&methode, &entetes, &s), type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn second_facteur_enroler(State(s): State<AppState>, methode: Method, entetes: HeaderMap) -> Response {
    vers_axum(auth::enrolment_n(&s, entrees_second_facteur(&methode, &entetes, &s)).await)
}

async fn second_facteur_confirmer(State(s): State<AppState>, methode: Method, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(auth::confirm_n(&s, entrees_second_facteur(&methode, &entetes, &s), type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn deconnecter(State(s): State<AppState>, Ident(id): Ident) -> Response {
    vers_axum(auth::logout_n(&s, &id).await)
}

async fn moi(State(s): State<AppState>, Ident(id): Ident) -> Response {
    vers_axum(auth::me_n(&s, &id).await)
}

async fn effacer(State(s): State<AppState>, Ident(id): Ident, entetes: HeaderMap, corps: Result<Bytes, BytesRejection>) -> Response {
    match corps_lu(corps) {
        Ok(c) => vers_axum(auth::effacer_n(&s, &id, type_contenu(&entetes), &c).await),
        Err(r) => r,
    }
}

async fn oidc_debut(State(s): State<AppState>) -> Response {
    vers_axum(auth::oidc_start_n(&s).await)
}

async fn oidc_retour(State(s): State<AppState>, q: Result<Query<Retour>, QueryRejection>) -> Response {
    let Ok(Query(q)) = q else {
        return vers_axum(Reponse::vide(400));
    };
    let (code, etat) = (q.code.unwrap_or_default(), q.state.unwrap_or_default());
    vers_axum(auth::oidc_callback_n(&s, &code, &etat).await)
}

// --- Module de mesure (hors contrat, monté si CHIFFREMENT est posé) ---

async fn personne_ecrire(State(s): State<AppState>, corps: Result<Json<PersonneInput>, ::axum::extract::rejection::JsonRejection>) -> Response {
    match corps {
        Ok(Json(p)) => vers_axum(mesure::ecrire_n(&s, &p).await),
        Err(r) => r.into_response(),
    }
}

async fn personne_relire(State(s): State<AppState>, Path(id): Path<String>) -> Response {
    vers_axum(mesure::relire_n(&s, &id).await)
}

async fn mesure_compteurs(State(s): State<AppState>) -> Response {
    vers_axum(mesure::compteurs_n(&s).await)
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

/// En-têtes de sécurité sur toutes les réponses ; une ligne d'accès par réponse
/// ([`super::ligne_de_journal`] : motif de route, jamais le chemin réel ni la requête, CWE-532).
/// Les fichiers cachés (`.env`, `.git`), même encodés, sont introuvables avant d'atteindre le front
/// statique.
async fn enveloppe(req: Request, next: Next) -> Response {
    let methode = req.method().clone();
    let version = req.version();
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
    let motif = rep.extensions().get::<Motif>().map(|m| m.0.clone()).unwrap_or_else(|| "(hors route)".into());
    eprintln!("{}", super::ligne_de_journal(methode.as_str(), &motif, version, rep.status().as_u16()));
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
        .route("/api/auth/second-factor/verify", post(second_facteur_verifier))
        .route("/api/auth/second-factor/enrolment", post(second_facteur_enroler))
        .route("/api/auth/second-factor/enrolment/confirm", post(second_facteur_confirmer))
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
