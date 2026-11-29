//! Comptes protégés — **Rust pur** (std uniquement, gate H1). Le courriel est une donnée
//! personnelle comme une autre : aux nouveaux standards, il est **chiffré sous la clé de sa
//! personne** (illisible après effacement, sauvegardes comprises) et retrouvé par son **index
//! aveugle** (HMAC calculé par le service de clés, ADR-002, point 11). Aux anciens standards,
//! l'index est le courriel lui-même et rien ne change.
//!
//! Même découpage que pour les todos : l'adaptateur SQL implémente [`AccountStore`] (formes
//! stockées seulement, jamais une clé) ; [`AccountProtege`] en fait l'[`AccountRepository`] du kit.

use super::chiffrement::Chiffreur;
use super::identity::{Account, AccountRecord, AccountRepository, Email, ExternalIdentity, Lock, Locked};
use super::protection::{ClesOuvertes, CoffreDeCles, Protecteur};
use super::RepoError;

/// Contexte de l'index aveugle du courriel (séparation des usages du HMAC).
pub const CONTEXTE_INDEX_COURRIEL: &str = "courriel";

/// Contexte du courriel chiffré d'un compte : un chiffré copié d'un compte à l'autre ne s'ouvre pas.
pub fn contexte_courriel(id: &str) -> String {
    format!("compte:{id}:email")
}

/// Forme **stockée** d'un compte.
#[derive(Clone, Debug, PartialEq)]
pub struct CompteStocke {
    pub id: String,
    /// Clé de recherche et d'unicité : courriel normalisé (clair) ou index aveugle.
    pub email_index: String,
    /// Courriel tel qu'il est en base : clair hérité ou chiffré (`pp1:…`).
    pub email: String,
    pub password_hash: Option<String>,
    pub created_at: String,
}

/// Port de **stockage** des comptes (adaptateur SQL).
pub trait AccountStore {
    /// Compte **interne** (jamais délégué) de cet index.
    async fn find_by_index(&self, email_index: &str) -> Result<Option<CompteStocke>, RepoError>;
    async fn find(&self, id: &str) -> Result<Option<CompteStocke>, RepoError>;
    async fn delete(&self, id: &str) -> Result<bool, RepoError>;
    /// Insère un compte interne ; `Ok(false)` si l'index est déjà pris.
    async fn insert(&self, compte: &CompteStocke) -> Result<bool, RepoError>;
    async fn find_external(&self, issuer: &str, subject: &str) -> Result<Option<CompteStocke>, RepoError>;
    /// Insère un compte délégué ; `Ok(false)` si l'identité externe existe déjà (course).
    async fn insert_external(&self, compte: &CompteStocke, issuer: &str, subject: &str) -> Result<bool, RepoError>;
    async fn set_email(&self, id: &str, email_index: &str, email: &str) -> Result<(), RepoError>;
    /// Les comptes après `apres` (ordre des identifiants), `limite` au plus (protection en masse).
    async fn lot(&self, apres: Option<&str>, limite: u32) -> Result<Vec<CompteStocke>, RepoError>;
    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError>;
    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError>;
}

/// L'[`AccountRepository`] du kit : un stockage, protégé selon le niveau retenu. Un compte dont la
/// clé a été détruite (effacement interrompu) **n'existe plus** : introuvable.
pub struct AccountProtege<'a, S: AccountStore, C: Chiffreur, K: CoffreDeCles> {
    pub store: &'a S,
    pub protecteur: Protecteur<'a, C, K>,
}

impl<'a, S: AccountStore, C: Chiffreur, K: CoffreDeCles> AccountProtege<'a, S, C, K> {
    async fn index(&self, email: &Email) -> Result<String, RepoError> {
        Ok(self.protecteur.indexer(CONTEXTE_INDEX_COURRIEL, email.as_str()).await?)
    }

    async fn ouvrir(&self, s: CompteStocke, ouvertes: &mut ClesOuvertes) -> Result<Option<AccountRecord>, RepoError> {
        let Some(clair) = self.protecteur.devoiler(&s.id, &contexte_courriel(&s.id), &s.email, ouvertes).await? else {
            return Ok(None);
        };
        let email = Email::new(&clair).map_err(|_| RepoError::Panne("courriel invalide en base".into()))?;
        Ok(Some(AccountRecord { account: Account::new(s.id, email, s.created_at), password_hash: s.password_hash }))
    }

    async fn sceller(&self, a: &Account, password_hash: Option<String>, ouvertes: &mut ClesOuvertes) -> Result<CompteStocke, RepoError> {
        Ok(CompteStocke {
            id: a.id().to_string(),
            email_index: self.index(a.email()).await?,
            email: self.protecteur.proteger(a.id(), &contexte_courriel(a.id()), a.email().as_str(), ouvertes).await?,
            password_hash,
            created_at: a.created_at().to_string(),
        })
    }

    /// Réécrit le courriel d'un compte s'il n'est pas sous la forme attendue (clair hérité, ou
    /// index qui n'est pas l'index aveugle). Rend `true` s'il a été réécrit.
    pub async fn reecrire(&self, s: CompteStocke, ouvertes: &mut ClesOuvertes) -> Result<bool, RepoError> {
        let active = self.protecteur.coffre.active(&s.id).await.map_err(RepoError::from)?.map(|c| c.id);
        let id = s.id.clone();
        let (index_avant, email_avant) = (s.email_index.clone(), s.email.clone());
        let Some(r) = self.ouvrir(s, ouvertes).await? else { return Ok(false) };
        let index = self.index(r.account.email()).await?;
        if index == index_avant && !self.protecteur.a_reecrire(&email_avant, active.as_ref()) {
            return Ok(false);
        }
        let email = self.protecteur.proteger(&id, &contexte_courriel(&id), r.account.email().as_str(), ouvertes).await?;
        self.store.set_email(&id, &index, &email).await?;
        Ok(true)
    }
}

impl<'a, S: AccountStore, C: Chiffreur, K: CoffreDeCles> AccountRepository for AccountProtege<'a, S, C, K> {
    async fn find_by_email(&self, email: &Email) -> Result<Option<AccountRecord>, RepoError> {
        match self.store.find_by_index(&self.index(email).await?).await? {
            Some(s) => self.ouvrir(s, &mut ClesOuvertes::default()).await,
            None => Ok(None),
        }
    }

    async fn find(&self, id: &str) -> Result<Option<Account>, RepoError> {
        match self.store.find(id).await? {
            Some(s) => Ok(self.ouvrir(s, &mut ClesOuvertes::default()).await?.map(|r| r.account)),
            None => Ok(None),
        }
    }

    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        self.store.delete(id).await
    }

    /// La clé de la personne naît avec son courriel chiffré. Si l'index est déjà pris, cette clé
    /// reste orpheline : elle ne protège rien et ne nomme personne.
    async fn insert(&self, account: &Account, password_hash: &str) -> Result<bool, RepoError> {
        let s = self.sceller(account, Some(password_hash.to_string()), &mut ClesOuvertes::default()).await?;
        self.store.insert(&s).await
    }

    /// Le courriel est chiffré sous la clé du compte **retrouvé**, jamais sous celle du candidat :
    /// on cherche d'abord, on n'insère qu'au premier passage, et une course perdue relit la ligne.
    async fn find_or_create_external(&self, identity: &ExternalIdentity, candidate: &Account) -> Result<Account, RepoError> {
        let (iss, sub) = (identity.issuer(), identity.subject());
        for _ in 0..2 {
            if let Some(s) = self.store.find_external(iss, sub).await? {
                let mut ouvertes = ClesOuvertes::default();
                let (id, created_at) = (s.id.clone(), s.created_at.clone());
                let actuel = self.ouvrir(s, &mut ouvertes).await?.map(|r| r.account);
                if let Some(a) = actuel.filter(|a| a.email() == identity.email()) {
                    return Ok(a);
                }
                // Courriel changé chez le fournisseur, ou clé détruite : on réécrit.
                let a = Account::new(id, identity.email().clone(), created_at);
                let s = self.sceller(&a, None, &mut ouvertes).await?;
                self.store.set_email(&s.id, &s.email_index, &s.email).await?;
                return Ok(a);
            }
            let s = self.sceller(candidate, None, &mut ClesOuvertes::default()).await?;
            if self.store.insert_external(&s, iss, sub).await? {
                return Ok(Account::new(s.id, identity.email().clone(), s.created_at));
            }
        }
        Err(RepoError::Panne("identité externe introuvable après insertion concurrente".into()))
    }

    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError> {
        self.store.reserve_attempt(subject, now).await
    }

    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError> {
        self.store.reset_lock(subject).await
    }
}

