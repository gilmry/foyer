//! Use-cases — orchestration, **Rust pur** (dépend uniquement du domaine). Génériques sur le port
//! `TodoRepository` (dispatch statique) → aucune fuite d'infra. Tests dans `tests/application.rs`.

/// Écriture et relecture des fiches de personne chiffrées (mesure foyer#28).
pub mod personne;
/// Effacement cryptographique, renouvellement des clés, protection de l'existant.
pub mod protection;
/// Inscription, connexion, résolution de l'identité, jetons, déconnexion (foyer#32).
pub mod identity;
/// Second facteur : enrôlement, confirmation, second temps de la connexion (ADR-009).
pub mod second_facteur;

use crate::domain::identity::{CurrentUser, IdentityError};
use crate::domain::{normalize_title, Clock, IdGenerator, Todo, TodoError, TodoRepository};

/// Erreur de use-case — sépare validation (400), non authentifié (401), introuvable (404),
/// conflit (409), trop d'essais (429), service de clés indisponible (503) et infra (500).
#[derive(Debug)]
pub enum Error {
    Validation(Vec<String>),
    Unauthenticated,
    /// Refus d'authentification au message propre (401) : code du second facteur faux, session
    /// trop ancienne pour délivrer un jeton porteur.
    Refuse(&'static str),
    NotFound(String),
    Conflict(String),
    /// Compte verrouillé : secondes à attendre avant le prochain essai.
    Locked(i64),
    Indisponible(String),
    Repo(String),
}

impl From<TodoError> for Error {
    fn from(e: TodoError) -> Self {
        match e {
            TodoError::Validation(v) => Error::Validation(v),
            TodoError::NotFound(id) => Error::NotFound(id),
        }
    }
}

impl From<crate::domain::RepoError> for Error {
    fn from(e: crate::domain::RepoError) -> Self {
        match e {
            crate::domain::RepoError::Panne(m) => Error::Repo(m),
            crate::domain::RepoError::Indisponible(m) => Error::Indisponible(m),
        }
    }
}

impl From<IdentityError> for Error {
    fn from(e: IdentityError) -> Self {
        match e {
            IdentityError::Validation(v) => Error::Validation(v),
        }
    }
}

// Chaque cas d'usage des todos reçoit l'identité (`CurrentUser`) en premier argument et la
// transmet au port : le propriétaire ne vient jamais de la requête. Un todo d'autrui est
// introuvable, exactement comme un identifiant qui n'existe pas.

pub struct CreateTodo<'a, R: TodoRepository> {
    pub repo: &'a R,
    pub clock: &'a (dyn Clock + Sync),
    pub ids: &'a (dyn IdGenerator + Sync),
}

impl<'a, R: TodoRepository> CreateTodo<'a, R> {
    pub async fn execute(&self, user: &CurrentUser, title: &str) -> Result<Todo, Error> {
        let now = self.clock.now();
        let todo = Todo::new(self.ids.uuid(), user.id().to_string(), normalize_title(title), false, now.clone(), now)?;
        self.repo.save(&todo).await?;
        Ok(todo)
    }
}

pub struct ListTodos<'a, R: TodoRepository> {
    pub repo: &'a R,
}

impl<'a, R: TodoRepository> ListTodos<'a, R> {
    pub async fn execute(&self, user: &CurrentUser) -> Result<Vec<Todo>, Error> {
        Ok(self.repo.find_all(user.id()).await?)
    }
}

pub struct GetTodo<'a, R: TodoRepository> {
    pub repo: &'a R,
}

/// Le todo `id` de l'appelant. Un identifiant qui ne peut désigner aucun todo (vide, démesuré,
/// caractère de contrôle comme l'octet NUL, que la base refuserait) est introuvable comme un
/// autre : il n'atteint pas le port.
async fn owned<R: TodoRepository>(repo: &R, user: &CurrentUser, id: &str) -> Result<Todo, Error> {
    let plausible = !id.is_empty() && id.len() <= 64 && !id.chars().any(char::is_control);
    let found = if plausible { repo.find(user.id(), id).await? } else { None };
    found.ok_or_else(|| Error::NotFound(id.chars().filter(|c| !c.is_control()).take(64).collect()))
}

impl<'a, R: TodoRepository> GetTodo<'a, R> {
    pub async fn execute(&self, user: &CurrentUser, id: &str) -> Result<Todo, Error> {
        owned(self.repo, user, id).await
    }
}

pub struct ToggleTodo<'a, R: TodoRepository> {
    pub repo: &'a R,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, R: TodoRepository> ToggleTodo<'a, R> {
    pub async fn execute(&self, user: &CurrentUser, id: &str) -> Result<Todo, Error> {
        let todo = owned(self.repo, user, id).await?;
        let toggled = todo.toggled(self.clock.now());
        self.repo.save(&toggled).await?;
        Ok(toggled)
    }
}

pub struct DeleteTodo<'a, R: TodoRepository> {
    pub repo: &'a R,
}

impl<'a, R: TodoRepository> DeleteTodo<'a, R> {
    pub async fn execute(&self, user: &CurrentUser, id: &str) -> Result<(), Error> {
        owned(self.repo, user, id).await?;
        self.repo.delete(user.id(), id).await?;
        Ok(())
    }
}
