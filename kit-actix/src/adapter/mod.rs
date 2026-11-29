//! Adaptateurs — implémentent les ports du domaine. sqlx (PostgreSQL) et chrono/uuid vivent ici,
//! jamais dans le domaine/application (gate H1). Persistance : **CQRS SQL pur** (sqlx runtime API).

use chrono::{DateTime, SecondsFormat, Utc};
use sqlx::postgres::PgPool;
use sqlx::FromRow;

use crate::domain::{Clock, IdGenerator, RepoError, TodoStocke, TodoStore};

/// Adaptateur de persistance alternatif : ORM sea-orm (même port `TodoRepository`).
pub mod orm;

/// Migrations embarquées et tracées (`migrate up|down|status`, ou au démarrage du serveur).
pub mod migrations;

/// Adaptateurs du port `Chiffreur` et compteurs de mesure (foyer#28).
pub mod chiffrement;
/// Persistance des fiches de personne chiffrées (foyer#28).
pub mod personne;
/// Coffre de clés des personnes, base séparée (protection par personne).
pub mod coffre;
/// Comptes, jetons opaques, hachage Argon2id, aléa (foyer#32).
pub mod identity;
/// Authentification déléguée à un fournisseur OpenID Connect (Keycloak…), `TODO_IDENTITE=oidc`.
pub mod oidc;

/// Horloge réelle — horodatage ISO-8601 (UTC).
pub struct RealClock;
impl Clock for RealClock {
    fn now(&self) -> String {
        Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
    }
    fn unix(&self) -> i64 {
        Utc::now().timestamp()
    }
    fn dans(&self, secondes: i64) -> String {
        (Utc::now() + chrono::Duration::seconds(secondes)).to_rfc3339_opts(SecondsFormat::Secs, true)
    }
}

/// Générateur d'UUID v4.
pub struct UuidGenerator;
impl IdGenerator for UuidGenerator {
    fn uuid(&self) -> String {
        uuid::Uuid::new_v4().to_string()
    }
}

/// Ligne SQL ↔ entité de domaine.
#[derive(FromRow)]
struct TodoRow {
    id: String,
    owner_id: String,
    title: String,
    done: bool,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
}

impl TodoRow {
    /// Forme stockée : le libellé reste tel qu'en base (clair ou chiffré), le domaine le dévoile.
    fn into_domain(self) -> TodoStocke {
        TodoStocke {
            id: self.id,
            owner_id: self.owner_id,
            title: self.title,
            done: self.done,
            created_at: self.created_at.to_rfc3339_opts(SecondsFormat::Secs, true),
            updated_at: self.updated_at.to_rfc3339_opts(SecondsFormat::Secs, true),
        }
    }
}

fn parse_ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).map(|d| d.with_timezone(&Utc)).unwrap_or_else(|_| Utc::now())
}

/// Adaptateur CQRS (SQL pur). Côté lecture et écriture séparés (méthodes `query_*` / `cmd_*`).
/// Chaque requête porte `owner_id = $1` : le cloisonnement est dans le SQL, pas après coup.
pub struct CqrsTodoRepository {
    pool: PgPool,
}

impl CqrsTodoRepository {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }

    // --- Côté LECTURE (queries) ---
    async fn query_find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        let row = sqlx::query_as::<_, TodoRow>(
            "SELECT id, owner_id, title, done, created_at, updated_at FROM todos WHERE owner_id = $1 AND id = $2",
        )
        .bind(owner_id)
        .bind(id)
        .fetch_optional(&self.pool)
        .await
        .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(row.map(TodoRow::into_domain))
    }

    async fn query_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        let rows = sqlx::query_as::<_, TodoRow>(
            "SELECT id, owner_id, title, done, created_at, updated_at FROM todos WHERE owner_id = $1 ORDER BY created_at, id",
        )
        .bind(owner_id)
        .fetch_all(&self.pool)
        .await
        .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(rows.into_iter().map(TodoRow::into_domain).collect())
    }

    // --- Côté ÉCRITURE (commands) ---
    // La mise à jour n'a lieu que si la ligne existante appartient au même propriétaire : un
    // identifiant déjà pris par un autre compte n'est jamais réattribué ni modifié.
    async fn cmd_save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        sqlx::query(
            "INSERT INTO todos (id, owner_id, title, done, created_at, updated_at) VALUES ($1, $2, $3, $4, $5, $6)
             ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, done = EXCLUDED.done, updated_at = EXCLUDED.updated_at
             WHERE todos.owner_id = EXCLUDED.owner_id",
        )
        .bind(&todo.id)
        .bind(&todo.owner_id)
        .bind(&todo.title)
        .bind(todo.done)
        .bind(parse_ts(&todo.created_at))
        .bind(parse_ts(&todo.updated_at))
        .execute(&self.pool)
        .await
        .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(())
    }

    async fn cmd_delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        sqlx::query("DELETE FROM todos WHERE owner_id = $1 AND id = $2")
            .bind(owner_id)
            .bind(id)
            .execute(&self.pool)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(())
    }
}

impl TodoStore for CqrsTodoRepository {
    async fn owners(&self) -> Result<Vec<String>, RepoError> {
        sqlx::query_scalar("SELECT DISTINCT owner_id FROM todos WHERE owner_id IS NOT NULL")
            .fetch_all(&self.pool)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))
    }
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        self.query_find(owner_id, id).await
    }
    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        self.query_all(owner_id).await
    }
    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        self.cmd_save(todo).await
    }
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        self.cmd_delete(owner_id, id).await
    }
}

/// Adresse de la base, lue dans l'environnement : `DATABASE_URL`, ou `DB_HOST` avec `DB_PORT`,
/// `DB_NAME`, `DB_USER`, `DB_PASSWORD`. Sans l'une ni l'autre, l'erreur **nomme la variable
/// manquante** : un programme lancé par un hébergeur doit dire pourquoi il ne démarre pas, et ne
/// jamais retomber en silence sur une base par défaut.
pub fn database_url() -> Result<String, String> {
    if let Ok(url) = std::env::var("DATABASE_URL") {
        if !url.trim().is_empty() {
            return Ok(url);
        }
    }
    let host = std::env::var("DB_HOST").map_err(|_| {
        "DATABASE_URL manquante (ou, à défaut, DB_HOST avec DB_PORT, DB_NAME, DB_USER, DB_PASSWORD)".to_string()
    })?;
    Ok(format!(
        "postgres://{u}:{pw}@{h}:{p}/{d}",
        u = std::env::var("DB_USER").unwrap_or_else(|_| "todo".into()),
        pw = std::env::var("DB_PASSWORD").unwrap_or_else(|_| "todo".into()),
        h = host,
        p = std::env::var("DB_PORT").unwrap_or_else(|_| "5432".into()),
        d = std::env::var("DB_NAME").unwrap_or_else(|_| "todo".into()),
    ))
}

/// Construit un pool PostgreSQL depuis l'environnement (voir [`database_url`]).
pub async fn connect_pool() -> Result<PgPool, sqlx::Error> {
    let url = database_url().map_err(|m| sqlx::Error::Configuration(m.into()))?;
    PgPool::connect(&url).await
}

/// Pool ouvert **à la demande** : le serveur démarre même si la base ne répond pas encore (elle
/// redémarre, l'hébergeur la remet en service), répond 503 à la sonde de santé et une erreur
/// générique aux requêtes, puis reprend seul. Une requête n'attend jamais plus de 5 s une connexion.
pub fn connect_pool_lazy() -> Result<PgPool, sqlx::Error> {
    let url = database_url().map_err(|m| sqlx::Error::Configuration(m.into()))?;
    sqlx::postgres::PgPoolOptions::new().acquire_timeout(std::time::Duration::from_secs(5)).connect_lazy(&url)
}

/// Choix de l'adaptateur de persistance du serveur, par `TODO_PERSISTENCE` (`cqrs` par défaut,
/// ou `orm`). Les deux partagent le même pool de connexions.
#[derive(Clone)]
pub enum Persistance {
    Cqrs,
    Orm(sea_orm::DatabaseConnection),
}

impl Persistance {
    pub fn depuis_env(pool: &PgPool) -> Result<Self, String> {
        match std::env::var("TODO_PERSISTENCE").unwrap_or_else(|_| "cqrs".into()).to_lowercase().as_str() {
            "cqrs" | "" => Ok(Self::Cqrs),
            "orm" => Ok(Self::Orm(sea_orm::SqlxPostgresConnector::from_sqlx_postgres_pool(pool.clone()))),
            autre => Err(format!("TODO_PERSISTENCE invalide : « {autre} » (attendu : cqrs ou orm)")),
        }
    }

    pub fn nom(&self) -> &'static str {
        match self {
            Self::Cqrs => "cqrs",
            Self::Orm(_) => "orm",
        }
    }

    pub fn repo(&self, pool: &PgPool) -> RepoChoisi {
        match self {
            Self::Cqrs => RepoChoisi::Cqrs(CqrsTodoRepository::new(pool.clone())),
            Self::Orm(db) => RepoChoisi::Orm(orm::OrmTodoRepository::new(db.clone())),
        }
    }
}

/// L'adaptateur retenu, derrière le même port. Un `match` et non un `dyn` : le dispatch reste
/// statique, le domaine n'a besoin ni d'`async-trait` ni d'objet-trait.
pub enum RepoChoisi {
    Cqrs(CqrsTodoRepository),
    Orm(orm::OrmTodoRepository),
}

impl TodoStore for RepoChoisi {
    async fn owners(&self) -> Result<Vec<String>, RepoError> {
        match self {
            Self::Cqrs(r) => r.owners().await,
            Self::Orm(r) => r.owners().await,
        }
    }
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        match self {
            Self::Cqrs(r) => r.find(owner_id, id).await,
            Self::Orm(r) => r.find(owner_id, id).await,
        }
    }
    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        match self {
            Self::Cqrs(r) => r.find_all(owner_id).await,
            Self::Orm(r) => r.find_all(owner_id).await,
        }
    }
    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        match self {
            Self::Cqrs(r) => r.save(todo).await,
            Self::Orm(r) => r.save(todo).await,
        }
    }
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        match self {
            Self::Cqrs(r) => r.delete(owner_id, id).await,
            Self::Orm(r) => r.delete(owner_id, id).await,
        }
    }
}
