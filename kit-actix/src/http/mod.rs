//! Adaptateur HTTP (actix-web) — seule couche qui traduit les erreurs du domaine en codes HTTP.
//! Câble les routes REST du périmètre Todo vers les use-cases. actix ne fuit pas hors d'ici.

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

use crate::adapter::identity::Argon2Hasher;
use crate::adapter::oidc::OidcClient;
use crate::adapter::chiffrement::ChiffreurChoisi;
use crate::adapter::coffre::{CoffreChoisi, ProtectionMontee};
use crate::adapter::identity::SqlxAccountRepository;
use crate::domain::comptes::AccountProtege;
use crate::adapter::{Persistance, RealClock, RepoChoisi, UuidGenerator};
use crate::domain::protection::Protecteur;
use crate::domain::TodoProtege;
use crate::application::{CreateTodo, DeleteTodo, Error, GetTodo, ListTodos, ToggleTodo};
use crate::domain::Todo;
use auth::{corps, Identity, IdentityConfig};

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
}

/// Corps d'erreur ; décrit pour le contrat (les erreurs sont écrites par `err_response`).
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

pub(crate) fn err_response(e: Error) -> HttpResponse {
    match e {
        Error::Validation(errors) => HttpResponse::BadRequest().json(serde_json::json!({ "errors": errors })),
        // « Compte inconnu » et « mauvais mot de passe » : même code, même corps.
        Error::Unauthenticated => {
            HttpResponse::Unauthorized().json(serde_json::json!({ "error": "Authentification requise ou identifiants incorrects." }))
        }
        // Un todo d'autrui et un identifiant inexistant : même 404, même corps.
        Error::NotFound(_) => HttpResponse::NotFound().json(serde_json::json!({ "error": "Tâche introuvable." })),
        Error::Conflict(m) => HttpResponse::Conflict().json(serde_json::json!({ "error": m })),
        Error::Locked(attente) => HttpResponse::TooManyRequests()
            .insert_header(("Retry-After", attente.to_string()))
            .json(serde_json::json!({ "error": "Trop d'essais : compte verrouillé pour un temps." })),
        // Le service de clés ne répond pas : on refuse, sans aucun champ (foyer#28, @negative).
        Error::Indisponible(_) => HttpResponse::ServiceUnavailable()
            .json(serde_json::json!({ "error": "Service de clés indisponible." })),
        // Erreur interne générique : ni message du pilote, ni trace (le détail va au journal).
        Error::Repo(m) => {
            eprintln!("erreur interne : {m}");
            HttpResponse::InternalServerError().json(serde_json::json!({ "error": "Erreur interne." }))
        }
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

/// En-têtes de sécurité posés sur **toutes** les réponses (pages, fichiers, API, erreurs). Ils
/// sont émis par l'application : sur un hébergement infogéré, rien ne garantit qu'un frontal les
/// ajoute.
/// Journal des réponses 5xx : une ligne `réponse 5xx <code> <méthode> <motif de route>` sur la
/// sortie d'erreur, jamais le chemin réel ni la requête (identifiants, paramètres : CWE-532). Les
/// contrôles dynamiques (`fuzz`, `dast`) comptent ces lignes : sans elles, une erreur du serveur
/// sous attaque ne laisserait aucune trace.
pub async fn journal_5xx(
    req: actix_web::dev::ServiceRequest,
    next: actix_web::middleware::Next<impl actix_web::body::MessageBody>,
) -> Result<actix_web::dev::ServiceResponse<impl actix_web::body::MessageBody>, actix_web::Error> {
    let res = next.call(req).await?;
    if res.status().is_server_error() {
        let motif = res.request().match_pattern().unwrap_or_else(|| "(hors route)".into());
        eprintln!("réponse 5xx {} {} {}", res.status().as_u16(), res.request().method(), motif);
    }
    Ok(res)
}

pub fn en_tetes_securite() -> actix_web::middleware::DefaultHeaders {
    actix_web::middleware::DefaultHeaders::new()
        .add(("Strict-Transport-Security", "max-age=31536000"))
        .add(("X-Content-Type-Options", "nosniff"))
        .add(("X-Frame-Options", "DENY"))
        // Ni inclusion en cadre, ni base détournée, ni envoi de formulaire ailleurs. Rien de plus
        // strict ici : la page de démonstration charge son îlot depuis la même origine.
        .add(("Content-Security-Policy", "frame-ancestors 'none'; base-uri 'self'; form-action 'self'"))
        .add(("Referrer-Policy", "no-referrer"))
}

/// Sonde de santé : 200 si la base répond, 503 sinon. Publique, sans détail.
#[utoipa::path(get, path = "/api/health", operation_id = "health",
    responses((status = 200, body = Health), (status = 503, body = Health)))]
/// Le coffre de clés compte : sans lui, les données protégées sont indisponibles.
async fn health(state: web::Data<AppState>) -> HttpResponse {
    let base = sqlx::query_scalar::<_, i32>("SELECT 1").fetch_one(&state.pool).await.is_ok();
    let coffre = match state.protection.pool() {
        Some(p) => sqlx::query_scalar::<_, i32>("SELECT 1").fetch_one(p).await.is_ok(),
        None => true,
    };
    let corps = Health {
        status: if base && coffre { "ok" } else { "indisponible" },
        identite: state.identity.mode.as_str(),
        protection: state.protection.niveau.as_str(),
    };
    if base && coffre { HttpResponse::Ok().json(corps) } else { HttpResponse::ServiceUnavailable().json(corps) }
}

#[utoipa::path(get, path = "/api/todos", operation_id = "listTodos", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    responses((status = 200, body = TodoList), (status = 401, body = ErrorBody)))]
async fn list(state: web::Data<AppState>, id: Identity) -> HttpResponse {
    let s = store(&state);
    let r = repo(&state, &s);
    match (ListTodos { repo: &r }).execute(&id.user).await {
        Ok(todos) => {
            let items: Vec<TodoView> = todos.iter().map(TodoView::from).collect();
            HttpResponse::Ok().json(TodoList { items })
        }
        Err(e) => err_response(e),
    }
}

#[utoipa::path(post, path = "/api/todos", operation_id = "createTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])),
    request_body = CreateInput,
    responses((status = 201, body = TodoView), (status = 400, body = ErrorList), (status = 401, body = ErrorBody),
        (status = 403, body = ErrorBody), (status = 413)))]
async fn create(state: web::Data<AppState>, id: Identity, req: HttpRequest, body: web::Bytes) -> HttpResponse {
    let input: CreateInput = match corps(&req, &body) {
        Ok(i) => i,
        Err(r) => return r,
    };
    let s = store(&state);
    let r = repo(&state, &s);
    let uc = CreateTodo { repo: &r, clock: &RealClock, ids: &UuidGenerator };
    match uc.execute(&id.user, &input.title).await {
        Ok(todo) => HttpResponse::Created().json(TodoView::from(&todo)),
        Err(e) => err_response(e),
    }
}

#[utoipa::path(get, path = "/api/todos/{id}", operation_id = "getTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = TodoView), (status = 401, body = ErrorBody), (status = 404, body = ErrorBody)))]
async fn get(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    let s = store(&state);
    let r = repo(&state, &s);
    match (GetTodo { repo: &r }).execute(&id.user, &todo).await {
        Ok(todo) => HttpResponse::Ok().json(TodoView::from(&todo)),
        Err(e) => err_response(e),
    }
}

#[utoipa::path(patch, path = "/api/todos/{id}", operation_id = "toggleTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = TodoView), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody),
        (status = 404, body = ErrorBody)))]
async fn toggle(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    let s = store(&state);
    let r = repo(&state, &s);
    let uc = ToggleTodo { repo: &r, clock: &RealClock };
    match uc.execute(&id.user, &todo).await {
        Ok(todo) => HttpResponse::Ok().json(TodoView::from(&todo)),
        Err(e) => err_response(e),
    }
}

#[utoipa::path(delete, path = "/api/todos/{id}", operation_id = "deleteTodo", security(("bearerAuth" = []), ("sessionCookie" = [], "csrfHeader" = [])), params(("id" = String, Path)),
    responses((status = 200, body = Deleted), (status = 401, body = ErrorBody), (status = 403, body = ErrorBody),
        (status = 404, body = ErrorBody)))]
async fn delete(state: web::Data<AppState>, id: Identity, todo: web::Path<String>) -> HttpResponse {
    let s = store(&state);
    let r = repo(&state, &s);
    match (DeleteTodo { repo: &r }).execute(&id.user, &todo).await {
        Ok(()) => HttpResponse::Ok().json(Deleted { deleted: true }),
        Err(e) => err_response(e),
    }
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
