//! Couche HTTP — deux adaptateurs interchangeables par `TODO_HTTP` : **actix-web** (défaut, ce
//! module, `auth`, `mesure` ; source des annotations du contrat) et **Axum** (`axum`). Chaque route
//! a un cœur NEUTRE (suffixe `_n`, rend une [`reponse::Reponse`]) qui appelle les cas d'usage ;
//! chaque adaptateur ne fait que lire la requête et traduire la réponse. Ainsi les deux servent les
//! mêmes codes, corps, cookies et en-têtes. actix et Axum ne fuient pas hors d'ici.

use actix_web::{web, HttpRequest, HttpResponse};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use sqlx::postgres::PgPool;

/// Routes du module de mesure du chiffrement (foyer#28), montées si `CHIFFREMENT` est posé.
pub mod mesure;
/// Identité : extracteur `Identity`, cookies, double soumission, routes `/api/auth/*` (foyer#32).
pub mod auth;
/// Spec généré depuis les annotations, comparé au contrat écrit en conception (foyer#90).
pub mod contrat;
/// Réponse neutre, partagée par les deux adaptateurs.
pub mod reponse;
/// Second adaptateur HTTP : Axum (`TODO_HTTP=axum`).
pub mod axum;

use crate::adapter::identity::Argon2Hasher;
use crate::adapter::oidc::OidcClient;
use crate::adapter::chiffrement::ChiffreurChoisi;
use crate::adapter::coffre::{CoffreChoisi, ProtectionMontee};
use crate::adapter::identity::SqlxAccountRepository;
use crate::domain::comptes::AccountProtege;
use crate::adapter::{Persistance, RealClock, RepoChoisi, UuidGenerator};
use crate::domain::protection::Protecteur;
use crate::domain::TodoProtege;
use crate::application::{CreateTodo, DeleteTodo, GetTodo, ListTodos, ToggleTodo};
use crate::domain::Todo;
use auth::{type_contenu, Identity, IdentityConfig};
use reponse::{corps_json, depuis_erreur, Reponse, EN_TETES_SECURITE};

#[derive(Clone)]
pub struct AppState {
    pub pool: PgPool,
    /// Adaptateur de persistance retenu (`TODO_PERSISTENCE`).
    pub persistance: Persistance,
    /// Module de mesure du chiffrement ; `None` par défaut.
    pub mesure: Option<std::sync::Arc<mesure::Mesure>>,
    /// Réglages d'identité (`TODO_IDENTITE`, `TODO_REGISTRATION`, cookies).
    pub identity: IdentityConfig,
    /// Hacheur Argon2id (porte l'empreinte factice d'un compte inconnu).
    pub hasher: Argon2Hasher,
    /// Client OpenID Connect, présent seulement en mode `oidc`.
    pub oidc: Option<OidcClient>,
    /// Protection des données (`TODO_PROTECTION`) : niveau, chiffreur, coffre de clés.
    pub protection: std::sync::Arc<ProtectionMontee>,
    /// Boîte du secret TOTP (`TODO_MFA_KEY`) ; `None` en mode `oidc`, ou sous `suspendu` sans clé.
    pub boite_mfa: Option<crate::adapter::identity::second_facteur::BoiteAes>,
}

/// Vue publique d'un todo : le propriétaire n'en sort jamais.
#[derive(Serialize, ToSchema)]
pub(crate) struct TodoView {
    id: String,
    title: String,
    done: bool,
    #[serde(rename = "createdAt")]
    #[schema(format = DateTime)]
    created_at: String,
    #[serde(rename = "updatedAt")]
    #[schema(format = DateTime)]
    updated_at: String,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct TodoList {
    items: Vec<TodoView>,
}

#[derive(Serialize, ToSchema)]
pub(crate) struct Deleted {
    deleted: bool,
}

/// Santé : état, mode d'identité, niveau de protection. Aucun détail sur la cause.
#[derive(Serialize, ToSchema)]
pub(crate) struct Health {
    status: &'static str,
    identite: &'static str,
    protection: &'static str,
    /// Réglage du second facteur de l'instance : exige, facultatif ou suspendu (ADR-009)
    #[serde(rename = "secondFactor")]
    second_factor: &'static str,
}

/// Corps d'erreur ; décrit pour le contrat (les erreurs sont écrites par `reponse::depuis_erreur`).
#[derive(Serialize, ToSchema)]
#[schema(as = Error)]
pub(crate) struct ErrorBody {
    error: String,
}

/// Erreurs de validation (400).
#[derive(Serialize, ToSchema)]
pub(crate) struct ErrorList {
    errors: Vec<String>,
}

impl From<&Todo> for TodoView {
    fn from(t: &Todo) -> Self {
        Self {
            id: t.id().to_string(),
            title: t.title().to_string(),
            done: t.done(),
            created_at: t.created_at().to_string(),
            updated_at: t.updated_at().to_string(),
        }
    }
}

/// Le seul champ accepté à la création : un champ propriétaire (ou tout autre) est refusé.
#[derive(Deserialize, ToSchema)]
#[serde(deny_unknown_fields)]
#[schema(as = TodoCreateInput)]
pub(crate) struct CreateInput {
    title: String,
}

/// Traduction d'une réponse neutre en réponse actix.
pub(crate) fn vers_actix(r: Reponse) -> HttpResponse {
    let statut = actix_web::http::StatusCode::from_u16(r.statut).unwrap_or(actix_web::http::StatusCode::INTERNAL_SERVER_ERROR);
    let mut rep = HttpResponse::build(statut);
    for c in r.cookies {
        rep.append_header((actix_web::http::header::SET_COOKIE, c.to_string()));
    }
    for (nom, valeur) in r.entetes {
        rep.insert_header((nom, valeur));
    }
    match r.corps {
        Some(corps) => rep.content_type("application/json").body(corps),
        None => rep.finish(),
    }
}

fn store(state: &AppState) -> RepoChoisi {
    state.persistance.repo(&state.pool)
}

/// Protecteur du niveau retenu (clair ou par personne).
pub(crate) fn protecteur(state: &AppState) -> Protecteur<'_, ChiffreurChoisi, CoffreChoisi> {
    let p = &state.protection;
    Protecteur { niveau: p.niveau, chiffreur: &p.chiffreur, coffre: &p.coffre, ids: &UuidGenerator, clock: &RealClock }
}

/// Le dépôt des comptes : le stockage SQL, courriel protégé selon le niveau retenu.
pub(crate) fn comptes<'a>(state: &'a AppState, store: &'a SqlxAccountRepository) -> AccountProtege<'a, SqlxAccountRepository, ChiffreurChoisi, CoffreChoisi> {
    AccountProtege { store, protecteur: protecteur(state) }
}

/// Le dépôt des todos : le stockage retenu, protégé selon le niveau retenu.
fn repo<'a>(state: &'a AppState, s: &'a RepoChoisi) -> TodoProtege<'a, RepoChoisi, ChiffreurChoisi, CoffreChoisi> {
    TodoProtege { store: s, protecteur: protecteur(state) }
}

/// Journal d'accès : une ligne [`ligne_de_journal`] par réponse sur la sortie d'erreur, avec le
/// **motif** de la route, jamais le chemin réel ni la requête (identifiants, paramètres : CWE-532).
/// Les contrôles dynamiques (`fuzz`, `dast`) y lisent les statuts (`harness/dast_verdict.py`,
/// commun aux trois kits) : sans réponse lue, ils rougissent ; une 5xx sous attaque y laisse sa trace.
pub async fn journal_reponses(
    req: actix_web::dev::ServiceRequest,
    next: actix_web::middleware::Next<impl actix_web::body::MessageBody>,
) -> Result<actix_web::dev::ServiceResponse<impl actix_web::body::MessageBody>, actix_web::Error> {
    let res = next.call(req).await?;
    let motif = res.request().match_pattern().unwrap_or_else(|| "(hors route)".into());
    eprintln!("{}", ligne_de_journal(res.request().method().as_str(), &motif, res.request().version(), res.status().as_u16()));
    Ok(res)
}

/// `réponse "<MÉTHODE> <motif> HTTP/1.1" <code>` : la forme d'une ligne d'accès, lue par
/// `harness/dast_verdict.py` comme celle d'uvicorn (kit-fastapi).
pub fn ligne_de_journal(methode: &str, motif: &str, version: impl std::fmt::Debug, code: u16) -> String {
    format!("réponse \"{methode} {motif} {version:?}\" {code}")
}

/// En-têtes de sécurité ([`EN_TETES_SECURITE`]) posés sur **toutes** les réponses actix.
pub fn en_tetes_securite() -> actix_web::middleware::DefaultHeaders {
    EN_TETES_SECURITE.iter().fold(actix_web::middleware::DefaultHeaders::new(), |d, (n, v)| d.add((*n, *v)))
}

// --- Cœur neutre des routes santé et Todo, partagé par les deux adaptateurs ---

/// Le coffre de clés compte : sans lui, les données protégées sont indisponibles.
pub async fn sante_n(state: &AppState) -> Reponse {
    let base = sqlx::query_scalar::<_, i32>("SELECT 1").fetch_one(&state.pool).await.is_ok();
    let coffre = match state.protection.pool() {
        Some(p) => sqlx::query_scalar::<_, i32>("SELECT 1").fetch_one(p).await.is_ok(),
        None => true,
    };
    let corps = Health {
        status: if base && coffre { "ok" } else { "indisponible" },
        identite: state.identity.mode.as_str(),
        protection: state.protection.niveau.as_str(),
        second_factor: state.identity.second_facteur_affiche(),
    };
    Reponse::json(if base && coffre { 200 } else { 503 }, &corps)
}

pub async fn lister_n(state: &AppState, id: &Identity) -> Reponse {
    let s = store(state);
    let r = repo(state, &s);
    match (ListTodos { repo: &r }).execute(&id.user).await {
        Ok(todos) => Reponse::json(200, &TodoList { items: todos.iter().map(TodoView::from).collect() }),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn creer_n(state: &AppState, id: &Identity, type_contenu: Option<&str>, body: &[u8]) -> Reponse {
    let input: CreateInput = match corps_json(type_contenu, body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let s = store(state);
    let r = repo(state, &s);
    let uc = CreateTodo { repo: &r, clock: &RealClock, ids: &UuidGenerator };
    match uc.execute(&id.user, &input.title).await {
        Ok(todo) => Reponse::json(201, &TodoView::from(&todo)),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn lire_n(state: &AppState, id: &Identity, todo: &str) -> Reponse {
    let s = store(state);
    let r = repo(state, &s);
    match (GetTodo { repo: &r }).execute(&id.user, todo).await {
        Ok(todo) => Reponse::json(200, &TodoView::from(&todo)),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn basculer_n(state: &AppState, id: &Identity, todo: &str) -> Reponse {
    let s = store(state);
    let r = repo(state, &s);
    let uc = ToggleTodo { repo: &r, clock: &RealClock };
    match uc.execute(&id.user, todo).await {
        Ok(todo) => Reponse::json(200, &TodoView::from(&todo)),
        Err(e) => depuis_erreur(e),
    }
}

pub async fn supprimer_n(state: &AppState, id: &Identity, todo: &str) -> Reponse {
    let s = store(state);
    let r = repo(state, &s);
    match (DeleteTodo { repo: &r }).execute(&id.user, todo).await {
        Ok(()) => Reponse::json(200, &Deleted { deleted: true }),
        Err(e) => depuis_erreur(e),
    }
}

// --- Adaptateur actix : annotations du contrat et traduction ---

/// Sonde de santé : 200 si la base répond, 503 sinon. Publique, sans détail.
#[utoipa::path(get, path = "/api/health", operation_id = "health",
    responses((status = 200, body = Health), (status = 503, body = Health)))]
async fn health(state: web::Data<AppState>) -> HttpResponse {
    vers_actix(sante_n(&state).await)
}

#[utoipa::path(get, path = "/api/todos", operation_id = "listTodos", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = TodoList), (status = 401, body = ErrorBody)))]
async fn list(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    vers_actix(lister_n(&state, &id).await)
}

#[utoipa::path(post, path = "/api/todos", operation_id = "createTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    request_body = CreateInput,
    responses((status = 201, body = TodoView), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody), (status = 413)))]
async fn create(state: web::Data<AppState>, id: Identity, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    vers_actix(creer_n(&state, &id, type_contenu(&req), &body).await)
}

#[utoipa::path(get, path = "/api/todos/{id}", operation_id = "getTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = TodoView), (status = 401, body = ErrorBody), (status = 404, body = ErrorBody)))]
async fn get(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    vers_actix(lire_n(&state, &id, &todo).await)
}

#[utoipa::path(patch, path = "/api/todos/{id}", operation_id = "toggleTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = TodoView), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody),
        (status = 404, body = ErrorBody)))]
async fn toggle(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    vers_actix(basculer_n(&state, &id, &todo).await)
}

#[utoipa::path(delete, path = "/api/todos/{id}", operation_id = "deleteTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = Deleted), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody),
        (status = 404, body = ErrorBody)))]
async fn delete(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    vers_actix(supprimer_n(&state, &id, &todo).await)
}

/// Enregistre les routes REST : santé, identité, périmètre Todo. Corps limités à 16 Kio (413).
pub fn configure(cfg: &mut web::ServiceConfig) {
    cfg.app_data(web::PayloadConfig::new(auth::CORPS_MAX))
        .route("/api/health", web::get().to(health))
        .configure(auth::configure)
        .service(
            web::resource("/api/todos")
                .route(web::get().to(list))
                .route(web::post().to(create)),
        )
        .service(
            web::resource("/api/todos/{id}")
                .route(web::get().to(get))
                .route(web::patch().to(toggle))
                .route(web::delete().to(delete)),
        );
}

#[cfg(test)]
mod journal {
    #[test] // @security — la ligne d'accès porte le motif de route et le statut, rien de la requête
    fn ligne_lue_par_le_verdict_commun() {
        assert_eq!(
            super::ligne_de_journal("GET", "/api/todos/{id}", actix_web::http::Version::HTTP_11, 503),
            "réponse \"GET /api/todos/{id} HTTP/1.1\" 503"
        );
    }
}
