//! Protection des données par personne et **effacement cryptographique** — **Rust pur** (std).
//!
//! Chaque personne a sa clé de données. Un champ personnel est chiffré sous la clé de son
//! propriétaire ; la clé n'est rangée qu'**enveloppée** dans un coffre de clés (base séparée), et
//! seul le service de clés (OpenBao, moteur `transit`) sait la désenvelopper : la clé maîtresse
//! n'en sort jamais. Conséquences, qui sont la raison d'être de ce module :
//!
//! - **une base ou un backend de production volés ne livrent pas les données** : sans le service
//!   de clés, il n'y a que du chiffré et des clés enveloppées ;
//! - **effacer une personne, c'est détruire sa clé** : ses données deviennent illisibles partout,
//!   sauvegardes comprises, sans réécrire les sauvegardes ;
//! - **sur compromission, on révoque** : l'accès de l'application au service de clés est coupé
//!   (tout répond 503, jamais de clair), puis les clés des personnes sont renouvelées et les
//!   anciennes détruites, motif « compromission » au journal.
//!
//! Deux niveaux, pour rétrofiter des applications aux deux standards Foyer :
//!
//! - [`Protection::Clair`] — **anciens standards** : les champs restent en clair, l'effacement est
//!   la suppression des lignes (les sauvegardes, elles, gardent la donnée : risque assumé
//!   d'ADR-044, point 6) ;
//! - [`Protection::ParPersonne`] — **nouveaux standards** (cible Sluis, ADR-018) : chiffrement par
//!   personne, effacement cryptographique, révocation.
//!
//! Le passage de l'un à l'autre se fait **sans arrêt** : une valeur sans en-tête [`ENTETE`] est
//! une valeur claire héritée, lue telle quelle et chiffrée à sa prochaine écriture (ou en masse par
//! la commande d'opérateur). Le niveau est un réglage, jamais un fork du code métier.

use std::collections::HashMap;

use super::chiffrement::{ChiffrementError, Chiffreur, CleDonnees, CleEnveloppee};
use super::RepoError;

/// En-tête d'un champ protégé : `pp1:<identifiant de clé>:<chiffré en base64>`.
pub const ENTETE: &str = "pp1:";

/// Niveau de protection retenu par l'application (réglage, pas de code).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Protection {
    /// Anciens standards Foyer : champs en clair.
    Clair,
    /// Nouveaux standards Foyer : une clé par personne, tenue par le service de clés.
    ParPersonne,
}

impl Protection {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Clair => "clair",
            Self::ParPersonne => "par-personne",
        }
    }
}

/// Identifiant **technique** d'une clé : seul lien entre une donnée chiffrée et sa clé. Il ne dit
/// rien de la personne (le journal d'effacement ne garde que lui).
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CleId(String);

impl CleId {
    /// Un identifiant ne contient que `[0-9a-zA-Z-]` (il voyage dans l'en-tête d'un champ).
    pub fn new(id: String) -> Result<Self, ProtectionError> {
        let valide = !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-');
        if valide { Ok(Self(id)) } else { Err(ProtectionError::Integrite("identifiant de clé invalide".into())) }
    }
    pub fn as_str(&self) -> &str { &self.0 }
}

/// Clé d'une personne telle que le coffre la range : enveloppée, jamais en clair.
#[derive(Clone, Debug, PartialEq)]
pub struct ClePersonne {
    pub id: CleId,
    pub enveloppee: CleEnveloppee,
}

/// Pourquoi une clé est détruite.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Motif {
    /// Droit à l'effacement : la personne part, ses données deviennent illisibles.
    Effacement,
    /// Clé renouvelée après une compromission (ou une rotation) : les données ont été réécrites
    /// sous la nouvelle clé avant la destruction de l'ancienne.
    Compromission,
}

impl Motif {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Effacement => "effacement",
            Self::Compromission => "compromission",
        }
    }
}

/// Entrée du journal des destructions : l'identifiant technique, la date, la fin de rétention du
/// journal et le motif. **Ni personne, ni courriel** : le journal sert à rejouer les destructions
/// après la restauration d'une sauvegarde du coffre, pas à savoir qui était là.
#[derive(Clone, Debug, PartialEq)]
pub struct Destruction {
    pub cle_id: CleId,
    pub detruite_le: String,
    pub fin_retention: String,
    pub motif: Motif,
}

/// Erreurs de protection.
#[derive(Debug, Clone, PartialEq)]
pub enum ProtectionError {
    /// Service de clés ou coffre injoignable, accès révoqué : on refuse (503), jamais de clair.
    Indisponible(String),
    /// Chiffré altéré, clé d'une autre personne, en-tête illisible (500).
    Integrite(String),
}

impl From<ChiffrementError> for ProtectionError {
    fn from(e: ChiffrementError) -> Self {
        match e {
            ChiffrementError::Indisponible(m) => Self::Indisponible(m),
            ChiffrementError::Integrite(m) => Self::Integrite(m),
        }
    }
}

impl From<RepoError> for ProtectionError {
    fn from(e: RepoError) -> Self {
        match e {
            // Le coffre de clés est une base à part : s'il ne répond pas, les données sont
            // indisponibles, pas « en erreur ».
            RepoError::Panne(m) | RepoError::Indisponible(m) => Self::Indisponible(format!("coffre de clés : {m}")),
        }
    }
}

impl From<ProtectionError> for RepoError {
    fn from(e: ProtectionError) -> Self {
        match e {
            ProtectionError::Indisponible(m) => RepoError::Indisponible(m),
            ProtectionError::Integrite(m) => RepoError::Panne(format!("intégrité : {m}")),
        }
    }
}

/// Port du **coffre de clés** : les clés enveloppées des personnes, dans une base séparée de la
/// base de données métier (ADR-019 de Sluis). Chaque opération reçoit la personne : une clé
/// d'autrui est introuvable.
pub trait CoffreDeCles {
    /// La clé active de la personne, s'il y en a une.
    async fn active(&self, personne: &str) -> Result<Option<ClePersonne>, RepoError>;
    /// Une clé précise de la personne (active ou en cours de remplacement).
    async fn trouver(&self, personne: &str, id: &CleId) -> Result<Option<ClePersonne>, RepoError>;
    /// Range `cle` comme clé active **si la personne n'en a pas** ; sinon rend celle qui existe
    /// (deux premières écritures simultanées ne créent jamais deux clés actives).
    async fn creer_active(&self, personne: &str, cle: &ClePersonne, maintenant: &str) -> Result<ClePersonne, RepoError>;
    /// Range `cle` comme nouvelle clé active ; les précédentes restent lisibles jusqu'à leur
    /// destruction (renouvellement).
    async fn remplacer_active(&self, personne: &str, cle: &ClePersonne, maintenant: &str) -> Result<(), RepoError>;
    /// Toutes les clés de la personne, l'active en dernier.
    async fn cles(&self, personne: &str) -> Result<Vec<CleId>, RepoError>;
    /// Détruit la clé et inscrit la destruction au journal, dans la même transaction.
    async fn detruire(&self, personne: &str, destruction: &Destruction) -> Result<(), RepoError>;
    /// Un lot de clés, toutes personnes confondues, par identifiant croissant après `apres`
    /// (réenveloppement après rotation de la clé maîtresse).
    async fn lot(&self, apres: Option<&CleId>, limite: u32) -> Result<Vec<(String, ClePersonne)>, RepoError>;
    /// Remplace l'enveloppe d'une clé (la clé elle-même ne change pas), **seulement** si elle est
    /// encore `ancienne` : une clé détruite ou renouvelée entre-temps n'est pas ressuscitée.
    async fn reenvelopper(&self, personne: &str, id: &CleId, ancienne: &CleEnveloppee, nouvelle: &CleEnveloppee) -> Result<bool, RepoError>;
}

/// Coffre des anciens standards : aucune clé, jamais. Toute lecture d'un champ protégé échoue
/// (`Indisponible`) plutôt que de faire passer une donnée chiffrée pour effacée.
pub struct SansCoffre;

impl CoffreDeCles for SansCoffre {
    async fn active(&self, _: &str) -> Result<Option<ClePersonne>, RepoError> { Ok(None) }
    async fn trouver(&self, _: &str, _: &CleId) -> Result<Option<ClePersonne>, RepoError> { Ok(None) }
    async fn creer_active(&self, _: &str, _: &ClePersonne, _: &str) -> Result<ClePersonne, RepoError> {
        Err(RepoError::Indisponible("aucun coffre de clés en protection claire".into()))
    }
    async fn remplacer_active(&self, _: &str, _: &ClePersonne, _: &str) -> Result<(), RepoError> {
        Err(RepoError::Indisponible("aucun coffre de clés en protection claire".into()))
    }
    async fn cles(&self, _: &str) -> Result<Vec<CleId>, RepoError> { Ok(Vec::new()) }
    async fn detruire(&self, _: &str, _: &Destruction) -> Result<(), RepoError> { Ok(()) }
    async fn lot(&self, _: Option<&CleId>, _: u32) -> Result<Vec<(String, ClePersonne)>, RepoError> { Ok(Vec::new()) }
    async fn reenvelopper(&self, _: &str, _: &CleId, _: &CleEnveloppee, _: &CleEnveloppee) -> Result<bool, RepoError> { Ok(false) }
}

/// Forme stockée d'un champ personnel.
#[derive(Debug, PartialEq)]
pub enum ChampStocke<'s> {
    /// Valeur claire (anciens standards, ou héritée d'avant la protection).
    Clair(&'s str),
    /// Valeur chiffrée sous la clé `CleId`.
    Chiffre(CleId, Vec<u8>),
}

impl<'s> ChampStocke<'s> {
    pub fn lire(stocke: &'s str) -> Result<Self, ProtectionError> {
        let Some(reste) = stocke.strip_prefix(ENTETE) else { return Ok(Self::Clair(stocke)) };
        let (id, b64) = reste.split_once(':').ok_or_else(|| ProtectionError::Integrite("en-tête de champ illisible".into()))?;
        Ok(Self::Chiffre(CleId::new(id.to_string())?, base64::decoder(b64)?))
    }
}

pub fn ecrire_chiffre(id: &CleId, chiffre: &[u8]) -> String {
    format!("{ENTETE}{}:{}", id.as_str(), base64::encoder(chiffre))
}

/// Clés désenveloppées pendant **une** opération (une liste de 50 todos d'une même personne ne
/// coûte qu'un appel au service de clés). Effacées à la fin de l'opération ; jamais partagées
/// entre requêtes ici (le cache long, s'il est voulu, est un réglage de l'adaptateur OpenBao).
#[derive(Default)]
pub struct ClesOuvertes {
    cles: HashMap<CleId, Option<CleDonnees>>,
}

/// Service de domaine : protège et dévoile les champs d'une personne selon le niveau retenu.
pub struct Protecteur<'a, C: Chiffreur, K: CoffreDeCles> {
    pub niveau: Protection,
    pub chiffreur: &'a C,
    pub coffre: &'a K,
    pub ids: &'a (dyn super::IdGenerator + Sync),
    pub clock: &'a (dyn super::Clock + Sync),
}

impl<'a, C: Chiffreur, K: CoffreDeCles> Protecteur<'a, C, K> {
    /// La clé active de la personne, créée à sa première donnée protégée.
    async fn cle_active(&self, personne: &str, ouvertes: &mut ClesOuvertes) -> Result<(CleId, CleDonnees), ProtectionError> {
        if let Some(cle) = self.coffre.active(personne).await? {
            let donnees = self.ouvrir(personne, &cle.id, ouvertes).await?.ok_or_else(|| {
                ProtectionError::Integrite("clé active introuvable".into())
            })?;
            return Ok((cle.id, donnees));
        }
        let (donnees, enveloppee) = self.chiffreur.nouvelle_cle().await?;
        let candidate = ClePersonne { id: CleId::new(self.ids.uuid())?, enveloppee };
        let retenue = self.coffre.creer_active(personne, &candidate, &self.clock.now()).await?;
        if retenue.id == candidate.id {
            ouvertes.cles.insert(retenue.id.clone(), Some(donnees.clone()));
            Ok((retenue.id, donnees))
        } else {
            // Une écriture concurrente a créé la clé la première : on prend la sienne.
            let donnees = self.chiffreur.desenvelopper(&retenue.enveloppee).await?;
            Ok((retenue.id, donnees))
        }
    }

    /// Désenveloppe une clé de la personne ; `None` si elle a été détruite.
    async fn ouvrir(&self, personne: &str, id: &CleId, ouvertes: &mut ClesOuvertes) -> Result<Option<CleDonnees>, ProtectionError> {
        if let Some(deja) = ouvertes.cles.get(id) {
            return Ok(deja.clone());
        }
        let cle = match self.coffre.trouver(personne, id).await? {
            Some(cle) => Some(self.chiffreur.desenvelopper(&cle.enveloppee).await?),
            None => None,
        };
        ouvertes.cles.insert(id.clone(), cle.clone());
        Ok(cle)
    }

    /// Forme à stocker d'un champ de `personne`.
    pub async fn proteger(&self, personne: &str, contexte: &str, clair: &str, ouvertes: &mut ClesOuvertes) -> Result<String, ProtectionError> {
        match self.niveau {
            Protection::Clair => Ok(clair.to_string()),
            Protection::ParPersonne => {
                let (id, cle) = self.cle_active(personne, ouvertes).await?;
                Ok(ecrire_chiffre(&id, &self.chiffreur.chiffrer_champ(&cle, contexte, clair)?))
            }
        }
    }

    /// Valeur claire d'un champ stocké de `personne` ; `None` si sa clé a été détruite (la donnée
    /// n'existe plus). Une valeur claire héritée est rendue telle quelle.
    pub async fn devoiler(&self, personne: &str, contexte: &str, stocke: &str, ouvertes: &mut ClesOuvertes) -> Result<Option<String>, ProtectionError> {
        match ChampStocke::lire(stocke)? {
            ChampStocke::Clair(clair) => Ok(Some(clair.to_string())),
            ChampStocke::Chiffre(_, _) if self.niveau == Protection::Clair => Err(ProtectionError::Indisponible(
                "donnée protégée par personne alors que la protection est désactivée".into(),
            )),
            ChampStocke::Chiffre(id, chiffre) => match self.ouvrir(personne, &id, ouvertes).await? {
                Some(cle) => Ok(Some(self.chiffreur.dechiffrer_champ(&cle, contexte, &chiffre)?)),
                None => Ok(None),
            },
        }
    }

    /// Faut-il réécrire ce champ ? Oui s'il est clair alors que la protection est active, ou
    /// chiffré sous une autre clé que l'active (renouvellement en cours).
    pub fn a_reecrire(&self, stocke: &str, active: Option<&CleId>) -> bool {
        match (self.niveau, ChampStocke::lire(stocke)) {
            (Protection::Clair, _) => false,
            (Protection::ParPersonne, Ok(ChampStocke::Clair(_))) => true,
            (Protection::ParPersonne, Ok(ChampStocke::Chiffre(id, _))) => Some(&id) != active,
            (Protection::ParPersonne, Err(_)) => false,
        }
    }

    /// Ouvre une nouvelle clé active pour la personne (renouvellement après compromission) ;
    /// rend les clés à détruire une fois les données réécrites.
    pub async fn renouveler(&self, personne: &str, ouvertes: &mut ClesOuvertes) -> Result<(CleId, Vec<CleId>), ProtectionError> {
        let anciennes = self.coffre.cles(personne).await?;
        let (donnees, enveloppee) = self.chiffreur.nouvelle_cle().await?;
        let nouvelle = ClePersonne { id: CleId::new(self.ids.uuid())?, enveloppee };
        self.coffre.remplacer_active(personne, &nouvelle, &self.clock.now()).await?;
        ouvertes.cles.insert(nouvelle.id.clone(), Some(donnees));
        Ok((nouvelle.id, anciennes))
    }

    /// Détruit une clé de la personne : le cache l'oublie **d'abord**, puis le coffre la
    /// supprime et inscrit la destruction au journal (gardé `retention_s` secondes).
    pub async fn detruire(&self, personne: &str, cle_id: CleId, motif: Motif, retention_s: i64) -> Result<(), ProtectionError> {
        if let Some(cle) = self.coffre.trouver(personne, &cle_id).await? {
            self.chiffreur.oublier(&cle.enveloppee);
        }
        let d = Destruction { cle_id, detruite_le: self.clock.now(), fin_retention: self.clock.dans(retention_s), motif };
        Ok(self.coffre.detruire(personne, &d).await?)
    }

    /// Clé de recherche d'une valeur (courriel) : la valeur elle-même aux anciens standards, son
    /// index aveugle aux nouveaux. Un service de clés sans clé d'index est un refus, jamais un
    /// repli sur le clair.
    pub async fn indexer(&self, contexte: &str, valeur: &str) -> Result<String, ProtectionError> {
        match self.niveau {
            Protection::Clair => Ok(valeur.to_string()),
            Protection::ParPersonne => self.chiffreur.indexer(contexte, valeur).await?.ok_or_else(|| {
                ProtectionError::Indisponible("index aveugle exigé, mais le service de clés n'en calcule pas".into())
            }),
        }
    }

    /// Détruit toutes les clés de la personne ; rend leur nombre.
    pub async fn detruire_tout(&self, personne: &str, motif: Motif, retention_s: i64) -> Result<usize, ProtectionError> {
        let cles = self.coffre.cles(personne).await?;
        let n = cles.len();
        for cle_id in cles {
            self.detruire(personne, cle_id, motif, retention_s).await?;
        }
        Ok(n)
    }
}

/// Base64 standard (RFC 4648, avec bourrage), en std : le domaine n'a aucune dépendance.
pub mod base64 {
    use super::ProtectionError;

    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    pub fn encoder(octets: &[u8]) -> String {
        let mut sortie = String::with_capacity(octets.len().div_ceil(3) * 4);
        for bloc in octets.chunks(3) {
            let n = (bloc[0] as u32) << 16 | (*bloc.get(1).unwrap_or(&0) as u32) << 8 | *bloc.get(2).unwrap_or(&0) as u32;
            for i in 0..4 {
                if i <= bloc.len() {
                    sortie.push(ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char);
                } else {
                    sortie.push('=');
                }
            }
        }
        sortie
    }

    pub fn decoder(texte: &str) -> Result<Vec<u8>, ProtectionError> {
        let invalide = || ProtectionError::Integrite("base64 invalide".into());
        let octets = texte.as_bytes();
        if octets.len() % 4 != 0 {
            return Err(invalide());
        }
        let mut sortie = Vec::with_capacity(octets.len() / 4 * 3);
        for (k, bloc) in octets.chunks(4).enumerate() {
            let dernier = k == octets.len() / 4 - 1;
            let bourrage = bloc.iter().rev().take_while(|&&c| c == b'=').count();
            if bourrage > 2 || (bourrage > 0 && !dernier) {
                return Err(invalide());
            }
            let mut n = 0u32;
            for &c in &bloc[..4 - bourrage] {
                let v = ALPHABET.iter().position(|&a| a == c).ok_or_else(invalide)? as u32;
                n = n << 6 | v;
            }
            n <<= 6 * bourrage as u32;
            let utiles = 3 - bourrage;
            for i in 0..utiles {
                sortie.push((n >> (16 - 8 * i) & 0xff) as u8);
            }
        }
        Ok(sortie)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test] // @happy — base64 conforme à la RFC 4648 (vecteurs de test, §10)
    fn base64_vecteurs_rfc() {
        for (clair, b64) in [("", ""), ("f", "Zg=="), ("fo", "Zm8="), ("foo", "Zm9v"), ("foobar", "Zm9vYmFy")] {
            assert_eq!(base64::encoder(clair.as_bytes()), b64);
            assert_eq!(base64::decoder(b64).unwrap(), clair.as_bytes());
        }
    }

    #[test] // @negative
    fn base64_refuse_le_malforme() {
        for b in ["Zg=", "Z===", "Zg==Zm8=", "Zm9*"] {
            assert!(base64::decoder(b).is_err(), "{b}");
        }
    }

    #[test] // @edge — une valeur sans en-tête est une valeur claire héritée
    fn champ_clair_herite() {
        assert_eq!(ChampStocke::lire("acheter du pain").unwrap(), ChampStocke::Clair("acheter du pain"));
    }

    #[test] // @happy
    fn champ_chiffre_aller_retour() {
        let id = CleId::new("c-1".into()).unwrap();
        let s = ecrire_chiffre(&id, &[1, 2, 3, 250]);
        assert!(s.starts_with("pp1:c-1:"));
        assert_eq!(ChampStocke::lire(&s).unwrap(), ChampStocke::Chiffre(id, vec![1, 2, 3, 250]));
    }

    #[test] // @security — un en-tête forgé ne passe pas pour du clair
    fn entete_force_refuse() {
        assert!(ChampStocke::lire("pp1:sans-separateur").is_err());
        assert!(ChampStocke::lire("pp1:c/1:AAAA").is_err());
    }
}
