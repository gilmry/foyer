//! Adaptateur de persistance ALTERNATIF : ORM **sea-orm**. Même port `TodoStore` que
//! l'adaptateur CQRS (sqlx). sea-orm ne fuit jamais hors de cet adaptateur : on mappe l'entité
//! de persistance `todo_entity::Model` ↔ la forme stockée du domaine `TodoStocke`.

use chrono::{DateTime, SecondsFormat, Utc};
use sea_orm::sea_query::{Alias, Expr, OnConflict};
use sea_orm::{ActiveValue::Set, ColumnTrait, Database, DatabaseConnection, EntityTrait, QueryFilter, QueryOrder};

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

impl OrmTodoRepository {
    pub fn new(db: DatabaseConnection) -> Self {
        Self { db }
    }
}

// Chaque requête filtre le propriétaire (`Column::OwnerId.eq(…)`), comme l'adaptateur CQRS.
impl TodoStore for OrmTodoRepository {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        let m = Entity::find_by_id(id.to_string())
            .filter(Column::OwnerId.eq(owner_id))
            .one(&self.db)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(m.map(to_domain))
    }

    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        let ms = Entity::find()
            .filter(Column::OwnerId.eq(owner_id))
            .order_by_asc(Column::CreatedAt)
            .order_by_asc(Column::Id)
            .all(&self.db)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(ms.into_iter().map(to_domain).collect())
    }

    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        let am = ActiveModel {
            id: Set(todo.id.clone()),
            owner_id: Set(Some(todo.owner_id.clone())),
            title: Set(todo.title.clone()),
            done: Set(todo.done),
            created_at: Set(parse_ts(&todo.created_at)),
            updated_at: Set(parse_ts(&todo.updated_at)),
        };
        // Mise à jour seulement si la ligne existante a le même propriétaire (jamais de
        // réattribution) ; sinon rien n'est écrit, ce que sea-orm signale par `RecordNotInserted`.
        let res = Entity::insert(am)
            .on_conflict(
                OnConflict::column(Column::Id)
                    .update_columns([Column::Title, Column::Done, Column::UpdatedAt])
                    .action_and_where(Expr::col((Entity, Column::OwnerId)).eq(Expr::col((Alias::new("excluded"), Column::OwnerId))))
                    .to_owned(),
            )
            .exec_without_returning(&self.db)
            .await;
        match res {
            Ok(_) | Err(sea_orm::DbErr::RecordNotInserted) => Ok(()),
            Err(e) => Err(RepoError::Panne(e.to_string())),
        }
    }

    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        Entity::delete_by_id(id.to_string())
            .filter(Column::OwnerId.eq(owner_id))
            .exec(&self.db)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(())
    }

    async fn owners(&self) -> Result<Vec<String>, RepoError> {
        use sea_orm::{QuerySelect, SelectColumns};
        let ids: Vec<Option<String>> = Entity::find()
            .select_only()
            .select_column(Column::OwnerId)
            .filter(Column::OwnerId.is_not_null())
            .distinct()
            .into_tuple()
            .all(&self.db)
            .await
            .map_err(|e| RepoError::Panne(e.to_string()))?;
        Ok(ids.into_iter().flatten().collect())
    }
}
