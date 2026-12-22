//! Tests de la couche Application avec un fake in-memory (aucune DB). Le fake est un adaptateur
//! de test, donc hors du domaine/application purs. Le fake cloisonne comme les vrais adaptateurs.
use std::collections::HashMap;
use std::sync::Mutex;

use todo::application::{CreateTodo, DeleteTodo, Error, GetTodo, ListTodos, ToggleTodo};
use todo::domain::identity::CurrentUser;
use todo::domain::{Clock, IdGenerator, RepoError, Todo, TodoRepository};

struct FakeRepo {
    store: Mutex<HashMap<String, Todo>>,
}
impl FakeRepo {
    fn new() -> Self {
        Self { store: Mutex::new(HashMap::new()) }
    }
}
impl TodoRepository for FakeRepo {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<Todo>, RepoError> {
        // Comme PostgreSQL (erreur 22021 sur un octet NUL, colonne de 64) : un identifiant impossible
        // qui atteindrait le port serait une panne, jamais un « introuvable » (SEC-K11).
        if id.is_empty() || id.len() > 64 || id.chars().any(char::is_control) {
            return Err(RepoError::Panne("identifiant impossible reçu par le port".into()));
        }
        Ok(self.store.lock().unwrap().get(id).filter(|t| t.owner_id() == owner_id).cloned())
    }
    async fn find_all(&self, owner_id: &str) -> Result<Vec<Todo>, RepoError> {
        let mut v: Vec<Todo> = self.store.lock().unwrap().values().filter(|t| t.owner_id() == owner_id).cloned().collect();
        v.sort_by(|a, b| a.created_at().cmp(b.created_at()));
        Ok(v)
    }
    async fn save(&self, todo: &Todo) -> Result<(), RepoError> {
        let mut store = self.store.lock().unwrap();
        if store.get(todo.id()).is_some_and(|t| t.owner_id() != todo.owner_id()) {
            return Ok(()); // jamais de réattribution
        }
        store.insert(todo.id().to_string(), todo.clone());
        Ok(())
    }
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        let mut store = self.store.lock().unwrap();
        if store.get(id).is_some_and(|t| t.owner_id() == owner_id) {
            store.remove(id);
        }
        Ok(())
    }
}

struct FakeClock;
impl Clock for FakeClock {
    fn now(&self) -> String {
        "2026-01-01T00:00:00+00:00".to_string()
    }
    fn unix(&self) -> i64 {
        1_767_225_600
    }
    fn dans(&self, _: i64) -> String {
        self.now()
    }
}
struct SeqIds {
    n: Mutex<u32>,
}
impl IdGenerator for SeqIds {
    fn uuid(&self) -> String {
        let mut n = self.n.lock().unwrap();
        *n += 1;
        format!("gen-{n}")
    }
}
fn ids() -> SeqIds {
    SeqIds { n: Mutex::new(0) }
}
fn alice() -> CurrentUser {
    CurrentUser::new("compte-a".into()).unwrap()
}
fn bob() -> CurrentUser {
    CurrentUser::new("compte-b".into()).unwrap()
}

#[tokio::test] // @happy
async fn create_persists_open_todo_for_its_owner() {
    let repo = FakeRepo::new();
    let ids = ids();
    let todo = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids }
        .execute(&alice(), "  acheter du pain  ")
        .await
        .unwrap();
    assert_eq!(todo.id(), "gen-1");
    assert_eq!(todo.owner_id(), "compte-a");
    assert_eq!(todo.title(), "acheter du pain");
    assert!(!todo.done());
    assert!(repo.find("compte-a", "gen-1").await.unwrap().is_some());
}

#[tokio::test] // @negative
async fn create_empty_title_errors_and_persists_nothing() {
    let repo = FakeRepo::new();
    let ids = ids();
    let res = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids }.execute(&alice(), "").await;
    assert!(matches!(res, Err(Error::Validation(_))));
    assert!(repo.find_all("compte-a").await.unwrap().is_empty());
}

#[tokio::test] // @happy — toggle + persistance
async fn toggle_flips_and_persists() {
    let repo = FakeRepo::new();
    let ids = ids();
    let id = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids }.execute(&alice(), "tâche").await.unwrap().id().to_string();
    assert!(ToggleTodo { repo: &repo, clock: &FakeClock }.execute(&alice(), &id).await.unwrap().done());
    assert!(!ToggleTodo { repo: &repo, clock: &FakeClock }.execute(&alice(), &id).await.unwrap().done());
}

#[tokio::test] // @negative — id inconnu
async fn toggle_unknown_errors() {
    let repo = FakeRepo::new();
    assert!(matches!(
        ToggleTodo { repo: &repo, clock: &FakeClock }.execute(&alice(), "inconnu").await,
        Err(Error::NotFound(_))
    ));
}

#[tokio::test] // @happy — delete
async fn delete_removes_todo() {
    let repo = FakeRepo::new();
    let ids = ids();
    let id = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids }.execute(&alice(), "tâche").await.unwrap().id().to_string();
    DeleteTodo { repo: &repo }.execute(&alice(), &id).await.unwrap();
    assert!(repo.find("compte-a", &id).await.unwrap().is_none());
}

#[tokio::test] // @negative
async fn delete_unknown_errors() {
    let repo = FakeRepo::new();
    assert!(matches!(DeleteTodo { repo: &repo }.execute(&alice(), "inconnu").await, Err(Error::NotFound(_))));
}

#[tokio::test] // SEC-K10 @happy (foyer#32) — chacun ne voit que ses todos
async fn each_user_lists_only_own_todos() {
    let repo = FakeRepo::new();
    let ids = ids();
    let uc = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids };
    uc.execute(&alice(), "de A").await.unwrap();
    uc.execute(&bob(), "de B").await.unwrap();
    let de_a = ListTodos { repo: &repo }.execute(&alice()).await.unwrap();
    assert_eq!(de_a.len(), 1);
    assert_eq!(de_a[0].title(), "de A");
}

#[tokio::test] // SEC-K10 @edge (foyer#32) — le todo d'autrui est introuvable, comme un identifiant inexistant
async fn someone_elses_todo_is_not_found() {
    let repo = FakeRepo::new();
    let ids = ids();
    let de_b = CreateTodo { repo: &repo, clock: &FakeClock, ids: &ids }.execute(&bob(), "de B").await.unwrap();
    assert!(matches!(GetTodo { repo: &repo }.execute(&alice(), de_b.id()).await, Err(Error::NotFound(_))));
    assert!(matches!(ToggleTodo { repo: &repo, clock: &FakeClock }.execute(&alice(), de_b.id()).await, Err(Error::NotFound(_))));
    assert!(matches!(DeleteTodo { repo: &repo }.execute(&alice(), de_b.id()).await, Err(Error::NotFound(_))));
    let intact = repo.find("compte-b", de_b.id()).await.unwrap().unwrap();
    assert!(!intact.done());
}

#[tokio::test] // @security SEC-K11 — un identifiant impossible (octet NUL, démesuré) est introuvable, sans atteindre le port
async fn impossible_ids_are_not_found() {
    let repo = FakeRepo::new();
    for id in ["a\u{0}b", "", &"x".repeat(65)] {
        assert!(matches!(GetTodo { repo: &repo }.execute(&alice(), id).await, Err(Error::NotFound(_))));
        assert!(matches!(ToggleTodo { repo: &repo, clock: &FakeClock }.execute(&alice(), id).await, Err(Error::NotFound(_))));
        assert!(matches!(DeleteTodo { repo: &repo }.execute(&alice(), id).await, Err(Error::NotFound(_))));
    }
    // L'identifiant renvoyé dans l'erreur est nettoyé : aucun caractère de contrôle ne revient au client.
    match (GetTodo { repo: &repo }).execute(&alice(), "a\u{0}b").await {
        Err(Error::NotFound(cite)) => assert_eq!(cite, "ab"),
        autre => panic!("introuvable attendu, reçu {:?}", autre.map(|t| t.id().to_string())),
    }
}
