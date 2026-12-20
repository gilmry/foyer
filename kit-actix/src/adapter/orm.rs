//! Adaptateur de persistance ALTERNATIF : ORM **sea-orm**. Même port `TodoStore` que
//! l'adaptateur CQRS (sqlx). sea-orm ne fuit jamais hors de cet adaptateur : on mappe l'entité
//! de persistance `todo_entity::Model` ↔ la forme stockée du domaine `TodoStocke`.

use chrono::{DateTime, SecondsFormat, Utc};
use sea_orm::sea_query::{Expr, OnConflict};
use sea_orm::{
    ActiveValue::Set, ColumnTrait, ConnectionTrait, Database, DatabaseConnection, DatabaseTransaction, DbBackend, EntityTrait,
    QueryFilter, QueryOrder, Statement, TransactionTrait,
};

use crate::domain::{RepoError, TodoStocke, TodoStore};

/// Entité de persistance sea-orm (table `todos`). Vit dans l'adaptateur, pas dans le domaine.
mod todo_entity {
    use sea_orm::entity::prelude::*;

    #[derive(Clone, Debug, PartialEq, DeriveEntityModel)]
    #[sea_orm(table_name = "todos")]
    pub struct Model {
        #[sea_orm(primary_key, auto_increment = false)]
        pub id: String,
        /// Nullable en base (todos antérieurs à la migration 0002) ; jamais vide à l'écriture.
        pub owner_id: Option<String>,
        pub title: String,
        pub done: bool,
        pub created_at: DateTimeUtc,
        pub updated_at: DateTimeUtc,
    }

    #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
    pub enum Relation {}

    impl ActiveModelBehavior for ActiveModel {}
}

use todo_entity::{ActiveModel, Column, Entity, Model};

fn parse_ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).map(|d| d.with_timezone(&Utc)).unwrap_or_else(|_| Utc::now())
}

fn to_domain(m: Model) -> TodoStocke {
    TodoStocke {
        id: m.id,
        owner_id: m.owner_id.unwrap_or_default(),
        title: m.title,
        done: m.done,
        created_at: m.created_at.to_rfc3339_opts(SecondsFormat::Secs, true),
        updated_at: m.updated_at.to_rfc3339_opts(SecondsFormat::Secs, true),
    }
}

/// Connexion sea-orm depuis l'environnement (mêmes variables que l'adaptateur CQRS).
pub async fn connect() -> Result<DatabaseConnection, sea_orm::DbErr> {
    let url = super::database_url().map_err(sea_orm::DbErr::Custom)?;
    Database::connect(url).await
}

pub struct OrmTodoRepository {
    db: DatabaseConnection,
}

fn panne(e: sea_orm::DbErr) -> RepoError {
    RepoError::Panne(e.to_string())
}

impl OrmTodoRepository {
    pub fn new(db: DatabaseConnection) -> Self {
        Self { db }
    }

    /// Unité de travail (ADR-008, seconde barrière) : une transaction qui déclare d'abord son
    /// propriétaire, lu par la politique de ligne ; bornée à la transaction (`true`), la variable
    /// disparaît au COMMIT et ne suit pas la connexion rendue au pool.
    async fn unite_de_travail(&self, owner_id: &str) -> Result<DatabaseTransaction, RepoError> {
        let txn = self.db.begin().await.map_err(panne)?;
        txn.execute(Statement::from_sql_and_values(
            DbBackend::Postgres,
            "SELECT set_config('todo.owner_id', $1, true)",
            [owner_id.into()],
        ))
        .await
        .map_err(panne)?;
        Ok(txn)
    }
}

// Première barrière : chaque requête filtre le propriétaire (`Column::OwnerId.eq(…)`), comme
// l'adaptateur CQRS. Seconde barrière : chacune passe par l'unité de travail de ce propriétaire.
impl TodoStore for OrmTodoRepository {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        let txn = self.unite_de_travail(owner_id).await?;
        let m = Entity::find_by_id(id.to_string()).filter(Column::OwnerId.eq(owner_id)).one(&txn).await.map_err(panne)?;
        txn.commit().await.map_err(panne)?;
        Ok(m.map(to_domain))
    }

    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        let txn = self.unite_de_travail(owner_id).await?;
        let ms = Entity::find()
            .filter(Column::OwnerId.eq(owner_id))
            .order_by_asc(Column::CreatedAt)
            .order_by_asc(Column::Id)
            .all(&txn)
            .await
            .map_err(panne)?;
        txn.commit().await.map_err(panne)?;
        Ok(ms.into_iter().map(to_domain).collect())
    }

    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        let txn = self.unite_de_travail(&todo.owner_id).await?;
        // La mise à jour ne vise que la ligne de ce propriétaire ; à défaut, l'insertion ne fait
        // rien si l'identifiant existe déjà chez un autre compte (invisible sous la politique) :
        // ni modifié, ni réattribué. Pas de `ON CONFLICT DO UPDATE`, qui lèverait une erreur sur la
        // ligne d'autrui sous la politique de ligne.
        let maj = Entity::update_many()
            .col_expr(Column::Title, Expr::value(todo.title.clone()))
            .col_expr(Column::Done, Expr::value(todo.done))
            .col_expr(Column::UpdatedAt, Expr::value(parse_ts(&todo.updated_at)))
            .filter(Column::OwnerId.eq(todo.owner_id.as_str()))
            .filter(Column::Id.eq(todo.id.as_str()))
            .exec(&txn)
            .await
            .map_err(panne)?;
        if maj.rows_affected == 0 {
            let am = ActiveModel {
                id: Set(todo.id.clone()),
                owner_id: Set(Some(todo.owner_id.clone())),
                title: Set(todo.title.clone()),
                done: Set(todo.done),
                created_at: Set(parse_ts(&todo.created_at)),
                updated_at: Set(parse_ts(&todo.updated_at)),
            };
            match Entity::insert(am)
                .on_conflict(OnConflict::column(Column::Id).do_nothing().to_owned())
                .exec_without_returning(&txn)
                .await
            {
                Ok(_) | Err(sea_orm::DbErr::RecordNotInserted) => {}
                Err(e) => return Err(panne(e)),
            }
        }
        txn.commit().await.map_err(panne)
    }

    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        let txn = self.unite_de_travail(owner_id).await?;
        Entity::delete_by_id(id.to_string()).filter(Column::OwnerId.eq(owner_id)).exec(&txn).await.map_err(panne)?;
        txn.commit().await.map_err(panne)
    }

    async fn owners(&self) -> Result<Vec<String>, RepoError> {
        // Même lecture que l'adaptateur CQRS, sur le pool de sea-orm (ADR-008 : sans propriétaire
        // déclaré, la table des todos ne rend rien ; on part des comptes).
        super::proprietaires_des_todos(self.db.get_postgres_connection_pool()).await
    }
}
