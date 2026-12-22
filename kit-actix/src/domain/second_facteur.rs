//! Second facteur (ADR-009, transposition de l'ADR-003 de kit-fastapi ; contrat commun foyer#46,
//! issue foyer#47) — règles **pures**, bibliothèque standard seulement (gate H1).
//!
//! - TOTP (RFC 6238 sur HOTP, RFC 4226) : HMAC-SHA-1, 6 chiffres, pas de 30 s depuis l'époque Unix ;
//!   un pas de tolérance de part et d'autre ; chaque pas de la fenêtre est comparé en temps
//!   constant, sans court-circuit. Le HMAC-SHA-1 est un **port** ([`OutilsSecondFacteur`]) : le
//!   domaine n'a aucune crate ;
//! - rejeu : un pas inférieur ou égal au dernier pas accepté pour le compte est refusé ;
//! - codes de récupération : dix, douze signes d'un alphabet sans confusion (environ 59 bits),
//!   saisis sans souci de casse, d'espaces ni de tirets ; à usage unique ;
//! - lien `otpauth://` : émetteur, compte (encodé une fois), secret en base 32 sans remplissage ;
//! - exigence : le réglage de l'instance (`exige`, `facultatif`, `suspendu`) et ce que le projet
//!   décide pour un compte (un rôle, par exemple) disent quelle étape suit le mot de passe.
//!
//! Le secret n'est jamais conservé en clair : l'adaptateur le chiffre (AES-256-GCM, clé d'instance
//! `TODO_MFA_KEY`, le compte en donnée associée).

use super::RepoError;

pub const PAS_S: i64 = 30;
pub const CHIFFRES: usize = 6;
pub const TOLERANCE: i64 = 1;
/// RFC 4226 §4 : 160 bits recommandés.
pub const SECRET_OCTETS: usize = 20;
pub const ENROLEMENT_TTL_S: i64 = 600;
/// Durée de la session partielle (mot de passe juste, second facteur à passer).
pub const SESSION_PARTIELLE_S: i64 = 600;
/// Un jeton porteur ne se délivre que depuis une session ouverte depuis moins longtemps.
pub const SESSION_RECENTE_S: i64 = 300;

pub const NB_CODES: usize = 10;
/// Sans 0, 1, i, l, o (31 signes).
pub const ALPHABET: &str = "abcdefghjkmnpqrstuvwxyz23456789";
/// 12 × log2(31) ≈ 59 bits.
pub const LONGUEUR_CODE: usize = 12;
pub const EMETTEUR: &str = "Todo";

/// Réglage de l'instance (`TODO_SECOND_FACTEUR`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reglage {
    /// Tout compte enrôle un facteur et le présente (défaut).
    Exige,
    /// Le facteur enrôlé est exigé ; l'enrôlement est exigé si le projet le décide pour le compte.
    Facultatif,
    /// L'opérateur a suspendu l'exigence : le mot de passe suffit.
    Suspendu,
}

impl Reglage {
    /// Vide : `exige` ; toute autre valeur que les trois : refus (le serveur ne démarre pas).
    pub fn lire(valeur: &str) -> Result<Self, String> {
        match valeur.trim().to_lowercase().as_str() {
            "" | "exige" => Ok(Reglage::Exige),
            "facultatif" => Ok(Reglage::Facultatif),
            "suspendu" => Ok(Reglage::Suspendu),
            autre => Err(format!("TODO_SECOND_FACTEUR invalide : « {autre} » (attendu : exige, facultatif ou suspendu)")),
        }
    }
    pub fn as_str(&self) -> &'static str {
        match self {
            Reglage::Exige => "exige",
            Reglage::Facultatif => "facultatif",
            Reglage::Suspendu => "suspendu",
        }
    }
}

/// Étape qui suit un mot de passe juste (états de session du contrat commun).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Etape {
    Complete,
    /// Un facteur est enrôlé : son code est attendu.
    Code,
    /// Aucun facteur, mais il est exigé : l'enrôler d'abord.
    Enrolement,
}

impl Etape {
    pub fn as_str(&self) -> &'static str {
        match self {
            Etape::Complete => "complete",
            Etape::Code => "mfa",
            Etape::Enrolement => "enrolement",
        }
    }
}

pub fn etape_apres_mot_de_passe(reglage: Reglage, facteur_actif: bool, exige_pour_le_compte: bool) -> Etape {
    if reglage == Reglage::Suspendu {
        return Etape::Complete;
    }
    if facteur_actif {
        return Etape::Code;
    }
    if reglage != Reglage::Facultatif || exige_pour_le_compte {
        return Etape::Enrolement;
    }
    Etape::Complete
}

/// Un facteur, tel que conservé : le secret chiffré, jamais clair.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SecondFactor {
    pub account_id: String,
    pub secret_chiffre: Vec<u8>,
    pub cle_id: String,
    pub dernier_pas: Option<i64>,
    pub actif: bool,
    /// Secondes Unix.
    pub cree_le: i64,
}

pub fn pas_de(unix: i64) -> i64 {
    unix.div_euclid(PAS_S)
}

/// Code HOTP du pas (compteur sur 64 bits, RFC 4226 §5.1), par le HMAC-SHA-1 du port.
pub fn code_totp(outils: &dyn OutilsSecondFacteur, secret: &[u8], pas: i64) -> String {
    let empreinte = outils.hmac_sha1(secret, &(pas as u64).to_be_bytes());
    let decalage = (empreinte[19] & 0x0F) as usize;
    let valeur = u32::from_be_bytes([empreinte[decalage], empreinte[decalage + 1], empreinte[decalage + 2], empreinte[decalage + 3]])
        & 0x7FFF_FFFF;
    format!("{:0width$}", valeur % 10u32.pow(CHIFFRES as u32), width = CHIFFRES)
}

pub fn est_code_totp(code: &str) -> bool {
    code.len() == CHIFFRES && code.bytes().all(|b| b.is_ascii_digit())
}

/// Égalité en temps constant (même longueur attendue ; une longueur différente rend faux).
pub fn egaux_temps_constant(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// Le pas du code s'il est dans la fenêtre et postérieur au dernier accepté, sinon `None`. Chaque
/// pas de la fenêtre est comparé (temps constant, aucun court-circuit).
pub fn pas_accepte(outils: &dyn OutilsSecondFacteur, secret: &[u8], code: &str, unix: i64, dernier_pas: Option<i64>) -> Option<i64> {
    if !est_code_totp(code) {
        return None;
    }
    let courant = pas_de(unix);
    let mut retenu = None;
    for pas in (courant - TOLERANCE)..=(courant + TOLERANCE) {
        let egal = egaux_temps_constant(code_totp(outils, secret, pas).as_bytes(), code.as_bytes());
        if egal && retenu.is_none() && dernier_pas.is_none_or(|d| pas > d) {
            retenu = Some(pas);
        }
    }
    retenu
}

/// La forme canonique (12 signes de l'alphabet, minuscules) d'un code de récupération saisi.
pub fn normaliser_code(saisie: &str) -> Option<String> {
    if saisie.chars().count() > 4 * LONGUEUR_CODE {
        return None;
    }
    let brut: String = saisie.trim().chars().filter(|c| *c != ' ' && *c != '-').collect::<String>().to_lowercase();
    if brut.chars().count() != LONGUEUR_CODE || !brut.chars().all(|c| ALPHABET.contains(c)) {
        return None;
    }
    Some(brut)
}

/// `xxxx-xxxx-xxxx` : la forme remise à l'utilisateur.
pub fn code_affiche(code: &str) -> String {
    let c: Vec<char> = code.chars().collect();
    c.chunks(4).map(|g| g.iter().collect::<String>()).collect::<Vec<_>>().join("-")
}

const BASE32: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

/// Base 32 (RFC 4648) sans remplissage.
pub fn secret_affiche(secret: &[u8]) -> String {
    let mut sortie = String::new();
    let (mut tampon, mut bits) = (0u32, 0u32);
    for octet in secret {
        tampon = (tampon << 8) | *octet as u32;
        bits += 8;
        while bits >= 5 {
            sortie.push(BASE32[((tampon >> (bits - 5)) & 31) as usize] as char);
            bits -= 5;
        }
    }
    if bits > 0 {
        sortie.push(BASE32[((tampon << (5 - bits)) & 31) as usize] as char);
    }
    sortie
}

/// L'inverse de [`secret_affiche`] (casse indifférente) ; `None` sur un signe hors alphabet.
pub fn secret_lu(texte: &str) -> Option<Vec<u8>> {
    let mut sortie = Vec::new();
    let (mut tampon, mut bits) = (0u32, 0u32);
    for c in texte.trim_end_matches('=').bytes() {
        let v = BASE32.iter().position(|b| *b == c.to_ascii_uppercase())? as u32;
        tampon = (tampon << 5) | v;
        bits += 5;
        if bits >= 8 {
            sortie.push(((tampon >> (bits - 8)) & 0xFF) as u8);
            bits -= 8;
        }
    }
    Some(sortie)
}

/// Encodage pour URI : tout octet hors des non réservés (et de `safe`) devient `%XX`.
fn encoder(texte: &str, safe: &str) -> String {
    let mut sortie = String::new();
    for b in texte.bytes() {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) || safe.as_bytes().contains(&b) {
            sortie.push(b as char);
        } else {
            sortie.push_str(&format!("%{b:02X}"));
        }
    }
    sortie
}

/// `otpauth://totp/Todo:<courriel>?…` ; le libellé est encodé une seule fois : aucun signe
/// réservé ne passe (`&`, `?`, `#`, `%`), il ne peut injecter aucun paramètre.
pub fn lien_otpauth(secret: &[u8], courriel: &str) -> String {
    let libelle = encoder(&format!("{EMETTEUR}:{courriel}"), ":@");
    format!(
        "otpauth://totp/{libelle}?secret={}&issuer={EMETTEUR}&algorithm=SHA1&digits={CHIFFRES}&period={PAS_S}",
        secret_affiche(secret)
    )
}

// --- Ports — implémentés par les adaptateurs ---

/// Ce que le domaine ne calcule pas lui-même (aucune crate ici) : HMAC-SHA-1, aléa, empreinte.
pub trait OutilsSecondFacteur {
    fn hmac_sha1(&self, cle: &[u8], message: &[u8]) -> [u8; 20];
    /// [`SECRET_OCTETS`] octets du générateur du système.
    fn secret_totp(&self) -> Vec<u8>;
    /// Un code de récupération canonique ([`LONGUEUR_CODE`] signes de [`ALPHABET`]).
    fn code_de_recuperation(&self) -> String;
}

/// Chiffrement du secret TOTP, le compte en donnée associée.
pub trait BoiteASecret {
    /// (chiffré, identifiant de la clé).
    fn chiffrer(&self, secret: &[u8], compte: &str) -> Result<(Vec<u8>, String), RepoError>;
    /// `None` : illisible (autre compte, autre clé, octet changé, clé retirée).
    fn dechiffrer(&self, chiffre: &[u8], cle_id: &str, compte: &str) -> Option<Vec<u8>>;
    /// Empreintes d'un code de récupération, sous chaque clé connue (la courante d'abord) :
    /// une rotation de la clé ne perd pas les codes déjà remis.
    fn empreintes_code(&self, code: &str) -> Vec<String>;
}

/// Facteurs et codes de récupération. Chaque consommation est un geste **atomique** : sous des
/// requêtes simultanées, un seul succès.
pub trait SecondFactorRepository {
    async fn active(&self, account_id: &str) -> Result<Option<SecondFactor>, RepoError>;
    async fn pending(&self, account_id: &str) -> Result<Option<SecondFactor>, RepoError>;
    /// Ouvre (ou remplace) l'enrôlement en attente ; jamais un facteur actif.
    async fn open_enrolment(&self, factor: &SecondFactor) -> Result<(), RepoError>;
    /// Active le facteur en attente ouvert après `ouvert_apres`, son premier pas consommé ;
    /// `false` si rien n'attendait (déjà confirmé, échu).
    async fn activate(&self, account_id: &str, pas: i64, ouvert_apres: i64, now: i64) -> Result<bool, RepoError>;
    /// Retient le pas s'il dépasse le dernier accepté ; `false` sinon (rejeu, simultanéité).
    async fn accept_step(&self, account_id: &str, pas: i64) -> Result<bool, RepoError>;
    /// Remplace les codes de récupération du compte par ces empreintes.
    async fn replace_codes(&self, account_id: &str, empreintes: &[String], now: i64) -> Result<(), RepoError>;
    /// Consomme un code non utilisé dont l'empreinte est l'une de celles-ci.
    async fn use_code(&self, account_id: &str, empreintes: &[String], now: i64) -> Result<bool, RepoError>;
    /// Commande d'opérateur : supprime le facteur et les codes ; rend vrai s'il y en avait un.
    async fn delete(&self, account_id: &str) -> Result<bool, RepoError>;
}

#[cfg(test)]
mod tests {
    use super::*;

    /// HMAC-SHA-1 sans crate (tests du domaine seulement) : SHA-1 de la FIPS 180-4.
    struct Outils;
    fn sha1(donnees: &[u8]) -> [u8; 20] {
        let mut h: [u32; 5] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
        let mut m = donnees.to_vec();
        let longueur = (donnees.len() as u64) * 8;
        m.push(0x80);
        while m.len() % 64 != 56 {
            m.push(0);
        }
        m.extend_from_slice(&longueur.to_be_bytes());
        for bloc in m.chunks(64) {
            let mut w = [0u32; 80];
            for i in 0..16 {
                w[i] = u32::from_be_bytes([bloc[4 * i], bloc[4 * i + 1], bloc[4 * i + 2], bloc[4 * i + 3]]);
            }
            for i in 16..80 {
                w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotate_left(1);
            }
            let (mut a, mut b, mut c, mut d, mut e) = (h[0], h[1], h[2], h[3], h[4]);
            for (i, wi) in w.iter().enumerate() {
                let (f, k) = match i {
                    0..=19 => ((b & c) | (!b & d), 0x5A827999),
                    20..=39 => (b ^ c ^ d, 0x6ED9EBA1),
                    40..=59 => ((b & c) | (b & d) | (c & d), 0x8F1BBCDC),
                    _ => (b ^ c ^ d, 0xCA62C1D6),
                };
                let t = a.rotate_left(5).wrapping_add(f).wrapping_add(e).wrapping_add(k).wrapping_add(*wi);
                e = d;
                d = c;
                c = b.rotate_left(30);
                b = a;
                a = t;
            }
            for (x, y) in h.iter_mut().zip([a, b, c, d, e]) {
                *x = x.wrapping_add(y);
            }
        }
        let mut sortie = [0u8; 20];
        for (i, x) in h.iter().enumerate() {
            sortie[4 * i..4 * i + 4].copy_from_slice(&x.to_be_bytes());
        }
        sortie
    }
    impl OutilsSecondFacteur for Outils {
        fn hmac_sha1(&self, cle: &[u8], message: &[u8]) -> [u8; 20] {
            let mut k = [0u8; 64];
            if cle.len() > 64 {
                k[..20].copy_from_slice(&sha1(cle));
            } else {
                k[..cle.len()].copy_from_slice(cle);
            }
            let interne: Vec<u8> = k.iter().map(|b| b ^ 0x36).chain(message.iter().copied()).collect();
            let externe: Vec<u8> = k.iter().map(|b| b ^ 0x5c).chain(sha1(&interne)).collect();
            sha1(&externe)
        }
        fn secret_totp(&self) -> Vec<u8> {
            vec![7; SECRET_OCTETS]
        }
        fn code_de_recuperation(&self) -> String {
            "abcdefghjkmn".into()
        }
    }

    const RFC: &[u8] = b"12345678901234567890";

    #[test] // @security SEC-K25 — vecteurs de la RFC 6238 (annexe B, SHA-1, 8 chiffres ramenés à 6)
    fn vecteurs_de_la_rfc_6238() {
        for (t, attendu) in [(59, "287082"), (1111111109, "081804"), (1111111111, "050471"), (1234567890, "005924"), (2000000000, "279037"), (20000000000, "353130")] {
            assert_eq!(code_totp(&Outils, RFC, pas_de(t)), attendu, "t = {t}");
        }
    }

    #[test] // @security SEC-K25 — fenêtre de ±1 pas, rejeu refusé
    fn fenetre_et_rejeu() {
        let t = 1_111_111_111;
        let code = code_totp(&Outils, RFC, pas_de(t));
        assert_eq!(pas_accepte(&Outils, RFC, &code, t, None), Some(pas_de(t)));
        assert_eq!(pas_accepte(&Outils, RFC, &code, t + PAS_S, None), Some(pas_de(t)));
        assert_eq!(pas_accepte(&Outils, RFC, &code, t - PAS_S, None), Some(pas_de(t)));
        assert_eq!(pas_accepte(&Outils, RFC, &code, t + 2 * PAS_S, None), None);
        assert_eq!(pas_accepte(&Outils, RFC, &code, t, Some(pas_de(t))), None, "pas déjà accepté");
        assert_eq!(pas_accepte(&Outils, RFC, &code, t, Some(pas_de(t) - 1)), Some(pas_de(t)));
    }

    #[test] // @negative
    fn code_mal_forme() {
        for code in ["", "12345", "1234567", "12345a", "١٢٣٤٥٦", " 12345"] {
            assert_eq!(pas_accepte(&Outils, RFC, code, 59, None), None, "{code:?}");
        }
    }

    #[test] // @security SEC-K26 — l'étape qui suit le mot de passe
    fn etape_selon_le_reglage() {
        use Etape::*;
        use Reglage::*;
        assert_eq!(etape_apres_mot_de_passe(Exige, false, false), Enrolement);
        assert_eq!(etape_apres_mot_de_passe(Exige, true, false), Code);
        assert_eq!(etape_apres_mot_de_passe(Facultatif, false, false), Complete);
        assert_eq!(etape_apres_mot_de_passe(Facultatif, false, true), Enrolement);
        assert_eq!(etape_apres_mot_de_passe(Facultatif, true, false), Code);
        assert_eq!(etape_apres_mot_de_passe(Suspendu, true, true), Complete);
        assert_eq!(Reglage::lire("").unwrap(), Exige);
        assert!(Reglage::lire("non").is_err());
    }

    #[test] // @edge — codes de récupération saisis librement
    fn codes_de_recuperation() {
        assert_eq!(normaliser_code(" ABCD-efgh jkmn ").as_deref(), Some("abcdefghjkmn"));
        assert_eq!(normaliser_code("abcd-efgh-jkm0"), None, "0 hors alphabet");
        assert_eq!(normaliser_code("abcd"), None);
        assert_eq!(normaliser_code(&"a".repeat(100)), None);
        assert_eq!(code_affiche("abcdefghjkmn"), "abcd-efgh-jkmn");
    }

    #[test] // @happy — base 32 et lien otpauth
    fn base32_et_lien() {
        assert_eq!(secret_affiche(RFC), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ");
        assert_eq!(secret_lu("gezdgnbvgy3tqojqgezdgnbvgy3tqojq").unwrap(), RFC);
        assert_eq!(secret_affiche(b"f"), "MY");
        assert_eq!(secret_lu("MY").unwrap(), b"f");
        assert!(secret_lu("M1").is_none());
        let lien = lien_otpauth(RFC, "a&b?c#d%e@x.test");
        assert!(lien.starts_with("otpauth://totp/Todo:a%26b%3Fc%23d%25e@x.test?secret=GEZDGNBV"), "{lien}");
        assert!(lien.ends_with("&issuer=Todo&algorithm=SHA1&digits=6&period=30"));
    }

    #[test]
    fn egalite_en_temps_constant() {
        assert!(egaux_temps_constant(b"123456", b"123456"));
        assert!(!egaux_temps_constant(b"123456", b"123457"));
        assert!(!egaux_temps_constant(b"12345", b"123456"));
    }
}
