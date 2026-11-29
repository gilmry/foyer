//! Cas d'usage de la protection par personne — **Rust pur**. Effacer une personne, renouveler ses
//! clés après une compromission, protéger l'existant d'une application rétrofitée.

use super::Error;
use crate::domain::chiffrement::Chiffreur;
use crate::domain::comptes::{AccountProtege, AccountStore};
use crate::domain::identity::AccountRepository;
use crate::domain::protection::{ClesOuvertes, CoffreDeCles, Motif, Protecteur, ProtectionError};
use crate::domain::{TodoProtege, TodoStore};

impl From<ProtectionError> for Error {
    fn from(e: ProtectionError) -> Self {
        match e {
            ProtectionError::Indisponible(m) => Error::Indisponible(m),
            ProtectionError::Integrite(m) => Error::Repo(format!("intégrité : {m}")),
        }
    }
}

/// Durée de conservation du journal des destructions, par défaut (un an).
pub const RETENTION_JOURNAL_S: i64 = 365 * 24 * 3600;

/// Droit à l'effacement. **D'abord la clé** (c'est elle qui rend les données illisibles partout,
/// sauvegardes comprises), puis le compte et tout ce qui en dépend. Si le second temps échoue,
/// le premier tient : les données restantes sont déjà illisibles, et l'effacement se rejoue.
pub struct EffacerPersonne<'a, A: AccountRepository, C: Chiffreur, K: CoffreDeCles> {
    pub accounts: &'a A,
    pub protecteur: Protecteur<'a, C, K>,
    pub retention_s: i64,
}

/// Ce qu'un effacement a fait : clés détruites, compte supprimé.
#[derive(Debug, PartialEq)]
pub struct Efface {
    pub cles_detruites: usize,
    pub compte_supprime: bool,
}

impl<'a, A: AccountRepository, C: Chiffreur, K: CoffreDeCles> EffacerPersonne<'a, A, C, K> {
    pub async fn execute(&self, personne: &str) -> Result<Efface, Error> {
        let cles_detruites = self.protecteur.detruire_tout(personne, Motif::Effacement, self.retention_s).await?;
        let compte_supprime = self.accounts.delete(personne).await?;
        Ok(Efface { cles_detruites, compte_supprime })
    }
}

/// Révocation après compromission (backend, base ou clés désenveloppées exposées) : une nouvelle
/// clé pour la personne, ses données réécrites dessous, **puis** les anciennes clés détruites
/// (motif `compromission`). Une interruption ne perd rien : les anciennes clés restent tant que
/// la réécriture n'est pas finie, et le renouvellement se rejoue.
///
/// Le courriel du compte est réécrit aussi, **avant** la destruction : sous l'ancienne clé, il
/// deviendrait illisible et le compte serait perdu.
pub struct RenouvelerCles<'a, S: TodoStore, A: AccountStore, C: Chiffreur, K: CoffreDeCles> {
    pub todos: &'a TodoProtege<'a, S, C, K>,
    pub comptes: &'a AccountProtege<'a, A, C, K>,
    pub retention_s: i64,
}

impl<'a, S: TodoStore, A: AccountStore, C: Chiffreur, K: CoffreDeCles> RenouvelerCles<'a, S, A, C, K> {
    /// Rend le nombre de todos réécrits.
    pub async fn execute(&self, personne: &str) -> Result<usize, Error> {
        let p = &self.todos.protecteur;
        let mut ouvertes = ClesOuvertes::default();
        let (nouvelle, anciennes) = p.renouveler(personne, &mut ouvertes).await?;
        let n = self.todos.reecrire(personne, Some(&nouvelle), &mut ouvertes).await?;
        if let Some(compte) = self.comptes.store.find(personne).await? {
            self.comptes.reecrire(compte, &mut ouvertes).await?;
        }
        for cle_id in anciennes {
            p.detruire(personne, cle_id, Motif::Compromission, self.retention_s).await?;
        }
        Ok(n)
    }
}

/// Rétrofit vers les nouveaux standards : chiffre, sous la clé de leur propriétaire, les valeurs
/// claires héritées. Sans arrêt de service (lecture tolérante), et rejouable.
pub struct ProtegerExistant<'a, S: TodoStore, C: Chiffreur, K: CoffreDeCles> {
    pub todos: &'a TodoProtege<'a, S, C, K>,
}

impl<'a, S: TodoStore, C: Chiffreur, K: CoffreDeCles> ProtegerExistant<'a, S, C, K> {
    /// Rend (propriétaires traités, todos réécrits).
    pub async fn execute(&self) -> Result<(usize, usize), Error> {
        let owners = self.todos.store.owners().await?;
        let mut n = 0;
        for owner in &owners {
            let active = self.todos.protecteur.coffre.active(owner).await.map_err(ProtectionError::from)?.map(|c| c.id);
            n += self.todos.reecrire(owner, active.as_ref(), &mut ClesOuvertes::default()).await?;
        }
        Ok((owners.len(), n))
    }
}

/// Rétrofit des comptes (ADR-002, point 11) : chaque courriel clair hérité passe sous la clé de
/// sa personne, et son index devient l'index aveugle. Par lots, rejouable ; un compte déjà
/// protégé n'est pas réécrit.
pub struct ProtegerComptes<'a, S: AccountStore, C: Chiffreur, K: CoffreDeCles> {
    pub comptes: &'a AccountProtege<'a, S, C, K>,
    pub lot: u32,
}

impl<'a, S: AccountStore, C: Chiffreur, K: CoffreDeCles> ProtegerComptes<'a, S, C, K> {
    /// Rend le nombre de comptes réécrits.
    pub async fn execute(&self) -> Result<usize, Error> {
        let (mut apres, mut n) = (None::<String>, 0);
        loop {
            let lot = self.comptes.store.lot(apres.as_deref(), self.lot).await?;
            let Some(dernier) = lot.last().map(|c| c.id.clone()) else { break };
            for c in lot {
                if self.comptes.reecrire(c, &mut ClesOuvertes::default()).await? {
                    n += 1;
                }
            }
            apres = Some(dernier);
        }
        Ok(n)
    }
}

/// Après une rotation de la clé maîtresse (ADR-002, point 6.2) : chaque clé de personne est
/// réenveloppée sous la version courante, **par OpenBao** (`rewrap`), sans jamais exister en clair
/// hors du coffre. Par lots, rejouable ; une clé détruite ou renouvelée pendant le passage n'est
/// pas ressuscitée. Le bilan donne la plus ancienne version encore en usage : c'est la valeur que
/// l'opérateur peut ensuite poser en `min_decryption_version` (`coffre-serveur.sh relever-version`).
pub struct ReenvelopperCles<'a, C: Chiffreur, K: CoffreDeCles> {
    pub chiffreur: &'a C,
    pub coffre: &'a K,
    pub lot: u32,
}

/// Bilan d'un réenveloppement.
#[derive(Debug, Default, PartialEq)]
pub struct Reenveloppe {
    pub cles: usize,
    pub reenveloppees: usize,
    /// Versions de la clé maîtresse en usage **après** le passage (aucune : coffre vide, ou
    /// variante sans versions).
    pub version_min: Option<u32>,
    pub version_max: Option<u32>,
}

impl<'a, C: Chiffreur, K: CoffreDeCles> ReenvelopperCles<'a, C, K> {
    pub async fn execute(&self) -> Result<Reenveloppe, Error> {
        let mut bilan = Reenveloppe::default();
        let mut apres: Option<crate::domain::protection::CleId> = None;
        loop {
            let lot = self.coffre.lot(apres.as_ref(), self.lot.max(1)).await.map_err(ProtectionError::from)?;
            let Some((_, derniere)) = lot.last() else { break };
            apres = Some(derniere.id.clone());
            for (personne, cle) in &lot {
                bilan.cles += 1;
                let mut retenue = cle.enveloppee.clone();
                if let Some(nouvelle) = self.chiffreur.reenvelopper(&cle.enveloppee).await.map_err(ProtectionError::from)? {
                    if self.coffre.reenvelopper(personne, &cle.id, &cle.enveloppee, &nouvelle).await.map_err(ProtectionError::from)? {
                        self.chiffreur.oublier(&cle.enveloppee);
                        bilan.reenveloppees += 1;
                        retenue = nouvelle;
                    }
                }
                if let Some(v) = retenue.version_maitresse() {
                    bilan.version_min = Some(bilan.version_min.map_or(v, |m| m.min(v)));
                    bilan.version_max = Some(bilan.version_max.map_or(v, |m| m.max(v)));
                }
            }
        }
        Ok(bilan)
    }
}
