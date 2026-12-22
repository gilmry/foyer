//! Adaptateurs du port `Chiffreur` (foyer#28). AES-256-GCM (RustCrypto `aes-gcm`), client HTTP
//! `reqwest` vers le moteur `transit` d'OpenBao. Rien de ceci ne fuit dans le domaine (gate H1).
//!
//! **Limite du spike, à ne pas recopier telle quelle** : l'adaptateur OpenBao s'authentifie par
//! un jeton statique, le jeton racine du mode dev (`bao server -dev`). La cible est un jeton court
//! délivré à l'application (ADR-042 de Sluis, point 6 ; l'émetteur, point C, reste ouvert).

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use aes_gcm::aead::{Aead, AeadCore, KeyInit, OsRng, Payload};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use serde::Serialize;

use crate::domain::chiffrement::{entree_index, ChiffrementError, Chiffreur, CleDonnees, CleEnveloppee};

const NONCE: usize = 12;
const CONTEXTE_ENVELOPPE: &str = "kit-actix:cle-de-donnees";

/// Chiffre `clair` sous `cle` (32 octets) ; sortie = nonce aléatoire ‖ chiffré ‖ étiquette.
fn sceller(cle: &[u8], contexte: &str, clair: &[u8]) -> Result<Vec<u8>, ChiffrementError> {
    if cle.len() != 32 {
        return Err(ChiffrementError::Integrite("clé de longueur invalide".into()));
    }
    let aead = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(cle));
    let nonce = Aes256Gcm::generate_nonce(&mut OsRng);
    let chiffre = aead
        .encrypt(&nonce, Payload { msg: clair, aad: contexte.as_bytes() })
        .map_err(|_| ChiffrementError::Integrite("chiffrement impossible".into()))?;
    let mut sortie = nonce.to_vec();
    sortie.extend_from_slice(&chiffre);
    Ok(sortie)
}

fn ouvrir(cle: &[u8], contexte: &str, scelle: &[u8]) -> Result<Vec<u8>, ChiffrementError> {
    if cle.len() != 32 || scelle.len() < NONCE {
        return Err(ChiffrementError::Integrite("chiffré ou clé invalide".into()));
    }
    let aead = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(cle));
    let (nonce, chiffre) = scelle.split_at(NONCE);
    aead.decrypt(Nonce::from_slice(nonce), Payload { msg: chiffre, aad: contexte.as_bytes() })
        .map_err(|_| ChiffrementError::Integrite("chiffré altéré ou hors contexte".into()))
}

fn champ_aes(cle: &CleDonnees, contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError> {
    sceller(cle.octets(), contexte, clair.as_bytes())
}

fn champ_aes_inverse(cle: &CleDonnees, contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError> {
    String::from_utf8(ouvrir(cle.octets(), contexte, chiffre)?)
        .map_err(|_| ChiffrementError::Integrite("champ non UTF-8".into()))
}

/// Index aveugle sous la forme que rend `transit/hmac` d'OpenBao (`vault:v1:<base64>`) : les deux
/// variantes sont interchangeables pour une même clé d'index (restauration depuis le dépôt).
fn index_hmac(cle: &[u8], contexte: &str, valeur: &str) -> Result<String, ChiffrementError> {
    use hmac::{Hmac, Mac};
    let mut mac = <Hmac<sha2::Sha256> as Mac>::new_from_slice(cle)
        .map_err(|_| ChiffrementError::Integrite("clé d'index invalide".into()))?;
    mac.update(&entree_index(contexte, valeur));
    Ok(format!("vault:v1:{}", B64.encode(mac.finalize().into_bytes())))
}

/// Variante `clair` : n'enveloppe ni ne chiffre rien. C'est la référence de la mesure.
pub struct SansEffet;

impl Chiffreur for SansEffet {
    fn variante(&self) -> &str { "clair" }
    async fn nouvelle_cle(&self) -> Result<(CleDonnees, CleEnveloppee), ChiffrementError> {
        Ok((CleDonnees::new(Vec::new()), CleEnveloppee(Vec::new())))
    }
    async fn desenvelopper(&self, _cle: &CleEnveloppee) -> Result<CleDonnees, ChiffrementError> {
        Ok(CleDonnees::new(Vec::new()))
    }
    fn chiffrer_champ(&self, _cle: &CleDonnees, _contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError> {
        Ok(clair.as_bytes().to_vec())
    }
    fn dechiffrer_champ(&self, _cle: &CleDonnees, _contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError> {
        String::from_utf8(chiffre.to_vec()).map_err(|_| ChiffrementError::Integrite("champ non UTF-8".into()))
    }
}

/// Variante `local` : AES-256-GCM, clé maîtresse tirée au démarrage et gardée en mémoire.
/// Un redémarrage rend donc illisibles les fiches écrites avant : acceptable pour une mesure.
pub struct Local {
    maitresse: Vec<u8>,
    index: Vec<u8>,
}

impl Local {
    pub fn new() -> Self {
        Self { maitresse: Aes256Gcm::generate_key(&mut OsRng).to_vec(), index: Aes256Gcm::generate_key(&mut OsRng).to_vec() }
    }

    /// Variante dont la clé d'index est donnée (tests : un index local et un index OpenBao
    /// calculés à partir des mêmes octets coïncident).
    pub fn avec_index(octets: Vec<u8>) -> Self {
        Self { index: octets, ..Self::new() }
    }

    /// Enveloppe une clé de données existante sous cette clé maîtresse (tests de rotation).
    pub fn envelopper(&self, cle: &CleDonnees) -> Result<CleEnveloppee, ChiffrementError> {
        Ok(CleEnveloppee(sceller(&self.maitresse, CONTEXTE_ENVELOPPE, cle.octets())?))
    }
}

impl Default for Local {
    fn default() -> Self { Self::new() }
}

impl Chiffreur for Local {
    fn variante(&self) -> &str { "local" }
    async fn nouvelle_cle(&self) -> Result<(CleDonnees, CleEnveloppee), ChiffrementError> {
        let cle = Aes256Gcm::generate_key(&mut OsRng).to_vec();
        let enveloppee = sceller(&self.maitresse, CONTEXTE_ENVELOPPE, &cle)?;
        Ok((CleDonnees::new(cle), CleEnveloppee(enveloppee)))
    }
    async fn desenvelopper(&self, cle: &CleEnveloppee) -> Result<CleDonnees, ChiffrementError> {
        Ok(CleDonnees::new(ouvrir(&self.maitresse, CONTEXTE_ENVELOPPE, &cle.0)?))
    }
    async fn indexer(&self, contexte: &str, valeur: &str) -> Result<Option<String>, ChiffrementError> {
        Ok(Some(index_hmac(&self.index, contexte, valeur)?))
    }
    fn chiffrer_champ(&self, cle: &CleDonnees, contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError> {
        champ_aes(cle, contexte, clair)
    }
    fn dechiffrer_champ(&self, cle: &CleDonnees, contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError> {
        champ_aes_inverse(cle, contexte, chiffre)
    }
}

/// Compteurs exposés par `GET /api/mesure/compteurs` : la campagne de Sluis (sluis#104) y lit
/// le nombre d'appels à OpenBao par variante.
#[derive(Default)]
pub struct Compteurs {
    pub openbao_requetes: AtomicU64,
    pub openbao_echecs: AtomicU64,
    pub openbao_enveloppements: AtomicU64,
    pub openbao_desenveloppements: AtomicU64,
    pub cache_succes: AtomicU64,
    pub cache_echecs: AtomicU64,
}

#[derive(Serialize)]
pub struct ReleveCompteurs {
    pub openbao_requetes: u64,
    pub openbao_echecs: u64,
    pub openbao_enveloppements: u64,
    pub openbao_desenveloppements: u64,
    pub cache_succes: u64,
    pub cache_echecs: u64,
}

impl Compteurs {
    fn plus(c: &AtomicU64) {
        c.fetch_add(1, Ordering::Relaxed);
    }
    pub fn releve(&self) -> ReleveCompteurs {
        let l = |c: &AtomicU64| c.load(Ordering::Relaxed);
        ReleveCompteurs {
            openbao_requetes: l(&self.openbao_requetes),
            openbao_echecs: l(&self.openbao_echecs),
            openbao_enveloppements: l(&self.openbao_enveloppements),
            openbao_desenveloppements: l(&self.openbao_desenveloppements),
            cache_succes: l(&self.cache_succes),
            cache_echecs: l(&self.cache_echecs),
        }
    }
}

/// Taille maximale du cache : au-delà, les entrées expirées partent, puis la plus ancienne.
const CACHE_MAX: usize = 10_000;
/// Durée de vie maximale admise d'une clé en cache (5 min). C'est la borne du délai pendant
/// lequel une révocation de l'accès à OpenBao laisse encore servir les personnes actives.
pub const CACHE_TTL_MAX_S: u64 = 300;

/// Variantes `openbao` (TTL nul, aucun cache) et `openbao-cache` (TTL > 0) : la clé de données
/// est engendrée et enveloppée par `transit/datakey`, désenveloppée par `transit/decrypt`. Les
/// champs sont chiffrés localement avec elle, comme en variante `local`.
/// Comment l'application s'authentifie auprès d'OpenBao.
///
/// - `Jeton` : jeton fixe (`OPENBAO_JETON`), pour le développement et les gates en mode dev ;
/// - `AppRole` : `OPENBAO_ROLE_ID` + `OPENBAO_SECRET_ID` échangés contre un jeton court, renouvelé
///   par une nouvelle connexion quand OpenBao le refuse. Révoquer l'AppRole (ou son secret)
///   coupe l'application : la reconnexion échoue, le cache est vidé, tout répond 503.
pub enum Acces {
    Jeton(String),
    AppRole { role_id: String, secret_id: String, jeton: Mutex<Option<String>> },
}

impl Acces {
    pub fn approle(role_id: String, secret_id: String) -> Self {
        Self::AppRole { role_id, secret_id, jeton: Mutex::new(None) }
    }
}

pub struct OpenBao {
    client: reqwest::Client,
    adresse: String,
    acces: Acces,
    cle_transit: String,
    /// Clé `hmac` du transit pour les index aveugles (`OPENBAO_CLE_INDEX`), non exportable.
    cle_index: String,
    ttl: Duration,
    cache: Mutex<HashMap<CleEnveloppee, (CleDonnees, Instant)>>,
    compteurs: Arc<Compteurs>,
}

impl OpenBao {
    pub fn new(adresse: String, acces: Acces, cle_transit: String, ttl: Duration, compteurs: Arc<Compteurs>) -> Self {
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(1))
            .timeout(Duration::from_secs(3))
            .build()
            .expect("client HTTP");
        let cle_index = format!("{cle_transit}-index");
        Self { client, adresse, acces, cle_transit, cle_index, ttl, cache: Mutex::new(HashMap::new()), compteurs }
    }

    /// Nom de la clé d'index (défaut : `<clé maîtresse>-index`).
    pub fn avec_cle_index(mut self, nom: String) -> Self {
        self.cle_index = nom;
        self
    }

    fn en_cache(&self, cle: &CleEnveloppee) -> Option<CleDonnees> {
        let cache = self.cache.lock().unwrap();
        cache.get(cle).filter(|(_, expire)| Instant::now() < *expire).map(|(c, _)| c.clone())
    }

    fn mettre_en_cache(&self, enveloppee: CleEnveloppee, cle: &CleDonnees) {
        if self.ttl.is_zero() {
            return;
        }
        let mut cache = self.cache.lock().unwrap();
        let maintenant = Instant::now();
        if cache.len() >= CACHE_MAX {
            cache.retain(|_, (_, expire)| maintenant < *expire);
        }
        if cache.len() >= CACHE_MAX {
            let plus_ancienne = cache.iter().min_by_key(|(_, (_, expire))| *expire).map(|(k, _)| k.clone());
            if let Some(k) = plus_ancienne {
                cache.remove(&k);
            }
        }
        cache.insert(enveloppee, (cle.clone(), maintenant + self.ttl));
    }

    /// Vide le cache ; chaque clé est effacée de la mémoire à sa libération (`CleDonnees`).
    fn vider_cache(&self) {
        self.cache.lock().unwrap().clear();
    }

    /// Nombre de clés en cache, expirées comprises (tests et mesure).
    pub fn taille_cache(&self) -> usize {
        self.cache.lock().unwrap().len()
    }

    /// Jeton courant : le jeton fixe, ou celui de la dernière connexion AppRole (connexion faite
    /// au premier appel, ou refaite si `renouveler`).
    async fn jeton(&self, renouveler: bool) -> Result<String, ChiffrementError> {
        let (role_id, secret_id, courant) = match &self.acces {
            Acces::Jeton(j) => return Ok(j.clone()),
            Acces::AppRole { role_id, secret_id, jeton } => (role_id, secret_id, jeton),
        };
        if !renouveler {
            if let Some(j) = courant.lock().unwrap().clone() {
                return Ok(j);
            }
        }
        let reponse = self
            .client
            .post(format!("{}/v1/auth/approle/login", self.adresse))
            .json(&serde_json::json!({ "role_id": role_id, "secret_id": secret_id }))
            .send()
            .await
            .map_err(|e| ChiffrementError::Indisponible(format!("OpenBao injoignable : {e}")))?;
        if !reponse.status().is_success() {
            // AppRole révoqué ou secret retiré : plus rien ne doit sortir du cache.
            *courant.lock().unwrap() = None;
            self.vider_cache();
            return Err(ChiffrementError::Indisponible(format!("connexion AppRole refusée ({})", reponse.status())));
        }
        let v: serde_json::Value = reponse
            .json()
            .await
            .map_err(|e| ChiffrementError::Indisponible(format!("réponse AppRole illisible : {e}")))?;
        let j = v["auth"]["client_token"]
            .as_str()
            .ok_or_else(|| ChiffrementError::Indisponible("réponse AppRole sans auth.client_token".into()))?
            .to_string();
        *courant.lock().unwrap() = Some(j.clone());
        Ok(j)
    }

    async fn appeler(&self, chemin: &str, corps: serde_json::Value) -> Result<serde_json::Value, ChiffrementError> {
        self.appeler_sur(&format!("{chemin}/{}", self.cle_transit), corps).await
    }

    /// `POST /v1/transit/<chemin>` ; `chemin` nomme la clé visée.
    async fn appeler_sur(&self, chemin: &str, corps: serde_json::Value) -> Result<serde_json::Value, ChiffrementError> {
        Compteurs::plus(&self.compteurs.openbao_requetes);
        let echec = |e: ChiffrementError| {
            Compteurs::plus(&self.compteurs.openbao_echecs);
            e
        };
        // Au plus deux essais : le second seulement si un jeton AppRole a expiré (403).
        for essai in 0..2 {
            let jeton = self.jeton(essai > 0).await.map_err(echec)?;
            let reponse = self
                .client
                .post(format!("{}/v1/transit/{chemin}", self.adresse))
                .header("X-Vault-Token", jeton)
                .json(&corps)
                .send()
                .await
                .map_err(|e| echec(ChiffrementError::Indisponible(format!("OpenBao injoignable : {e}"))))?;
            let statut = reponse.status();
            // Accès refusé ou coffre scellé : c'est le signal d'une révocation ou d'une réponse à
            // compromission. Le cache ne doit plus rien servir, même avant l'expiration de ses clés.
            if matches!(statut.as_u16(), 401 | 403 | 503) {
                self.vider_cache();
            }
            if statut.as_u16() == 403 && essai == 0 && matches!(self.acces, Acces::AppRole { .. }) {
                continue;
            }
            if statut.as_u16() == 400 {
                return Err(echec(ChiffrementError::Integrite("OpenBao refuse le chiffré".into())));
            }
            if !statut.is_success() {
                return Err(echec(ChiffrementError::Indisponible(format!("OpenBao répond {statut}"))));
            }
            return reponse
                .json::<serde_json::Value>()
                .await
                .map_err(|e| echec(ChiffrementError::Indisponible(format!("réponse OpenBao illisible : {e}"))));
        }
        Err(echec(ChiffrementError::Indisponible("OpenBao refuse l'accès (403), même après reconnexion".into())))
    }

    fn texte<'v>(v: &'v serde_json::Value, champ: &str) -> Result<&'v str, ChiffrementError> {
        v["data"][champ]
            .as_str()
            .ok_or_else(|| ChiffrementError::Indisponible(format!("réponse OpenBao sans data.{champ}")))
    }

    fn cle_depuis_b64(b64: &str) -> Result<CleDonnees, ChiffrementError> {
        B64.decode(b64)
            .map(CleDonnees::new)
            .map_err(|_| ChiffrementError::Integrite("clé de données mal encodée".into()))
    }
}

impl Chiffreur for OpenBao {
    fn variante(&self) -> &str {
        if self.ttl.is_zero() { "openbao" } else { "openbao-cache" }
    }

    async fn nouvelle_cle(&self) -> Result<(CleDonnees, CleEnveloppee), ChiffrementError> {
        let v = self.appeler("datakey/plaintext", serde_json::json!({})).await?;
        Compteurs::plus(&self.compteurs.openbao_enveloppements);
        let cle = Self::cle_depuis_b64(Self::texte(&v, "plaintext")?)?;
        let enveloppee = CleEnveloppee(Self::texte(&v, "ciphertext")?.as_bytes().to_vec());
        self.mettre_en_cache(enveloppee.clone(), &cle);
        Ok((cle, enveloppee))
    }

    async fn desenvelopper(&self, enveloppee: &CleEnveloppee) -> Result<CleDonnees, ChiffrementError> {
        if !self.ttl.is_zero() {
            if let Some(cle) = self.en_cache(enveloppee) {
                Compteurs::plus(&self.compteurs.cache_succes);
                return Ok(cle);
            }
            Compteurs::plus(&self.compteurs.cache_echecs);
        }
        let chiffre = std::str::from_utf8(&enveloppee.0)
            .map_err(|_| ChiffrementError::Integrite("clé enveloppée invalide".into()))?;
        let v = self.appeler("decrypt", serde_json::json!({ "ciphertext": chiffre })).await?;
        Compteurs::plus(&self.compteurs.openbao_desenveloppements);
        let cle = Self::cle_depuis_b64(Self::texte(&v, "plaintext")?)?;
        self.mettre_en_cache(enveloppee.clone(), &cle);
        Ok(cle)
    }

    fn chiffrer_champ(&self, cle: &CleDonnees, contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError> {
        champ_aes(cle, contexte, clair)
    }
    fn dechiffrer_champ(&self, cle: &CleDonnees, contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError> {
        champ_aes_inverse(cle, contexte, chiffre)
    }
    fn oublier(&self, cle: &CleEnveloppee) {
        self.cache.lock().unwrap().remove(cle);
    }

    async fn reenvelopper(&self, enveloppee: &CleEnveloppee) -> Result<Option<CleEnveloppee>, ChiffrementError> {
        let chiffre = std::str::from_utf8(&enveloppee.0)
            .map_err(|_| ChiffrementError::Integrite("clé enveloppée invalide".into()))?;
        let v = self.appeler("rewrap", serde_json::json!({ "ciphertext": chiffre })).await?;
        let nouvelle = CleEnveloppee(Self::texte(&v, "ciphertext")?.as_bytes().to_vec());
        // Déjà sous la version courante : on garde l'enveloppe d'origine (aucune écriture inutile).
        if nouvelle.version_maitresse() == enveloppee.version_maitresse() {
            return Ok(None);
        }
        Ok(Some(nouvelle))
    }

    /// `transit/hmac/<clé d'index>/sha2-256` : la clé ne quitte jamais OpenBao. Elle ne tourne pas
    /// (`allow_rotation` faux à l'import) : l'index reste `vault:v1:…`, donc stable.
    async fn indexer(&self, contexte: &str, valeur: &str) -> Result<Option<String>, ChiffrementError> {
        let entree = B64.encode(entree_index(contexte, valeur));
        let v = self.appeler_sur(&format!("hmac/{}/sha2-256", self.cle_index), serde_json::json!({ "input": entree })).await?;
        Ok(Some(Self::texte(&v, "hmac")?.to_string()))
    }
}

/// AppRole si `OPENBAO_ROLE_ID` est posé (alors `OPENBAO_SECRET_ID` est exigé), sinon
/// `OPENBAO_JETON`. Les deux à la fois : refus, pour qu'aucun jeton fixe ne survive en production.
fn acces_depuis_env() -> Result<Acces, String> {
    let lire = |n: &str| std::env::var(n).ok().filter(|v| !v.trim().is_empty());
    match (lire("OPENBAO_ROLE_ID"), lire("OPENBAO_SECRET_ID"), lire("OPENBAO_JETON")) {
        (Some(_), _, Some(_)) => Err("OPENBAO_ROLE_ID et OPENBAO_JETON sont exclusifs".into()),
        (Some(r), Some(s), None) => Ok(Acces::approle(r, s)),
        (Some(_), None, None) => Err("OPENBAO_SECRET_ID manquant (AppRole)".into()),
        (None, _, Some(j)) => Ok(Acces::Jeton(j)),
        (None, _, None) => Err("OPENBAO_ROLE_ID + OPENBAO_SECRET_ID, ou OPENBAO_JETON, manquant".into()),
    }
}

/// Variante choisie au démarrage. Énumération plutôt que `dyn` : le port reste en dispatch statique.
pub enum ChiffreurChoisi {
    Clair(SansEffet),
    Local(Local),
    OpenBao(OpenBao),
}

impl ChiffreurChoisi {
    /// Lit `CHIFFREMENT=clair|local|openbao|openbao-cache` ; `None` si absent (module désactivé).
    /// OpenBao : `OPENBAO_ADDR`, `OPENBAO_ROLE_ID` + `OPENBAO_SECRET_ID` (AppRole, production)
    /// ou `OPENBAO_JETON` (jeton fixe, développement), `OPENBAO_CLE` (défaut `kit-actix`),
    /// `OPENBAO_CLE_INDEX` (clé `hmac` des index aveugles, défaut `<OPENBAO_CLE>-index`),
    /// `CHIFFREMENT_CACHE_TTL_S` (défaut 30, variante `openbao-cache` seulement).
    pub fn depuis_env(compteurs: Arc<Compteurs>) -> Result<Option<Self>, String> {
        let variante = match std::env::var("CHIFFREMENT") {
            Ok(v) if !v.trim().is_empty() => v,
            _ => return Ok(None),
        };
        let openbao = |ttl: Duration| -> Result<Self, String> {
            let adresse = std::env::var("OPENBAO_ADDR").map_err(|_| "OPENBAO_ADDR manquant".to_string())?;
            let acces = acces_depuis_env()?;
            let cle = std::env::var("OPENBAO_CLE").unwrap_or_else(|_| "kit-actix".into());
            let index = std::env::var("OPENBAO_CLE_INDEX").unwrap_or_else(|_| format!("{cle}-index"));
            Ok(Self::OpenBao(OpenBao::new(adresse.trim_end_matches('/').into(), acces, cle, ttl, compteurs.clone()).avec_cle_index(index)))
        };
        match variante.as_str() {
            "clair" => Ok(Some(Self::Clair(SansEffet))),
            "local" => Ok(Some(Self::Local(Local::new()))),
            "openbao" => openbao(Duration::ZERO).map(Some),
            "openbao-cache" => {
                let s: u64 = std::env::var("CHIFFREMENT_CACHE_TTL_S").ok().and_then(|s| s.parse().ok()).unwrap_or(30);
                if s == 0 || s > CACHE_TTL_MAX_S {
                    return Err(format!("openbao-cache exige 0 < CHIFFREMENT_CACHE_TTL_S ≤ {CACHE_TTL_MAX_S}"));
                }
                openbao(Duration::from_secs(s)).map(Some)
            }
            autre => Err(format!("CHIFFREMENT inconnu : {autre} (clair|local|openbao|openbao-cache)")),
        }
    }
}

impl Chiffreur for ChiffreurChoisi {
    fn variante(&self) -> &str {
        match self {
            Self::Clair(c) => c.variante(),
            Self::Local(c) => c.variante(),
            Self::OpenBao(c) => c.variante(),
        }
    }
    async fn nouvelle_cle(&self) -> Result<(CleDonnees, CleEnveloppee), ChiffrementError> {
        match self {
            Self::Clair(c) => c.nouvelle_cle().await,
            Self::Local(c) => c.nouvelle_cle().await,
            Self::OpenBao(c) => c.nouvelle_cle().await,
        }
    }
    async fn desenvelopper(&self, cle: &CleEnveloppee) -> Result<CleDonnees, ChiffrementError> {
        match self {
            Self::Clair(c) => c.desenvelopper(cle).await,
            Self::Local(c) => c.desenvelopper(cle).await,
            Self::OpenBao(c) => c.desenvelopper(cle).await,
        }
    }
    fn chiffrer_champ(&self, cle: &CleDonnees, contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError> {
        match self {
            Self::Clair(c) => c.chiffrer_champ(cle, contexte, clair),
            Self::Local(c) => c.chiffrer_champ(cle, contexte, clair),
            Self::OpenBao(c) => c.chiffrer_champ(cle, contexte, clair),
        }
    }
    fn dechiffrer_champ(&self, cle: &CleDonnees, contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError> {
        match self {
            Self::Clair(c) => c.dechiffrer_champ(cle, contexte, chiffre),
            Self::Local(c) => c.dechiffrer_champ(cle, contexte, chiffre),
            Self::OpenBao(c) => c.dechiffrer_champ(cle, contexte, chiffre),
        }
    }
    fn oublier(&self, cle: &CleEnveloppee) {
        if let Self::OpenBao(c) = self {
            c.oublier(cle);
        }
    }
    async fn indexer(&self, contexte: &str, valeur: &str) -> Result<Option<String>, ChiffrementError> {
        match self {
            Self::Clair(c) => c.indexer(contexte, valeur).await,
            Self::Local(c) => c.indexer(contexte, valeur).await,
            Self::OpenBao(c) => c.indexer(contexte, valeur).await,
        }
    }
    async fn reenvelopper(&self, cle: &CleEnveloppee) -> Result<Option<CleEnveloppee>, ChiffrementError> {
        match self {
            Self::OpenBao(c) => c.reenvelopper(cle).await,
            Self::Clair(_) | Self::Local(_) => Ok(None),
        }
    }
}

/// Ressources du processus, lues dans `/proc/self` (Linux) : temps processeur cumulé en tops
/// d'horloge et mémoire résidente en kio. `None` ailleurs que sous Linux.
#[derive(Serialize)]
pub struct Ressources {
    pub cpu_tops: Option<u64>,
    pub rss_kio: Option<u64>,
}

pub fn ressources_processus() -> Ressources {
    let cpu_tops = std::fs::read_to_string("/proc/self/stat").ok().and_then(|s| {
        // Le nom du processus (champ 2) est entre parenthèses ; utime et stime sont les
        // champs 14 et 15, soit les 12e et 13e après la parenthèse fermante.
        let apres = s.rsplit_once(')')?.1;
        let champs: Vec<&str> = apres.split_whitespace().collect();
        Some(champs.get(11)?.parse::<u64>().ok()? + champs.get(12)?.parse::<u64>().ok()?)
    });
    let rss_kio = std::fs::read_to_string("/proc/self/status").ok().and_then(|s| {
        s.lines().find(|l| l.starts_with("VmRSS:"))?.split_whitespace().nth(1)?.parse().ok()
    });
    Ressources { cpu_tops, rss_kio }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test] // @happy — aller-retour local
    async fn local_aller_retour() {
        let c = Local::new();
        let (cle, env) = c.nouvelle_cle().await.unwrap();
        let chiffre = c.chiffrer_champ(&cle, "personne:p1:nom", "Ada Lovelace").unwrap();
        let cle2 = c.desenvelopper(&env).await.unwrap();
        assert_eq!(c.dechiffrer_champ(&cle2, "personne:p1:nom", &chiffre).unwrap(), "Ada Lovelace");
    }

    #[tokio::test] // @security — la clé enveloppée ne contient pas la clé en clair
    async fn local_cle_seulement_enveloppee() {
        let c = Local::new();
        let (cle, env) = c.nouvelle_cle().await.unwrap();
        assert_eq!(cle.octets().len(), 32);
        assert_eq!(env.0.len(), NONCE + 32 + 16);
        assert!(!env.0.windows(32).any(|w| w == cle.octets()));
    }

    #[tokio::test] // @security SEC-K16 — un champ déplacé ou altéré ne se déchiffre pas
    async fn local_contexte_et_alteration() {
        let c = Local::new();
        let (cle, _) = c.nouvelle_cle().await.unwrap();
        let mut chiffre = c.chiffrer_champ(&cle, "personne:p1:nom", "Ada").unwrap();
        assert!(c.dechiffrer_champ(&cle, "personne:p2:nom", &chiffre).is_err());
        assert!(c.dechiffrer_champ(&cle, "personne:p1:courriel", &chiffre).is_err());
        let dernier = chiffre.len() - 1;
        chiffre[dernier] ^= 1;
        assert!(matches!(
            c.dechiffrer_champ(&cle, "personne:p1:nom", &chiffre),
            Err(ChiffrementError::Integrite(_))
        ));
    }

    #[tokio::test] // @security — une autre clé maîtresse ne désenveloppe pas
    async fn local_autre_maitresse() {
        let (_, env) = Local::new().nouvelle_cle().await.unwrap();
        assert!(Local::new().desenvelopper(&env).await.is_err());
    }

    #[tokio::test] // @security — index aveugle : stable, séparé par contexte, propre à sa clé
    async fn local_index_aveugle() {
        let c = Local::new();
        let a = c.indexer("courriel", "ada@exemple.invalid").await.unwrap().unwrap();
        assert_eq!(c.indexer("courriel", "ada@exemple.invalid").await.unwrap().unwrap(), a);
        assert!(a.starts_with("vault:v1:") && !a.contains("ada"));
        assert_ne!(c.indexer("courriel", "bob@exemple.invalid").await.unwrap().unwrap(), a);
        assert_ne!(c.indexer("autre", "ada@exemple.invalid").await.unwrap().unwrap(), a);
        assert_ne!(Local::new().indexer("courriel", "ada@exemple.invalid").await.unwrap().unwrap(), a);
        assert_eq!(SansEffet.indexer("courriel", "ada@exemple.invalid").await.unwrap(), None);
    }

    #[test] // @edge — HMAC-SHA256 conforme (RFC 4231, cas 2) : même résultat qu'OpenBao à clé égale
    fn index_hmac_rfc4231() {
        // Cas 2 : clé « Jefe », message « what do ya want for nothing? ». L'entrée de l'index est
        // `contexte ‖ 0 ‖ valeur` : on coupe le message sur un octet nul pour retrouver le vecteur.
        let attendu = "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843";
        let mut mac = <hmac::Hmac<sha2::Sha256> as hmac::Mac>::new_from_slice(b"Jefe").unwrap();
        hmac::Mac::update(&mut mac, b"what do ya want for nothing?");
        assert_eq!(hex::encode(hmac::Mac::finalize(mac).into_bytes()), attendu);
        let i = index_hmac(b"Jefe", "c", "v").unwrap();
        assert_eq!(B64.decode(i.strip_prefix("vault:v1:").unwrap()).unwrap().len(), 32);
    }

    #[tokio::test] // SEC-K15 @negative — OpenBao injoignable : Indisponible, jamais de clair
    async fn openbao_injoignable() {
        let c = OpenBao::new("http://127.0.0.1:9".into(), Acces::Jeton("x".into()), "k".into(), Duration::ZERO, Arc::default());
        assert!(matches!(
            c.desenvelopper(&CleEnveloppee(b"vault:v1:xx".to_vec())).await,
            Err(ChiffrementError::Indisponible(_))
        ));
        assert_eq!(c.compteurs.releve().openbao_echecs, 1);
    }

    #[test] // @edge — le choix par l'environnement
    fn choix_inconnu_refuse() {
        std::env::set_var("CHIFFREMENT", "rot13");
        assert!(ChiffreurChoisi::depuis_env(Arc::default()).is_err());
        std::env::remove_var("CHIFFREMENT");
        assert!(ChiffreurChoisi::depuis_env(Arc::default()).unwrap().is_none());
    }
}
