//! Réponse NEUTRE, partagée par les deux adaptateurs HTTP (actix-web et Axum) : code, corps JSON
//! déjà sérialisé (l'ordre des champs est celui des structures), cookies, en-têtes. Les routes
//! calculent une [`Reponse`] ; chaque adaptateur ne fait que la traduire. Ainsi les deux servent
//! les mêmes codes, les mêmes corps et les mêmes cookies, par construction.
//! Ne connaît aucun cadriciel HTTP : les cookies passent par le crate `cookie`.

use cookie::Cookie;
use serde::Serialize;

use crate::application::Error;

pub struct Reponse {
    pub statut: u16,
    /// Corps JSON (`application/json`), absent pour une réponse vide.
    pub corps: Option<Vec<u8>>,
    pub cookies: Vec<Cookie<'static>>,
    pub entetes: Vec<(&'static str, String)>,
}

impl Reponse {
    pub fn vide(statut: u16) -> Self {
        Self { statut, corps: None, cookies: Vec::new(), entetes: Vec::new() }
    }

    pub fn json<T: Serialize>(statut: u16, corps: &T) -> Self {
        let corps = serde_json::to_vec(corps).unwrap_or_else(|_| b"{}".to_vec());
        Self { statut, corps: Some(corps), cookies: Vec::new(), entetes: Vec::new() }
    }

    /// `{"error": message}`.
    pub fn erreur(statut: u16, message: &str) -> Self {
        Self::json(statut, &serde_json::json!({ "error": message }))
    }

    /// Redirection 303 (`See Other`).
    pub fn redirection(vers: &str) -> Self {
        Self::vide(303).entete("Location", vers.to_string())
    }

    pub fn cookie(mut self, c: Cookie<'static>) -> Self {
        self.cookies.push(c);
        self
    }

    pub fn entete(mut self, nom: &'static str, valeur: String) -> Self {
        self.entetes.push((nom, valeur));
        self
    }
}

/// Seule traduction des erreurs du domaine en codes HTTP, pour les deux adaptateurs.
pub fn depuis_erreur(e: Error) -> Reponse {
    match e {
        Error::Validation(errors) => Reponse::json(400, &serde_json::json!({ "errors": errors })),
        // « Compte inconnu » et « mauvais mot de passe » : même code, même corps.
        Error::Unauthenticated => Reponse::erreur(401, "Authentification requise ou identifiants incorrects."),
        Error::Refuse(m) => Reponse::erreur(401, m),
        // Un todo d'autrui et un identifiant inexistant : même 404, même corps.
        Error::NotFound(_) => Reponse::erreur(404, "Tâche introuvable."),
        Error::Conflict(m) => Reponse::erreur(409, &m),
        Error::Locked(attente) => Reponse::erreur(429, "Trop d'essais : compte verrouillé pour un temps.")
            .entete("Retry-After", attente.to_string()),
        // Le service de clés ne répond pas : on refuse, sans aucun champ (foyer#28, @negative).
        Error::Indisponible(_) => Reponse::erreur(503, "Service de clés indisponible."),
        // Erreur interne générique : ni message du pilote, ni trace (le détail va au journal).
        Error::Repo(m) => {
            eprintln!("erreur interne : {m}");
            Reponse::erreur(500, "Erreur interne.")
        }
    }
}

/// En-têtes de sécurité posés sur **toutes** les réponses (pages, fichiers, API, erreurs), par
/// les deux adaptateurs. Émis par l'application : sur un hébergement infogéré, rien ne garantit
/// qu'un frontal les ajoute.
pub const EN_TETES_SECURITE: [(&str, &str); 5] = [
    ("Strict-Transport-Security", "max-age=31536000"),
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", "DENY"),
    // Ni inclusion en cadre, ni base détournée, ni envoi de formulaire ailleurs. Rien de plus
    // strict ici : la page de démonstration charge son îlot depuis la même origine.
    ("Content-Security-Policy", "frame-ancestors 'none'; base-uri 'self'; form-action 'self'"),
    ("Referrer-Policy", "no-referrer"),
];

/// Comparaison en temps constant de deux secrets (double soumission anti-falsification).
pub fn egaux_temps_constant(a: &str, b: &str) -> bool {
    !a.is_empty() && a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// Valeur d'un cookie de la requête, pour les deux adaptateurs : `entetes` sont les en-têtes
/// `Cookie` reçus, paires `nom=valeur` séparées par `;`. Un en-tête hors ASCII visible est ignoré.
pub fn valeur_cookie<'a>(entetes: impl Iterator<Item = &'a [u8]>, nom: &str) -> Option<String> {
    entetes
        .filter_map(ascii_visible)
        .flat_map(|v| v.split(';'))
        .filter_map(|paire| paire.trim().split_once('='))
        .find(|(n, _)| *n == nom)
        .map(|(_, v)| v.to_string())
}

/// Valeur d'en-tête en ASCII visible (comme `HeaderValue::to_str`), sinon `None`.
pub fn ascii_visible(octets: &[u8]) -> Option<&str> {
    if octets.iter().all(|&b| b == b'\t' || (32..127).contains(&b)) {
        std::str::from_utf8(octets).ok()
    } else {
        None
    }
}

/// Corps JSON strict : annoncé en `application/json`, champs inconnus refusés. Le message ne
/// recopie jamais le corps reçu (un mot de passe ne doit pas revenir dans une erreur).
pub fn corps_json<T: serde::de::DeserializeOwned>(type_contenu: Option<&str>, corps: &[u8]) -> Result<T, Reponse> {
    let json = type_contenu
        .is_some_and(|v| v.split(';').next().unwrap_or("").trim().eq_ignore_ascii_case("application/json"));
    let invalide = || Reponse::json(400, &serde_json::json!({ "errors": ["Corps JSON invalide ou champ inconnu."] }));
    if !json {
        return Err(invalide());
    }
    serde_json::from_slice(corps).map_err(|_| invalide())
}

#[cfg(test)]
mod tests {
    use super::valeur_cookie;

    fn lire(entetes: &[&'static [u8]], nom: &str) -> Option<String> {
        valeur_cookie(entetes.iter().copied(), nom)
    }

    #[test] // @happy
    fn cookie_lu_par_son_nom_exact_sur_un_ou_plusieurs_entetes() {
        assert_eq!(lire(&[b"a=1; todo_session=xyz-_; b=2"], "todo_session").as_deref(), Some("xyz-_"));
        assert_eq!(lire(&[b"a=1", b"todo_csrf=c"], "todo_csrf").as_deref(), Some("c"));
    }

    #[test] // @security
    fn cookie_voisin_absent_ou_illisible_ne_donne_rien() {
        assert_eq!(lire(&[b"xtodo_session=1; todo_sessionx=2; todo_session"], "todo_session"), None);
        assert_eq!(lire(&[], "todo_session"), None);
        assert_eq!(lire(&[b"todo_session=\xff"], "todo_session"), None);
    }
}
