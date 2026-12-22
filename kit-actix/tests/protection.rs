//! Protection par personne (effacement cryptographique, compromission, rétrofit), avec des fakes
//! en mémoire et le chiffreur `Local` (AES-256-GCM réel). Aucune base, aucun OpenBao.
//!
//! Le « vol » d'une base est simulé par une **copie** des lignes stockées, prise avant l'événement
//! et relue après : c'est ce que contiendrait une sauvegarde, ou un dump emporté.
use std::collections::HashSet;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Mutex;

use todo::adapter::chiffrement::Local;
use todo::application::protection::{EffacerPersonne, ProtegerExistant, ReenvelopperCles, Reenveloppe, RenouvelerCles};
use todo::application::{CreateTodo, Error, ListTodos, ToggleTodo};
use todo::domain::chiffrement::{Chiffreur, CleEnveloppee};
use todo::domain::identity::{Account, AccountRecord, AccountRepository, CurrentUser, Email, ExternalIdentity, Lock, Locked};
use todo::domain::protection::{CleId, ClePersonne, CoffreDeCles, Destruction, Motif, Protecteur, Protection, ENTETE};
use todo::application::protection::ProtegerComptes;
use todo::domain::comptes::{AccountProtege, AccountStore, CompteStocke};
use todo::domain::{Clock, IdGenerator, RepoError, TodoProtege, TodoStocke, TodoStore};

// --- Fakes ----------------------------------------------------------------------------------

#[derive(Default)]
struct Stockage {
    lignes: Mutex<Vec<TodoStocke>>,
}
impl Stockage {
    fn copie(&self) -> Stockage {
        Stockage { lignes: Mutex::new(self.lignes.lock().unwrap().clone()) }
    }
    fn titres(&self, owner: &str) -> Vec<String> {
        self.lignes.lock().unwrap().iter().filter(|t| t.owner_id == owner).map(|t| t.title.clone()).collect()
    }
    fn poser_clair(&self, id: &str, owner: &str, title: &str) {
        self.lignes.lock().unwrap().push(TodoStocke {
            id: id.into(),
            owner_id: owner.into(),
            title: title.into(),
            done: false,
            created_at: "2026-01-01T00:00:00Z".into(),
            updated_at: "2026-01-01T00:00:00Z".into(),
        });
    }
}
impl TodoStore for Stockage {
    async fn find(&self, owner_id: &str, id: &str) -> Result<Option<TodoStocke>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|t| t.owner_id == owner_id && t.id == id).cloned())
    }
    async fn find_all(&self, owner_id: &str) -> Result<Vec<TodoStocke>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().filter(|t| t.owner_id == owner_id).cloned().collect())
    }
    async fn save(&self, todo: &TodoStocke) -> Result<(), RepoError> {
        let mut l = self.lignes.lock().unwrap();
        match l.iter_mut().find(|t| t.id == todo.id) {
            Some(t) if t.owner_id == todo.owner_id => *t = todo.clone(),
            Some(_) => {}
            None => l.push(todo.clone()),
        }
        Ok(())
    }
    async fn delete(&self, owner_id: &str, id: &str) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().retain(|t| !(t.owner_id == owner_id && t.id == id));
        Ok(())
    }
    async fn owners(&self) -> Result<Vec<String>, RepoError> {
        let mut o: Vec<String> = self.lignes.lock().unwrap().iter().map(|t| t.owner_id.clone()).collect();
        o.sort();
        o.dedup();
        Ok(o)
    }
}

/// Coffre en mémoire : (personne, clé, active), journal des destructions. `en_panne` simule un
/// coffre injoignable.
#[derive(Default)]
struct Coffre {
    cles: Mutex<Vec<(String, ClePersonne, bool)>>,
    journal: Mutex<Vec<Destruction>>,
    en_panne: Mutex<bool>,
}
impl Coffre {
    fn panne(&self) -> Result<(), RepoError> {
        if *self.en_panne.lock().unwrap() { Err(RepoError::Indisponible("coffre injoignable".into())) } else { Ok(()) }
    }
    fn nombre(&self, personne: &str) -> usize {
        self.cles.lock().unwrap().iter().filter(|c| c.0 == personne).count()
    }
}
impl CoffreDeCles for Coffre {
    async fn active(&self, personne: &str) -> Result<Option<ClePersonne>, RepoError> {
        self.panne()?;
        Ok(self.cles.lock().unwrap().iter().find(|c| c.0 == personne && c.2).map(|c| c.1.clone()))
    }
    async fn trouver(&self, personne: &str, id: &CleId) -> Result<Option<ClePersonne>, RepoError> {
        self.panne()?;
        Ok(self.cles.lock().unwrap().iter().find(|c| c.0 == personne && &c.1.id == id).map(|c| c.1.clone()))
    }
    async fn creer_active(&self, personne: &str, cle: &ClePersonne, _: &str) -> Result<ClePersonne, RepoError> {
        self.panne()?;
        let mut l = self.cles.lock().unwrap();
        if let Some(c) = l.iter().find(|c| c.0 == personne && c.2) {
            return Ok(c.1.clone());
        }
        l.push((personne.into(), cle.clone(), true));
        Ok(cle.clone())
    }
    async fn remplacer_active(&self, personne: &str, cle: &ClePersonne, _: &str) -> Result<(), RepoError> {
        self.panne()?;
        let mut l = self.cles.lock().unwrap();
        for c in l.iter_mut().filter(|c| c.0 == personne) {
            c.2 = false;
        }
        l.push((personne.into(), cle.clone(), true));
        Ok(())
    }
    async fn cles(&self, personne: &str) -> Result<Vec<CleId>, RepoError> {
        self.panne()?;
        let mut v: Vec<(bool, CleId)> = self.cles.lock().unwrap().iter().filter(|c| c.0 == personne).map(|c| (c.2, c.1.id.clone())).collect();
        v.sort_by_key(|c| c.0);
        Ok(v.into_iter().map(|c| c.1).collect())
    }
    async fn detruire(&self, personne: &str, d: &Destruction) -> Result<(), RepoError> {
        self.panne()?;
        self.cles.lock().unwrap().retain(|c| !(c.0 == personne && c.1.id == d.cle_id));
        self.journal.lock().unwrap().push(d.clone());
        Ok(())
    }
    async fn lot(&self, apres: Option<&CleId>, limite: u32) -> Result<Vec<(String, ClePersonne)>, RepoError> {
        self.panne()?;
        let mut v: Vec<(String, ClePersonne)> = self.cles.lock().unwrap().iter()
            .filter(|c| apres.map_or(true, |a| c.1.id.as_str() > a.as_str()))
            .map(|c| (c.0.clone(), c.1.clone())).collect();
        v.sort_by(|a, b| a.1.id.as_str().cmp(b.1.id.as_str()));
        v.truncate(limite as usize);
        Ok(v)
    }
    async fn reenvelopper(&self, personne: &str, id: &CleId, ancienne: &CleEnveloppee, nouvelle: &CleEnveloppee) -> Result<bool, RepoError> {
        self.panne()?;
        let mut l = self.cles.lock().unwrap();
        match l.iter_mut().find(|c| c.0 == personne && &c.1.id == id && &c.1.enveloppee == ancienne) {
            Some(c) => { c.1.enveloppee = nouvelle.clone(); Ok(true) }
            None => Ok(false),
        }
    }
}

/// Chiffreur à versions, comme le transit d'OpenBao : une clé maîtresse `Local` par version,
/// enveloppes `vault:vN:…`, rotation, version minimale de déchiffrement ; il note les clés qu'on
/// lui demande d'oublier (cache).
struct Chiffre {
    maitresses: [Local; 3],
    courante: AtomicU32,
    minimale: AtomicU32,
    oubliees: Mutex<Vec<CleEnveloppee>>,
}
type Ce = todo::domain::chiffrement::ChiffrementError;
impl Chiffre {
    fn new() -> Self {
        Self { maitresses: [Local::new(), Local::new(), Local::new()], courante: AtomicU32::new(1), minimale: AtomicU32::new(1), oubliees: Mutex::new(Vec::new()) }
    }
    fn tourner(&self) { self.courante.fetch_add(1, Ordering::SeqCst); }
    fn relever(&self, v: u32) { self.minimale.store(v, Ordering::SeqCst); }
    async fn envelopper(&self, v: u32, brute: CleEnveloppee) -> CleEnveloppee {
        let mut e = format!("vault:v{v}:").into_bytes();
        e.extend(brute.0);
        CleEnveloppee(e)
    }
    fn ouvrir(&self, c: &CleEnveloppee) -> Result<(u32, CleEnveloppee), Ce> {
        let v = c.version_maitresse().ok_or_else(|| Ce::Integrite("enveloppe sans version".into()))?;
        if v < self.minimale.load(Ordering::SeqCst) {
            return Err(Ce::Integrite(format!("version v{v} retirée")));
        }
        let entete = format!("vault:v{v}:").len();
        Ok((v, CleEnveloppee(c.0[entete..].to_vec())))
    }
}
impl Chiffreur for Chiffre {
    fn variante(&self) -> &str { "local" }
    async fn nouvelle_cle(&self) -> Result<(todo::domain::chiffrement::CleDonnees, CleEnveloppee), Ce> {
        let v = self.courante.load(Ordering::SeqCst);
        let (cle, brute) = self.maitresses[v as usize - 1].nouvelle_cle().await?;
        Ok((cle, self.envelopper(v, brute).await))
    }
    async fn desenvelopper(&self, c: &CleEnveloppee) -> Result<todo::domain::chiffrement::CleDonnees, Ce> {
        let (v, brute) = self.ouvrir(c)?;
        self.maitresses[v as usize - 1].desenvelopper(&brute).await
    }
    fn chiffrer_champ(&self, c: &todo::domain::chiffrement::CleDonnees, ctx: &str, clair: &str) -> Result<Vec<u8>, Ce> {
        self.maitresses[0].chiffrer_champ(c, ctx, clair)
    }
    fn dechiffrer_champ(&self, c: &todo::domain::chiffrement::CleDonnees, ctx: &str, x: &[u8]) -> Result<String, Ce> {
        self.maitresses[0].dechiffrer_champ(c, ctx, x)
    }
    fn oublier(&self, c: &CleEnveloppee) {
        self.oubliees.lock().unwrap().push(c.clone());
    }
    /// Comme `transit/rewrap` : rouvre sous l'ancienne version, renveloppe sous la courante,
    /// sans rien rendre en clair à l'appelant.
    async fn reenvelopper(&self, c: &CleEnveloppee) -> Result<Option<CleEnveloppee>, Ce> {
        let courante = self.courante.load(Ordering::SeqCst);
        let (v, _) = self.ouvrir(c)?;
        if v == courante {
            return Ok(None);
        }
        let cle = self.desenvelopper(c).await?;
        let brute = self.maitresses[courante as usize - 1].envelopper(&cle)?;
        Ok(Some(self.envelopper(courante, brute).await))
    }
    async fn indexer(&self, ctx: &str, valeur: &str) -> Result<Option<String>, Ce> {
        self.maitresses[0].indexer(ctx, valeur).await
    }
}

/// Seule `delete` sert ici ; le reste du port est couvert par `tests/identity.rs`.
#[derive(Default)]
struct Comptes {
    effaces: Mutex<HashSet<String>>,
}
impl AccountRepository for Comptes {
    async fn find_by_email(&self, _: &Email) -> Result<Option<AccountRecord>, RepoError> { unimplemented!() }
    async fn find(&self, _: &str) -> Result<Option<Account>, RepoError> { unimplemented!() }
    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        Ok(self.effaces.lock().unwrap().insert(id.to_string()))
    }
    async fn insert(&self, _: &Account, _: &str) -> Result<bool, RepoError> { unimplemented!() }
    async fn find_or_create_external(&self, _: &ExternalIdentity, _: &Account) -> Result<Account, RepoError> { unimplemented!() }
    async fn reserve_attempt(&self, _: &str, _: i64) -> Result<Result<Lock, Locked>, RepoError> { unimplemented!() }
    async fn reset_lock(&self, _: &str) -> Result<(), RepoError> { unimplemented!() }
}

struct Horloge;
impl Clock for Horloge {
    fn now(&self) -> String { "2026-11-28T12:00:00Z".into() }
    fn unix(&self) -> i64 { 1_795_000_000 }
    fn dans(&self, s: i64) -> String { format!("+{s}s") }
}

struct Ids(Mutex<u32>);
impl IdGenerator for Ids {
    fn uuid(&self) -> String {
        let mut n = self.0.lock().unwrap();
        *n += 1;
        format!("id-{n}")
    }
}

/// Le monde d'un scénario : un stockage, un coffre, un chiffreur, un niveau.
struct Monde {
    stockage: Stockage,
    coffre: Coffre,
    chiffre: Chiffre,
    ids: Ids,
    comptes: Comptes,
}
impl Monde {
    fn new() -> Self {
        Self {
            stockage: Stockage::default(),
            coffre: Coffre::default(),
            chiffre: Chiffre::new(),
            ids: Ids(Mutex::new(0)),
            comptes: Comptes::default(),
        }
    }
    fn protecteur(&self, niveau: Protection) -> Protecteur<'_, Chiffre, Coffre> {
        Protecteur { niveau, chiffreur: &self.chiffre, coffre: &self.coffre, ids: &self.ids, clock: &Horloge }
    }
    fn todos(&self, niveau: Protection) -> TodoProtege<'_, Stockage, Chiffre, Coffre> {
        self.todos_sur(&self.stockage, niveau)
    }
    fn todos_sur<'a>(&'a self, s: &'a Stockage, niveau: Protection) -> TodoProtege<'a, Stockage, Chiffre, Coffre> {
        TodoProtege { store: s, protecteur: self.protecteur(niveau) }
    }
    async fn creer(&self, qui: &CurrentUser, titre: &str) {
        let repo = self.todos(Protection::ParPersonne);
        CreateTodo { repo: &repo, clock: &Horloge, ids: &self.ids }.execute(qui, titre).await.unwrap();
    }
    async fn lister_sur(&self, s: &Stockage, qui: &CurrentUser) -> Vec<String> {
        let repo = self.todos_sur(s, Protection::ParPersonne);
        ListTodos { repo: &repo }.execute(qui).await.unwrap().iter().map(|t| t.title().to_string()).collect()
    }
    async fn lister(&self, qui: &CurrentUser) -> Vec<String> {
        self.lister_sur(&self.stockage, qui).await
    }
}

fn alice() -> CurrentUser { CurrentUser::new("compte-a".into()).unwrap() }
fn bob() -> CurrentUser { CurrentUser::new("compte-b".into()).unwrap() }

// --- Scénarios ------------------------------------------------------------------------------

#[tokio::test] // SEC-K12 @nominal — nouveaux standards : la base ne contient que du chiffré
async fn par_personne_la_base_ne_contient_que_du_chiffre() {
    let m = Monde::new();
    m.creer(&alice(), "rendez-vous chez le médecin").await;
    let stockes = m.stockage.titres("compte-a");
    assert!(stockes[0].starts_with(ENTETE), "stocké : {}", stockes[0]);
    assert!(!stockes[0].contains("médecin"));
    assert_eq!(m.lister(&alice()).await, vec!["rendez-vous chez le médecin"]);
    assert_eq!(m.coffre.nombre("compte-a"), 1, "une seule clé par personne");
    m.creer(&alice(), "second").await;
    assert_eq!(m.coffre.nombre("compte-a"), 1, "la clé active est réutilisée");
}

#[tokio::test] // @security SEC-K13 — droit à l'effacement : une sauvegarde prise avant devient illisible
async fn effacer_rend_illisible_une_sauvegarde_prise_avant() {
    let m = Monde::new();
    m.creer(&alice(), "secret d'alice").await;
    m.creer(&bob(), "note de bob").await;
    let sauvegarde = m.stockage.copie();

    let uc = EffacerPersonne { accounts: &m.comptes, protecteur: m.protecteur(Protection::ParPersonne), retention_s: 3600 };
    let fait = uc.execute("compte-a").await.unwrap();
    assert_eq!((fait.cles_detruites, fait.compte_supprime), (1, true));

    assert!(m.lister_sur(&sauvegarde, &alice()).await.is_empty(), "la sauvegarde ne livre plus rien d'alice");
    assert_eq!(m.lister_sur(&sauvegarde, &bob()).await, vec!["note de bob"], "bob n'est pas touché");
    let journal = m.coffre.journal.lock().unwrap();
    assert_eq!(journal.len(), 1);
    assert_eq!((journal[0].motif, journal[0].fin_retention.as_str()), (Motif::Effacement, "+3600s"));
    assert_eq!(m.chiffre.oubliees.lock().unwrap().len(), 1, "le cache oublie la clé avant sa destruction");
}

#[tokio::test] // SEC-K13 @edge — effacer deux fois ne casse rien
async fn effacer_est_rejouable() {
    let m = Monde::new();
    m.creer(&alice(), "x").await;
    let uc = EffacerPersonne { accounts: &m.comptes, protecteur: m.protecteur(Protection::ParPersonne), retention_s: 0 };
    uc.execute("compte-a").await.unwrap();
    let encore = uc.execute("compte-a").await.unwrap();
    assert_eq!((encore.cles_detruites, encore.compte_supprime), (0, false));
}

#[tokio::test] // @security SEC-K14 — compromission : nouvelle clé, données réécrites, ancien dump inutilisable
async fn renouveler_apres_compromission() {
    let m = Monde::new();
    m.creer(&alice(), "a1").await;
    m.creer(&alice(), "a2").await;
    let dump = m.stockage.copie();
    let avant = m.stockage.titres("compte-a");

    let registre = Registre::default();
    let comptes = m.comptes_sur(&registre, Protection::ParPersonne);
    comptes.insert(&compte("compte-a", "alice@exemple.test"), "h").await.unwrap();
    let courriel_avant = registre.ligne("compte-a").email;

    let todos = m.todos(Protection::ParPersonne);
    let n = RenouvelerCles { todos: &todos, comptes: &comptes, retention_s: 60 }.execute("compte-a").await.unwrap();
    assert_eq!(n, 2);
    assert_ne!(registre.ligne("compte-a").email, courriel_avant, "le courriel est rechiffré");
    let retrouve = comptes.find_by_email(&courriel("alice@exemple.test")).await.unwrap();
    assert_eq!(retrouve.map(|r| r.account.id().to_string()).as_deref(), Some("compte-a"), "le compte n'est pas perdu");

    let apres = m.stockage.titres("compte-a");
    assert!(apres.iter().zip(&avant).all(|(a, b)| a != b), "chaque champ est rechiffré");
    let mut lu = m.lister(&alice()).await;
    lu.sort();
    assert_eq!(lu, vec!["a1", "a2"], "les données restent lisibles sous la nouvelle clé");
    assert!(m.lister_sur(&dump, &alice()).await.is_empty(), "le dump volé ne s'ouvre plus");
    assert_eq!(m.coffre.nombre("compte-a"), 1, "seule la nouvelle clé reste");
    assert_eq!(m.coffre.journal.lock().unwrap()[0].motif, Motif::Compromission);
}

#[tokio::test] // @nominal — rétrofit : les valeurs claires héritées sont lues, puis protégées
async fn proteger_l_existant_d_une_application_retrofitee() {
    let m = Monde::new();
    m.stockage.poser_clair("h1", "compte-a", "hérité 1");
    m.stockage.poser_clair("h2", "compte-b", "hérité 2");
    assert_eq!(m.lister(&alice()).await, vec!["hérité 1"], "lecture tolérante avant la migration");

    let todos = m.todos(Protection::ParPersonne);
    assert_eq!(ProtegerExistant { todos: &todos }.execute().await.unwrap(), (2, 2));
    assert!(m.stockage.titres("compte-a")[0].starts_with(ENTETE));
    assert!(m.stockage.titres("compte-b")[0].starts_with(ENTETE));
    assert_eq!(m.lister(&bob()).await, vec!["hérité 2"]);
    assert_eq!(ProtegerExistant { todos: &todos }.execute().await.unwrap(), (2, 0), "rejouable : rien à refaire");
}

#[tokio::test] // @edge — une écriture sur une ligne héritée la protège au passage
async fn ecrire_une_ligne_heritee_la_protege() {
    let m = Monde::new();
    m.stockage.poser_clair("h1", "compte-a", "hérité");
    let repo = m.todos(Protection::ParPersonne);
    ToggleTodo { repo: &repo, clock: &Horloge }.execute(&alice(), "h1").await.unwrap();
    assert!(m.stockage.titres("compte-a")[0].starts_with(ENTETE));
}

#[tokio::test] // @nominal — anciens standards : rien ne change, aucune clé n'est créée
async fn anciens_standards_en_clair() {
    let m = Monde::new();
    let repo = m.todos(Protection::Clair);
    CreateTodo { repo: &repo, clock: &Horloge, ids: &m.ids }.execute(&alice(), "en clair").await.unwrap();
    assert_eq!(m.stockage.titres("compte-a"), vec!["en clair"]);
    assert_eq!(m.coffre.nombre("compte-a"), 0);
}

#[tokio::test] // @security SEC-K17 — protection désactivée sur des données protégées : refus, jamais « effacé »
async fn donnee_protegee_lue_sans_protection_est_indisponible() {
    let m = Monde::new();
    m.creer(&alice(), "protégé").await;
    let repo = m.todos(Protection::Clair);
    assert!(matches!(ListTodos { repo: &repo }.execute(&alice()).await, Err(Error::Indisponible(_))));
}

#[tokio::test] // @security SEC-K15 — coffre injoignable : 503, jamais de clair ni de perte silencieuse
async fn coffre_injoignable_rend_indisponible() {
    let m = Monde::new();
    m.creer(&alice(), "x").await;
    *m.coffre.en_panne.lock().unwrap() = true;
    let repo = m.todos(Protection::ParPersonne);
    assert!(matches!(ListTodos { repo: &repo }.execute(&alice()).await, Err(Error::Indisponible(_))));
    let r = CreateTodo { repo: &repo, clock: &Horloge, ids: &m.ids }.execute(&alice(), "y").await;
    assert!(matches!(r, Err(Error::Indisponible(_))));
}

#[tokio::test] // @security SEC-K16 — un chiffré déplacé vers une autre ligne ne se déchiffre pas
async fn chiffre_deplace_ne_s_ouvre_pas() {
    let m = Monde::new();
    m.creer(&alice(), "un").await;
    m.creer(&alice(), "deux").await;
    {
        let mut l = m.stockage.lignes.lock().unwrap();
        let t0 = l[0].title.clone();
        l[1].title = t0;
    }
    let repo = m.todos(Protection::ParPersonne);
    assert!(matches!(ListTodos { repo: &repo }.execute(&alice()).await, Err(Error::Repo(_))));
}

impl Monde {
    fn enveloppes(&self) -> Vec<CleEnveloppee> {
        self.coffre.cles.lock().unwrap().iter().map(|c| c.1.enveloppee.clone()).collect()
    }
    async fn reenvelopper(&self, lot: u32) -> Result<Reenveloppe, Error> {
        ReenvelopperCles { chiffreur: &self.chiffre, coffre: &self.coffre, lot }.execute().await
    }
}

#[tokio::test] // SEC-K14 @nominal — rotation de la clé maîtresse : toutes les clés passent sous la nouvelle version
async fn rotation_puis_reenveloppement() {
    let m = Monde::new();
    m.creer(&alice(), "a").await;
    m.creer(&bob(), "b").await;
    let avant = m.enveloppes();
    m.chiffre.tourner();
    // Lots d'une clé : le parcours par pages ne saute ni ne répète personne.
    let bilan = m.reenvelopper(1).await.unwrap();
    assert_eq!(bilan, Reenveloppe { cles: 2, reenveloppees: 2, version_min: Some(2), version_max: Some(2) });
    assert!(m.enveloppes().iter().all(|e| e.version_maitresse() == Some(2)));
    assert_eq!(m.chiffre.oubliees.lock().unwrap().len(), 2, "les anciennes enveloppes quittent le cache");
    // Les données se relisent, sous la même clé de personne (aucune réécriture des todos).
    assert_eq!((m.lister(&alice()).await, m.lister(&bob()).await), (vec!["a".to_string()], vec!["b".to_string()]));
    // La version 1 retirée : une copie du coffre prise avant ne s'ouvre plus, l'actuel si.
    m.chiffre.relever(2);
    for e in &avant {
        assert!(m.chiffre.desenvelopper(e).await.is_err(), "une enveloppe v1 volée ne s'ouvre plus");
    }
    assert_eq!(m.lister(&alice()).await, vec!["a".to_string()]);
}

#[tokio::test] // @edge — rejouable : un second passage ne réécrit rien
async fn reenveloppement_rejouable() {
    let m = Monde::new();
    m.creer(&alice(), "a").await;
    m.chiffre.tourner();
    m.reenvelopper(100).await.unwrap();
    let second = m.reenvelopper(100).await.unwrap();
    assert_eq!(second, Reenveloppe { cles: 1, reenveloppees: 0, version_min: Some(2), version_max: Some(2) });
}

#[tokio::test] // @edge — le bilan dit la plus ancienne version en usage : relever plus haut casserait la lecture
async fn bilan_avant_rotation() {
    let m = Monde::new();
    m.creer(&alice(), "a").await;
    let bilan = m.reenvelopper(100).await.unwrap();
    assert_eq!(bilan, Reenveloppe { cles: 1, reenveloppees: 0, version_min: Some(1), version_max: Some(1) });
    m.chiffre.tourner();
    m.chiffre.relever(2); // erreur d'opérateur : relevé sans réenvelopper
    let repo = m.todos(Protection::ParPersonne);
    assert!(ListTodos { repo: &repo }.execute(&alice()).await.is_err(), "lecture refusée, jamais de clair");
}

#[tokio::test] // @negative — coffre injoignable : refus, rien n'est modifié
async fn reenveloppement_coffre_injoignable() {
    let m = Monde::new();
    m.creer(&alice(), "a").await;
    m.chiffre.tourner();
    *m.coffre.en_panne.lock().unwrap() = true;
    assert!(matches!(m.reenvelopper(100).await, Err(Error::Indisponible(_))));
    *m.coffre.en_panne.lock().unwrap() = false;
    assert!(m.enveloppes().iter().all(|e| e.version_maitresse() == Some(1)));
}

#[tokio::test] // @security SEC-K18 — une clé détruite pendant le passage n'est pas ressuscitée
async fn cle_detruite_pendant_le_passage() {
    let m = Monde::new();
    m.creer(&alice(), "a").await;
    let cle = m.coffre.cles.lock().unwrap()[0].1.clone();
    m.chiffre.tourner();
    let nouvelle = m.chiffre.reenvelopper(&cle.enveloppee).await.unwrap().unwrap();
    m.coffre.cles.lock().unwrap().clear(); // effacée entre la lecture du lot et l'écriture
    assert!(!m.coffre.reenvelopper("compte-a", &cle.id, &cle.enveloppee, &nouvelle).await.unwrap());
    assert!(m.coffre.cles.lock().unwrap().is_empty());
}

// --- Comptes : courriel chiffré, retrouvé par son index aveugle (ADR-002, point 11) ----------

/// Table des comptes en mémoire : (compte, émetteur et sujet externes).
#[derive(Default)]
struct Registre {
    lignes: Mutex<Vec<(CompteStocke, Option<(String, String)>)>>,
}
impl Registre {
    fn copie(&self) -> Registre {
        Registre { lignes: Mutex::new(self.lignes.lock().unwrap().clone()) }
    }
    fn ligne(&self, id: &str) -> CompteStocke {
        self.lignes.lock().unwrap().iter().find(|(c, _)| c.id == id).unwrap().0.clone()
    }
    fn poser_clair(&self, id: &str, email: &str) {
        let c = CompteStocke { id: id.into(), email_index: email.into(), email: email.into(), password_hash: Some("h".into()), created_at: "t".into() };
        self.lignes.lock().unwrap().push((c, None));
    }
}
impl AccountStore for Registre {
    async fn find_by_index(&self, i: &str) -> Result<Option<CompteStocke>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|(c, x)| c.email_index == i && x.is_none()).map(|(c, _)| c.clone()))
    }
    async fn find(&self, id: &str) -> Result<Option<CompteStocke>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|(c, _)| c.id == id).map(|(c, _)| c.clone()))
    }
    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        let n = l.len();
        l.retain(|(c, _)| c.id != id);
        Ok(l.len() < n)
    }
    async fn insert(&self, c: &CompteStocke) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        if l.iter().any(|(x, e)| x.email_index == c.email_index && e.is_none()) {
            return Ok(false);
        }
        l.push((c.clone(), None));
        Ok(true)
    }
    async fn find_external(&self, iss: &str, sub: &str) -> Result<Option<CompteStocke>, RepoError> {
        let cle = Some((iss.to_string(), sub.to_string()));
        Ok(self.lignes.lock().unwrap().iter().find(|(_, e)| *e == cle).map(|(c, _)| c.clone()))
    }
    async fn insert_external(&self, c: &CompteStocke, iss: &str, sub: &str) -> Result<bool, RepoError> {
        let cle = Some((iss.to_string(), sub.to_string()));
        let mut l = self.lignes.lock().unwrap();
        if l.iter().any(|(_, e)| *e == cle) {
            return Ok(false);
        }
        l.push((c.clone(), cle));
        Ok(true)
    }
    async fn set_email(&self, id: &str, i: &str, e: &str) -> Result<(), RepoError> {
        if let Some((c, _)) = self.lignes.lock().unwrap().iter_mut().find(|(c, _)| c.id == id) {
            c.email_index = i.into();
            c.email = e.into();
        }
        Ok(())
    }
    async fn lot(&self, apres: Option<&str>, limite: u32) -> Result<Vec<CompteStocke>, RepoError> {
        let mut v: Vec<CompteStocke> = self.lignes.lock().unwrap().iter().map(|(c, _)| c.clone()).filter(|c| apres.is_none_or(|a| c.id.as_str() > a)).collect();
        v.sort_by(|a, b| a.id.cmp(&b.id));
        v.truncate(limite as usize);
        Ok(v)
    }
    async fn reserve_attempt(&self, _: &str, _: i64) -> Result<Result<Lock, Locked>, RepoError> { unimplemented!() }
    async fn reset_lock(&self, _: &str) -> Result<(), RepoError> { unimplemented!() }
}

impl Monde {
    fn comptes_sur<'a>(&'a self, r: &'a Registre, niveau: Protection) -> AccountProtege<'a, Registre, Chiffre, Coffre> {
        AccountProtege { store: r, protecteur: self.protecteur(niveau) }
    }
}

fn courriel(s: &str) -> Email { Email::new(s).unwrap() }
fn compte(id: &str, email: &str) -> Account { Account::new(id.into(), courriel(email), "t".into()) }

#[tokio::test] // @security SEC-K12 — nouveaux standards : ni le courriel ni son index ne se lisent en base
async fn courriel_chiffre_et_index_aveugle() {
    let (m, r) = (Monde::new(), Registre::default());
    let comptes = m.comptes_sur(&r, Protection::ParPersonne);
    assert!(comptes.insert(&compte("compte-a", "alice@exemple.test"), "h").await.unwrap());
    let l = r.ligne("compte-a");
    assert!(l.email.starts_with(ENTETE), "stocké : {}", l.email);
    assert!(!l.email.contains("alice") && !l.email_index.contains("alice"));
    assert!(l.email_index.starts_with("vault:v1:"), "index : {}", l.email_index);
    let lu = comptes.find_by_email(&courriel("ALICE@exemple.test")).await.unwrap().unwrap();
    assert_eq!((lu.account.id(), lu.account.email().as_str()), ("compte-a", "alice@exemple.test"));
    assert!(!comptes.insert(&compte("compte-b", "alice@exemple.test"), "h").await.unwrap(), "l'unicité tient sur l'index");
    assert!(comptes.find_by_email(&courriel("bob@exemple.test")).await.unwrap().is_none());
}

#[tokio::test] // @security SEC-K13 — effacement : le courriel d'une sauvegarde prise avant ne s'ouvre plus
async fn effacer_rend_le_courriel_illisible() {
    let (m, r) = (Monde::new(), Registre::default());
    let comptes = m.comptes_sur(&r, Protection::ParPersonne);
    comptes.insert(&compte("compte-a", "alice@exemple.test"), "h").await.unwrap();
    let sauvegarde = r.copie();
    let uc = EffacerPersonne { accounts: &comptes, protecteur: m.protecteur(Protection::ParPersonne), retention_s: 0 };
    assert_eq!(uc.execute("compte-a").await.unwrap(), todo::application::protection::Efface { cles_detruites: 1, compte_supprime: true });
    let restaure = m.comptes_sur(&sauvegarde, Protection::ParPersonne);
    assert!(restaure.find_by_email(&courriel("alice@exemple.test")).await.unwrap().is_none(), "introuvable une fois la clé détruite");
    assert!(restaure.find("compte-a").await.unwrap().is_none());
}

#[tokio::test] // @nominal — anciens standards : l'index est le courriel, rien n'est chiffré
async fn comptes_en_clair() {
    let (m, r) = (Monde::new(), Registre::default());
    let comptes = m.comptes_sur(&r, Protection::Clair);
    comptes.insert(&compte("compte-a", "alice@exemple.test"), "h").await.unwrap();
    let l = r.ligne("compte-a");
    assert_eq!((l.email.as_str(), l.email_index.as_str()), ("alice@exemple.test", "alice@exemple.test"));
    assert_eq!(m.coffre.nombre("compte-a"), 0);
}

#[tokio::test] // @nominal — rétrofit : les courriels clairs hérités passent sous l'index aveugle
async fn proteger_les_comptes_herites() {
    let (m, r) = (Monde::new(), Registre::default());
    r.poser_clair("compte-a", "alice@exemple.test");
    r.poser_clair("compte-b", "bob@exemple.test");
    let comptes = m.comptes_sur(&r, Protection::ParPersonne);
    assert_eq!(ProtegerComptes { comptes: &comptes, lot: 1 }.execute().await.unwrap(), 2, "par lots de un");
    assert!(r.ligne("compte-a").email.starts_with(ENTETE));
    assert_ne!(r.ligne("compte-b").email_index, "bob@exemple.test");
    assert_eq!(comptes.find_by_email(&courriel("bob@exemple.test")).await.unwrap().unwrap().account.id(), "compte-b");
    assert_eq!(ProtegerComptes { comptes: &comptes, lot: 1 }.execute().await.unwrap(), 0, "rejouable : rien à refaire");
}

#[tokio::test] // @edge — compte délégué : retrouvé, chiffré sous son id ; courriel changé, réécrit
async fn compte_externe_retrouve_puis_mis_a_jour() {
    let (m, r) = (Monde::new(), Registre::default());
    let comptes = m.comptes_sur(&r, Protection::ParPersonne);
    let id = |e: &str| ExternalIdentity::new("https://idp".into(), "sub-1".into(), e).unwrap();
    let a = comptes.find_or_create_external(&id("a@exemple.test"), &compte("compte-x", "a@exemple.test")).await.unwrap();
    let b = comptes.find_or_create_external(&id("a@exemple.test"), &compte("compte-y", "a@exemple.test")).await.unwrap();
    assert_eq!((a.id(), b.id()), ("compte-x", "compte-x"), "le candidat du second passage est ignoré");
    assert_eq!(m.coffre.nombre("compte-y"), 0, "aucune clé pour le candidat ignoré");
    let c = comptes.find_or_create_external(&id("nouveau@exemple.test"), &compte("compte-z", "nouveau@exemple.test")).await.unwrap();
    assert_eq!((c.id(), c.email().as_str()), ("compte-x", "nouveau@exemple.test"));
    assert_eq!(comptes.find("compte-x").await.unwrap().unwrap().email().as_str(), "nouveau@exemple.test");
    assert!(comptes.find_by_email(&courriel("nouveau@exemple.test")).await.unwrap().is_none(), "un compte délégué n'ouvre pas de session interne");
}
