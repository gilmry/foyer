//! Domaine Todo — **Rust pur** (std uniquement). Aucune dépendance à actix, sqlx, serde…
//! (gate H1). Les invariants sont garantis par le constructeur `Todo::new`.

/// Port de chiffrement par enveloppe (foyer#28) — reste dans le kit.
pub mod chiffrement;
/// Fiche de personne de mesure (foyer#28) — module désactivé par défaut.
pub mod personne;
/// Identité et accès : comptes, verrouillage, jetons opaques, port `CurrentUser` (foyer#32).
pub mod identity;
/// Second facteur TOTP : règles pures et ports (ADR-009, foyer#47).
pub mod second_facteur;
/// Protection par personne, effacement cryptographique, révocation (anciens et nouveaux standards).
pub mod protection;
/// Comptes protégés : courriel chiffré par personne, retrouvé par son index aveugle.
pub mod comptes;

use protection::{ClesOuvertes, CoffreDeCles, Protecteur};
use chiffrement::Chiffreur;

pub const TITLE_MAX: usize = 255;

/// Erreurs métier — traduites en codes HTTP par l'adaptateur.
#[derive(Debug, Clone, PartialEq)]
pub enum TodoError {
    Validation(Vec<String>),
    NotFound(String),
}

/// Erreur de persistance (remontée par les adaptateurs, opaque au domaine).
#[derive(Debug)]
pub enum RepoError {
    /// Panne : requête refusée, ligne invalide (500).
    Panne(String),
    /// Service dont dépendent les données injoignable ou révoqué (coffre, service de clés) : on
    /// refuse et on le dit (503), on ne sert jamais une donnée qu'on n'a pas pu déchiffrer.
    Indisponible(String),
}

impl RepoError {
    pub fn message(&self) -> &str {
        match self {
            Self::Panne(m) | Self::Indisponible(m) => m,
        }
    }
}

/// Entité agrégat Todo — immuable, invariants dans le constructeur.
/// Les horodatages sont des chaînes ISO-8601 (le domaine ignore toute lib de temps).
/// Chaque todo a un **propriétaire** (l'identifiant d'un compte), jamais vide, jamais modifié.
#[derive(Clone, Debug, PartialEq)]
pub struct Todo {
    id: String,
    owner_id: String,
    title: String,
    done: bool,
    created_at: String,
    updated_at: String,
}

impl Todo {
    pub fn new(
        id: String,
        owner_id: String,
        title: String,
        done: bool,
        created_at: String,
        updated_at: String,
    ) -> Result<Self, TodoError> {
        let mut errors = validate_title(&title);
        if owner_id.trim().is_empty() {
            errors.push("Une tâche a toujours un propriétaire.".to_string());
        }
        if !errors.is_empty() {
            return Err(TodoError::Validation(errors));
        }
        Ok(Self { id, owner_id, title, done, created_at, updated_at })
    }

    pub fn id(&self) -> &str { &self.id }
    pub fn owner_id(&self) -> &str { &self.owner_id }
    pub fn title(&self) -> &str { &self.title }
    pub fn done(&self) -> bool { self.done }
    pub fn created_at(&self) -> &str { &self.created_at }
    pub fn updated_at(&self) -> &str { &self.updated_at }

    /// Copie avec le statut inversé (immuabilité).
    pub fn toggled(&self, now: String) -> Self {
        Self { done: !self.done, updated_at: now, ..self.clone() }
    }

    /// Copie avec un nouveau libellé (post-MVP).
    pub fn renamed(&self, title: String, now: String) -> Result<Self, TodoError> {
        Self::new(self.id.clone(), self.owner_id.clone(), title, self.done, self.created_at.clone(), now)
    }
}

/// Validation du libellé — messages en français. Un caractère de contrôle (octet NUL compris)
/// est refusé : PostgreSQL ne stocke pas l'octet NUL, et le refuser ici évite une erreur 500.
pub fn validate_title(title: &str) -> Vec<String> {
    let mut errors = Vec::new();
    let trimmed = title.trim();
    if trimmed.chars().any(|c| c.is_control()) {
        errors.push("Le libellé contient un caractère de contrôle.".to_string());
    }
    if trimmed.is_empty() {
        errors.push("Le libellé est obligatoire.".to_string());
    } else if trimmed.chars().count() > TITLE_MAX {
        errors.push(format!("Le libellé ne peut dépasser {TITLE_MAX} caractères."));
    }
    errors
}

pub fn normalize_title(title: &str) -> String {
    title.trim().to_string()
}

// --- Ports (interfaces) — implémentés par les adaptateurs ---

/// Port de persistance. Dispatch statique (générique) → pas besoin d'`async-trait`, domaine pur.
///
/// **Le cloisonnement est dans le port** : chaque opération reçoit le propriétaire, et un
/// adaptateur ne sait ni lire, ni modifier, ni supprimer le todo d'un autre compte. `save`
/// n'attribue jamais à un autre propriétaire un identifiant qui existe déjà.
pub trait TodoRepository {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<Todo>, RepoError>;
    async fn find_all(&self, owner_id: &str) -> Result<Vec<Todo>, RepoError>;
    async fn save(&self, todo: &Todo) -> Result<(), RepoError>;
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError>;
}

/// Forme **stockée** d'un todo : le libellé tel qu'il est en base (clair hérité ou chiffré, voir
/// `protection`). Les adaptateurs de persistance ne voient que cette forme, jamais la clé.
#[derive(Clone, Debug, PartialEq)]
pub struct TodoStocke {
    pub id: String,
    pub owner_id: String,
    pub title: String,
    pub done: bool,
    pub created_at: String,
    pub updated_at: String,
}

/// Port de **stockage** des todos (implémenté par les adaptateurs SQL et ORM). Même
/// cloisonnement que `TodoRepository` : chaque opération reçoit le propriétaire.
pub trait TodoStore {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError>;
    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError>;
    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError>;
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError>;
    /// Les propriétaires qui ont au moins un todo (protection en masse de l'existant). Sous la
    /// politique de ligne (ADR-008), l'adaptateur les cherche compte par compte.
    async fn owners(&self) -> Result<Vec<String>, RepoError>;
}

/// Contexte du libellé : un chiffré copié d'un todo vers un autre ne se déchiffre plus.
pub fn contexte_titre(id: &str) -> String {
    format!("todo:{id}:title")
}

/// Le `TodoRepository` du kit : un stockage, protégé selon le niveau retenu. Un todo dont la clé
/// a été détruite **n'existe plus** (introuvable, absent des listes).
pub struct TodoProtege<'a, S: TodoStore, C: Chiffreur, K: CoffreDeCles> {
    pub store: &'a S,
    pub protecteur: Protecteur<'a, C, K>,
}

impl<'a, S: TodoStore, C: Chiffreur, K: CoffreDeCles> TodoProtege<'a, S, C, K> {
    async fn ouvrir(&self, s: TodoStocke, ouvertes: &mut ClesOuvertes) -> Result<Option<Todo>, RepoError> {
        let Some(title) = self.protecteur.devoiler(&s.owner_id, &contexte_titre(&s.id), &s.title, ouvertes).await? else {
            return Ok(None);
        };
        Todo::new(s.id, s.owner_id, title, s.done, s.created_at, s.updated_at)
            .map(Some)
            .map_err(|e| RepoError::Panne(format!("todo invalide en base : {e:?}")))
    }

    async fn sceller(&self, t: &Todo, ouvertes: &mut ClesOuvertes) -> Result<TodoStocke, RepoError> {
        let title = self.protecteur.proteger(t.owner_id(), &contexte_titre(t.id()), t.title(), ouvertes).await?;
        Ok(TodoStocke {
            id: t.id().to_string(),
            owner_id: t.owner_id().to_string(),
            title,
            done: t.done(),
            created_at: t.created_at().to_string(),
            updated_at: t.updated_at().to_string(),
        })
    }

    /// Réécrit sous la clé active les todos de `owner_id` qui ne le sont pas (valeurs claires
    /// héritées, ou chiffrées sous une clé en cours de remplacement). Rend le nombre réécrit.
    pub async fn reecrire(&self, owner_id: &str, active: Option<&protection::CleId>, ouvertes: &mut ClesOuvertes) -> Result<usize, RepoError> {
        let mut n = 0;
        for s in self.store.find_all(owner_id).await? {
            if !self.protecteur.a_reecrire(&s.title, active) {
                continue;
            }
            if let Some(todo) = self.ouvrir(s, ouvertes).await? {
                let scelle = self.sceller(&todo, ouvertes).await?;
                self.store.save(&scelle).await?;
                n += 1;
            }
        }
        Ok(n)
    }
}

impl<'a, S: TodoStore, C: Chiffreur, K: CoffreDeCles> TodoRepository for TodoProtege<'a, S, C, K> {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<Todo>, RepoError> {
        match self.store.find(owner_id, id).await? {
            Some(s) => self.ouvrir(s, &mut ClesOuvertes::default()).await,
            None => Ok(None),
        }
    }
    async fn find_all(&self, owner_id: &str) -> Result<Vec<Todo>, RepoError> {
        let mut ouvertes = ClesOuvertes::default();
        let mut todos = Vec::new();
        for s in self.store.find_all(owner_id).await? {
            if let Some(t) = self.ouvrir(s, &mut ouvertes).await? {
                todos.push(t);
            }
        }
        Ok(todos)
    }
    async fn save(&self, todo: &Todo) -> Result<(), RepoError> {
        let s = self.sceller(todo, &mut ClesOuvertes::default()).await?;
        self.store.save(&s).await
    }
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        self.store.delete(owner_id, id).await
    }
}

/// Port d'horloge — horodatage ISO-8601 et secondes Unix (testable).
pub trait Clock {
    fn now(&self) -> String;
    fn unix(&self) -> i64;
    /// Horodatage ISO-8601 de l'instant `secondes` après maintenant (fin de rétention).
    fn dans(&self, secondes: i64) -> String;
}

/// Port de génération d'identifiant (testable).
pub trait IdGenerator {
    fn uuid(&self) -> String;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ts() -> String { "2026-01-01T00:00:00+00:00".to_string() }

    #[test] // @happy
    fn construct_valid_is_open() {
        let t = Todo::new("id-1".into(), "a".into(), "acheter du pain".into(), false, ts(), ts()).unwrap();
        assert_eq!(t.id(), "id-1");
        assert!(!t.done());
    }

    #[test] // @negative
    fn construct_empty_title_errors() {
        assert!(matches!(
            Todo::new("id-1".into(), "a".into(), "   ".into(), false, ts(), ts()),
            Err(TodoError::Validation(_))
        ));
    }

    #[test] // @edge
    fn toggle_inverts_and_is_immutable() {
        let t = Todo::new("id-1".into(), "a".into(), "tâche".into(), false, ts(), ts()).unwrap();
        let d = t.toggled(ts());
        assert!(d.done());
        assert!(!d.toggled(ts()).done());
        assert!(!t.done()); // original inchangé
    }

    #[test] // @security
    fn title_stored_verbatim() {
        let payload = "<script>alert(1)</script>";
        let t = Todo::new("id-1".into(), "a".into(), payload.into(), false, ts(), ts()).unwrap();
        assert_eq!(t.title(), payload);
    }

    #[test] // @edge — bornes de longueur
    fn title_boundaries() {
        assert!(validate_title(&"a".repeat(TITLE_MAX)).is_empty());
        assert!(!validate_title(&"a".repeat(TITLE_MAX + 1)).is_empty());
        assert!(!validate_title("a\0b").is_empty());
    }

    #[test] // @security SEC-K10 — pas de todo sans propriétaire
    fn owner_is_mandatory() {
        assert!(Todo::new("id-1".into(), " ".into(), "tâche".into(), false, ts(), ts()).is_err());
    }
}
