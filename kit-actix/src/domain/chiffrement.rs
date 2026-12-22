//! Port `Chiffreur` — chiffrement par enveloppe, **Rust pur** (std uniquement, gate H1).
//!
//! Chaque enregistrement reçoit sa propre **clé de données**. Elle chiffre les champs, puis elle
//! n'est conservée qu'**enveloppée** (chiffrée par une clé maîtresse que le kit ne voit pas
//! forcément : en mémoire, ou dans le moteur `transit` d'OpenBao). Le port reste dans le kit après
//! le spike foyer#28 : c'est la mesure conservatoire d'ADR-044 (point 4.5).
//!
//! Adaptateurs : `SansEffet` (clair), `Local` (AES-256-GCM), `OpenBao` (transit, cache réglable),
//! dans `adapter::chiffrement`.

/// Clé de données en clair. Jamais persistée, jamais affichée ; effacée à la libération.
#[derive(Clone, PartialEq)]
pub struct CleDonnees(Vec<u8>);

impl CleDonnees {
    pub fn new(octets: Vec<u8>) -> Self { Self(octets) }
    pub fn octets(&self) -> &[u8] { &self.0 }
}

impl std::fmt::Debug for CleDonnees {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("CleDonnees(***)")
    }
}

impl Drop for CleDonnees {
    fn drop(&mut self) {
        for octet in self.0.iter_mut() {
            // Écriture volatile : le compilateur ne peut pas l'élider.
            unsafe { std::ptr::write_volatile(octet, 0) };
        }
    }
}

/// Clé de données enveloppée : la seule forme sous laquelle elle est persistée.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct CleEnveloppee(pub Vec<u8>);

impl CleEnveloppee {
    /// Version de la clé maîtresse qui a enveloppé cette clé (`vault:vN:…` d'OpenBao) ; `None`
    /// pour une variante sans versions.
    pub fn version_maitresse(&self) -> Option<u32> {
        let reste = self.0.strip_prefix(b"vault:v")?;
        let fin = reste.iter().position(|o| *o == b':')?;
        std::str::from_utf8(&reste[..fin]).ok()?.parse().ok()
    }
}

/// Erreurs de chiffrement — traduites en codes HTTP par l'adaptateur.
#[derive(Debug, Clone, PartialEq)]
pub enum ChiffrementError {
    /// Le service de clés ne répond pas : on refuse, on ne sert jamais de clair (503).
    Indisponible(String),
    /// Chiffré altéré, mauvaise clé ou mauvais contexte (500).
    Integrite(String),
}

/// Port de chiffrement par enveloppe. Dispatch statique, comme les autres ports du kit.
///
/// `contexte` lie un chiffré à son emplacement (identifiant et nom du champ) : un champ copié
/// d'une fiche vers une autre, ou d'un champ vers un autre, ne se déchiffre plus.
pub trait Chiffreur {
    /// Nom de la variante, pour les mesures (`clair`, `local`, `openbao`, `openbao-cache`).
    fn variante(&self) -> &str;
    /// Engendre une clé de données et la renvoie en clair et enveloppée.
    async fn nouvelle_cle(&self) -> Result<(CleDonnees, CleEnveloppee), ChiffrementError>;
    /// Retrouve la clé de données à partir de sa forme enveloppée.
    async fn desenvelopper(&self, cle: &CleEnveloppee) -> Result<CleDonnees, ChiffrementError>;
    fn chiffrer_champ(&self, cle: &CleDonnees, contexte: &str, clair: &str) -> Result<Vec<u8>, ChiffrementError>;
    fn dechiffrer_champ(&self, cle: &CleDonnees, contexte: &str, chiffre: &[u8]) -> Result<String, ChiffrementError>;
    /// Oublie toute copie gardée de cette clé (cache) : appelé avant sa destruction.
    fn oublier(&self, _cle: &CleEnveloppee) {}
    /// Réenveloppe la clé sous la **version courante** de la clé maîtresse, sans jamais la livrer
    /// en clair (`transit/rewrap`), après une rotation. `None` : déjà sous la version courante,
    /// ou variante sans versions.
    async fn reenvelopper(&self, _cle: &CleEnveloppee) -> Result<Option<CleEnveloppee>, ChiffrementError> {
        Ok(None)
    }
    /// **Index aveugle** de `valeur` : un HMAC-SHA256 sous une clé d'index qui ne quitte jamais le
    /// service de clés. Même valeur, même index (recherche, unicité) ; sans la clé, ni lecture ni
    /// attaque par dictionnaire. `contexte` sépare les usages (`courriel`, …). `None` : variante
    /// sans clé d'index (anciens standards).
    async fn indexer(&self, _contexte: &str, _valeur: &str) -> Result<Option<String>, ChiffrementError> {
        Ok(None)
    }
}

/// Entrée du HMAC d'un index aveugle : le contexte, un séparateur, la valeur. Commune à toutes
/// les variantes, pour qu'un index calculé par OpenBao et un index calculé localement à partir
/// des mêmes octets de clé coïncident (restauration depuis le dépôt).
pub fn entree_index(contexte: &str, valeur: &str) -> Vec<u8> {
    let mut e = Vec::with_capacity(contexte.len() + 1 + valeur.len());
    e.extend_from_slice(contexte.as_bytes());
    e.push(0);
    e.extend_from_slice(valeur.as_bytes());
    e
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test] // @security SEC-K18 — la clé ne fuit pas dans les journaux
    fn cle_donnees_masquee_au_debug() {
        let cle = CleDonnees::new(vec![0x41; 32]);
        assert_eq!(format!("{cle:?}"), "CleDonnees(***)");
    }

    #[test] // @edge — la version de la clé maîtresse se lit dans l'enveloppe d'OpenBao seulement
    fn version_maitresse() {
        assert_eq!(CleEnveloppee(b"vault:v3:abc".to_vec()).version_maitresse(), Some(3));
        assert_eq!(CleEnveloppee(b"vault:v12:x:y".to_vec()).version_maitresse(), Some(12));
        assert_eq!(CleEnveloppee(b"vault:vx:abc".to_vec()).version_maitresse(), None);
        assert_eq!(CleEnveloppee(vec![0, 1, 2]).version_maitresse(), None);
    }
}
