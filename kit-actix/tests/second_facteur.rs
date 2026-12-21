//! Tests des cas d'usage du second facteur (ADR-009) avec des faux en mémoire (aucune base). Le
//! HMAC-SHA-1 et la boîte AES-256-GCM sont les adaptateurs réels : purs, sans réseau.
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Mutex;

use todo::adapter::identity::second_facteur::{BoiteAes, OutilsReels};
use todo::application::identity::LogIn;
use todo::application::second_facteur::{ConfirmEnrolment, ResetSecondFactor, StartEnrolment, VerifySecondFactor};
use todo::application::Error;
use todo::domain::identity::{
    Account, AccountRecord, AccountRepository, CurrentUser, Email, ExternalIdentity, IssuedToken, Lock, Locked, PasswordHasher,
    TokenGenerator, TokenKind, TokenRepository,
};
use todo::domain::second_facteur::{
    code_totp, pas_de, secret_lu, Etape, Reglage, SecondFactor, SecondFactorRepository, ENROLEMENT_TTL_S, NB_CODES, PAS_S,
};
use todo::domain::{Clock, RepoError};

#[derive(Default)]
struct Comptes {
    lignes: Mutex<Vec<(Account, String)>>,
    essais: Mutex<HashMap<String, (Lock, i64)>>,
}
impl AccountRepository for Comptes {
    async fn find_by_email(&self, email: &Email) -> Result<Option<AccountRecord>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|l| l.0.email() == email)
            .map(|l| AccountRecord { account: l.0.clone(), password_hash: Some(l.1.clone()) }))
    }
    async fn find(&self, id: &str) -> Result<Option<Account>, RepoError> {
        Ok(self.lignes.lock().unwrap().iter().find(|l| l.0.id() == id).map(|l| l.0.clone()))
    }
    async fn delete(&self, _: &str) -> Result<bool, RepoError> {
        Ok(false)
    }
    async fn insert(&self, account: &Account, hash: &str) -> Result<bool, RepoError> {
        self.lignes.lock().unwrap().push((account.clone(), hash.into()));
        Ok(true)
    }
    async fn find_or_create_external(&self, _: &ExternalIdentity, c: &Account) -> Result<Account, RepoError> {
        Ok(c.clone())
    }
    async fn reserve_attempt(&self, subject: &str, now: i64) -> Result<Result<Lock, Locked>, RepoError> {
        let mut e = self.essais.lock().unwrap();
        let (lock, last) = e.get(subject).copied().unwrap_or_default();
        let r = lock.aged(last, now).reserve(now);
        if let Ok(n) = r {
            e.insert(subject.to_string(), (n, now));
        }
        Ok(r)
    }
    async fn reset_lock(&self, subject: &str) -> Result<(), RepoError> {
        self.essais.lock().unwrap().remove(subject);
        Ok(())
    }
}

#[derive(Default)]
struct Jetons {
    lignes: Mutex<HashMap<String, (TokenKind, String, i64, i64)>>,
}
impl TokenRepository for Jetons {
    async fn insert(&self, digest: &str, kind: TokenKind, account_id: &str, now: i64, exp: i64) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().insert(digest.into(), (kind, account_id.into(), exp, now));
        Ok(())
    }
    async fn resolve(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<CurrentUser>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(digest).filter(|v| v.0 == kind && v.2 > now).map(|v| CurrentUser::new(v.1.clone()).unwrap()))
    }
    async fn revoke(&self, digest: &str) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().remove(digest);
        Ok(())
    }
    async fn consume(&self, digest: &str, kind: TokenKind, now: i64) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        if l.get(digest).is_some_and(|v| v.0 == kind && v.2 > now) {
            l.remove(digest);
            return Ok(true);
        }
        Ok(false)
    }
    async fn issued_at(&self, digest: &str, kind: TokenKind, now: i64) -> Result<Option<i64>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(digest).filter(|v| v.0 == kind && v.2 > now).map(|v| v.3))
    }
    async fn revoke_all(&self, id: &str) -> Result<u64, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        let avant = l.len();
        l.retain(|_, v| v.1 != id);
        Ok((avant - l.len()) as u64)
    }
}

/// Facteurs : (actif ?) → facteur ; codes : empreinte → utilisé ?
#[derive(Default)]
struct Facteurs {
    lignes: Mutex<HashMap<(String, bool), SecondFactor>>,
    codes: Mutex<HashMap<String, (String, bool)>>,
}
impl SecondFactorRepository for Facteurs {
    async fn active(&self, id: &str) -> Result<Option<SecondFactor>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(&(id.to_string(), true)).cloned())
    }
    async fn pending(&self, id: &str) -> Result<Option<SecondFactor>, RepoError> {
        Ok(self.lignes.lock().unwrap().get(&(id.to_string(), false)).cloned())
    }
    async fn open_enrolment(&self, f: &SecondFactor) -> Result<(), RepoError> {
        self.lignes.lock().unwrap().insert((f.account_id.clone(), false), f.clone());
        Ok(())
    }
    async fn activate(&self, id: &str, pas: i64, apres: i64, _now: i64) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        if l.contains_key(&(id.to_string(), true)) {
            return Ok(false);
        }
        match l.remove(&(id.to_string(), false)) {
            Some(mut f) if f.cree_le > apres => {
                f.actif = true;
                f.dernier_pas = Some(pas);
                l.insert((id.to_string(), true), f);
                Ok(true)
            }
            Some(f) => {
                l.insert((id.to_string(), false), f);
                Ok(false)
            }
            None => Ok(false),
        }
    }
    async fn accept_step(&self, id: &str, pas: i64) -> Result<bool, RepoError> {
        let mut l = self.lignes.lock().unwrap();
        match l.get_mut(&(id.to_string(), true)) {
            Some(f) if f.dernier_pas.is_none_or(|d| d < pas) => {
                f.dernier_pas = Some(pas);
                Ok(true)
            }
            _ => Ok(false),
        }
    }
    async fn replace_codes(&self, id: &str, empreintes: &[String], _: i64) -> Result<(), RepoError> {
        let mut c = self.codes.lock().unwrap();
        c.retain(|_, v| v.0 != id);
        for e in empreintes {
            c.insert(e.clone(), (id.to_string(), false));
        }
        Ok(())
    }
    async fn use_code(&self, id: &str, empreintes: &[String], _: i64) -> Result<bool, RepoError> {
        let mut c = self.codes.lock().unwrap();
        for e in empreintes {
            if let Some(v) = c.get_mut(e).filter(|v| v.0 == id && !v.1) {
                v.1 = true;
                return Ok(true);
            }
        }
        Ok(false)
    }
    async fn delete(&self, id: &str) -> Result<bool, RepoError> {
        self.codes.lock().unwrap().retain(|_, v| v.0 != id);
        let mut l = self.lignes.lock().unwrap();
        let avant = l.len();
        l.retain(|k, _| k.0 != id);
        Ok(l.len() < avant)
    }
}

struct Hacheur;
impl PasswordHasher for Hacheur {
    async fn hash(&self, p: &str) -> Result<String, RepoError> {
        Ok(format!("h:{p}"))
    }
    async fn verify(&self, p: &str, h: &str) -> bool {
        h == format!("h:{p}")
    }
    async fn verify_dummy(&self, _: &str) {}
}

struct Gen(AtomicU32);
impl TokenGenerator for Gen {
    fn new_secret(&self) -> String {
        format!("secret-{}", self.0.fetch_add(1, Ordering::SeqCst))
    }
    fn digest(&self, s: &str) -> String {
        format!("d:{s}")
    }
}

struct Horloge(i64);
impl Clock for Horloge {
    fn now(&self) -> String {
        "2026-01-01T00:00:00Z".into()
    }
    fn unix(&self) -> i64 {
        self.0
    }
    fn dans(&self, _: i64) -> String {
        self.now()
    }
}

const MDP: &str = "un mot de passe solide";
const T0: i64 = 1_800_000_000;

struct Banc {
    comptes: Comptes,
    jetons: Jetons,
    facteurs: Facteurs,
    gen: Gen,
    boite: BoiteAes,
    compte: Account,
}

impl Banc {
    fn new() -> Self {
        let comptes = Comptes::default();
        let compte = Account::new("id-a".into(), Email::new("a@exemple.test").unwrap(), "2026-01-01T00:00:00Z".into());
        comptes.lignes.lock().unwrap().push((compte.clone(), format!("h:{MDP}")));
        Self { comptes, jetons: Jetons::default(), facteurs: Facteurs::default(), gen: Gen(AtomicU32::new(0)), boite: BoiteAes::new(vec![[9; 32]]), compte }
    }
    fn moi(&self) -> CurrentUser {
        self.compte.as_current_user()
    }
    async fn connecter(&self, reglage: Reglage, mdp: &str, now: i64) -> Result<(IssuedToken, Etape), Error> {
        LogIn {
            accounts: &self.comptes,
            hasher: &Hacheur,
            tokens: &self.jetons,
            generator: &self.gen,
            clock: &Horloge(now),
            factors: &self.facteurs,
            reglage,
            exige_pour: |_| false,
        }
        .execute("a@exemple.test", mdp)
        .await
        .map(|(_, t, e)| (t, e))
    }
    async fn enroler(&self, now: i64) -> Result<Vec<u8>, Error> {
        let e = StartEnrolment { accounts: &self.comptes, factors: &self.facteurs, boite: Some(&self.boite), outils: &OutilsReels, clock: &Horloge(now) }
            .execute(&self.moi())
            .await?;
        assert!(e.lien.starts_with("otpauth://totp/Todo:a@exemple.test?secret="));
        Ok(secret_lu(&e.secret).unwrap())
    }
    async fn confirmer(&self, presentee: &str, kind: TokenKind, code: &str, now: i64) -> Result<(Vec<String>, IssuedToken), Error> {
        ConfirmEnrolment {
            accounts: &self.comptes,
            factors: &self.facteurs,
            boite: Some(&self.boite),
            outils: &OutilsReels,
            tokens: &self.jetons,
            generator: &self.gen,
            clock: &Horloge(now),
        }
        .execute(&self.moi(), presentee, kind, code)
        .await
    }
    async fn verifier(&self, partielle: &str, code: &str, now: i64) -> Result<IssuedToken, Error> {
        VerifySecondFactor {
            accounts: &self.comptes,
            factors: &self.facteurs,
            boite: Some(&self.boite),
            outils: &OutilsReels,
            tokens: &self.jetons,
            generator: &self.gen,
            clock: &Horloge(now),
        }
        .execute(&self.moi(), partielle, code)
        .await
        .map(|(_, t)| t)
    }
    /// Connexion, enrôlement, confirmation : rend le secret et les codes de récupération.
    async fn enrole(&self) -> (Vec<u8>, Vec<String>) {
        let (partielle, etape) = self.connecter(Reglage::Exige, MDP, T0).await.unwrap();
        assert_eq!(etape, Etape::Enrolement);
        let secret = self.enroler(T0).await.unwrap();
        let (codes, session) = self.confirmer(&partielle.secret, TokenKind::Enrolement, &code_totp(&OutilsReels, &secret, pas_de(T0)), T0).await.unwrap();
        assert_eq!(session.kind, TokenKind::Session);
        (secret, codes)
    }
}

#[tokio::test] // @security SEC-K26 — exigé par défaut : le mot de passe n'ouvre qu'une session partielle d'enrôlement
async fn exige_par_defaut_session_partielle() {
    let b = Banc::new();
    let (t, etape) = b.connecter(Reglage::Exige, MDP, T0).await.unwrap();
    assert_eq!((etape, t.kind), (Etape::Enrolement, TokenKind::Enrolement));
    assert_eq!(t.expires_at, T0 + 600, "dix minutes");
    let (t, etape) = b.connecter(Reglage::Facultatif, MDP, T0).await.unwrap();
    assert_eq!((etape, t.kind), (Etape::Complete, TokenKind::Session));
}

#[tokio::test] // @happy — enrôlement, confirmation, puis connexion en deux temps
async fn parcours_complet() {
    let b = Banc::new();
    let (secret, codes) = b.enrole().await;
    assert_eq!(codes.len(), NB_CODES);
    assert!(codes.iter().all(|c| c.len() == 14 && c.matches('-').count() == 2));
    let t = T0 + 5 * PAS_S;
    let (partielle, etape) = b.connecter(Reglage::Exige, MDP, t).await.unwrap();
    assert_eq!((etape, partielle.kind), (Etape::Code, TokenKind::Mfa));
    let session = b.verifier(&partielle.secret, &code_totp(&OutilsReels, &secret, pas_de(t)), t).await.unwrap();
    assert_eq!(session.kind, TokenKind::Session);
    // Même sous `facultatif`, un facteur enrôlé est exigé.
    assert_eq!(b.connecter(Reglage::Facultatif, MDP, t).await.unwrap().1, Etape::Code);
    // Sous `suspendu`, le mot de passe suffit.
    assert_eq!(b.connecter(Reglage::Suspendu, MDP, t).await.unwrap().1, Etape::Complete);
}

#[tokio::test] // @security SEC-K25 — un pas accepté ne resert pas ; la session partielle ne sert qu'une fois
async fn rejeu_refuse() {
    let b = Banc::new();
    let (secret, _) = b.enrole().await;
    let t = T0 + 10 * PAS_S;
    let code = code_totp(&OutilsReels, &secret, pas_de(t));
    let (p1, _) = b.connecter(Reglage::Exige, MDP, t).await.unwrap();
    b.verifier(&p1.secret, &code, t).await.unwrap();
    let (p2, _) = b.connecter(Reglage::Exige, MDP, t).await.unwrap();
    assert!(matches!(b.verifier(&p2.secret, &code, t).await, Err(Error::Refuse(_))), "même pas : rejeu");
    let suivant = code_totp(&OutilsReels, &secret, pas_de(t) + 1);
    assert!(matches!(b.verifier(&p1.secret, &suivant, t).await, Err(Error::Refuse(_))), "session partielle consommée");
    let apres = code_totp(&OutilsReels, &secret, pas_de(t) + 2);
    assert!(b.verifier(&p2.secret, &apres, t + PAS_S).await.is_ok());
    // Le pas de confirmation de l'enrôlement est consommé aussi.
    let (p3, _) = b.connecter(Reglage::Exige, MDP, T0).await.unwrap();
    assert!(b.verifier(&p3.secret, &code_totp(&OutilsReels, &secret, pas_de(T0)), T0).await.is_err());
}

#[tokio::test] // @security SEC-K25 — codes de récupération : saisie libre, usage unique
async fn code_de_recuperation_a_usage_unique() {
    let b = Banc::new();
    let (_, codes) = b.enrole().await;
    let saisie = format!(" {} ", codes[3].to_uppercase().replace('-', " "));
    let (p1, _) = b.connecter(Reglage::Exige, MDP, T0 + 60).await.unwrap();
    assert!(b.verifier(&p1.secret, &saisie, T0 + 60).await.is_ok());
    let (p2, _) = b.connecter(Reglage::Exige, MDP, T0 + 60).await.unwrap();
    assert!(matches!(b.verifier(&p2.secret, &codes[3], T0 + 60).await, Err(Error::Refuse(_))), "déjà utilisé");
    assert!(b.verifier(&p2.secret, &codes[4], T0 + 60).await.is_ok());
}

#[tokio::test] // @security SEC-K26 — verrouillage commun : les codes faux comptent avec le mot de passe
async fn verrouillage_commun() {
    let b = Banc::new();
    b.enrole().await;
    let t = T0 + 3600;
    let (p, _) = b.connecter(Reglage::Exige, MDP, t).await.unwrap();
    // Le mot de passe juste a compté un essai (il ne remet pas le verrou à zéro) : quatre codes
    // faux atteignent le seuil de cinq.
    for _ in 0..4 {
        assert!(matches!(b.verifier(&p.secret, "000000", t).await, Err(Error::Refuse(_))));
    }
    assert!(matches!(b.verifier(&p.secret, "000000", t).await, Err(Error::Locked(_))));
    assert!(matches!(b.connecter(Reglage::Exige, MDP, t).await, Err(Error::Locked(_))), "le mot de passe aussi");
}

#[tokio::test] // @negative — un jeton d'un autre type, une session complète, ne passent pas la vérification
async fn verification_seulement_sur_session_mfa() {
    let b = Banc::new();
    let (secret, _) = b.enrole().await;
    let t = T0 + 20 * PAS_S;
    let complete = b.connecter(Reglage::Suspendu, MDP, t).await.unwrap().0;
    assert!(matches!(b.verifier(&complete.secret, &code_totp(&OutilsReels, &secret, pas_de(t)), t).await, Err(Error::Refuse(_))));
}

#[tokio::test] // @negative — enrôlement : facteur déjà actif, échu, code faux
async fn enrolement_refus() {
    let b = Banc::new();
    let (partielle, _) = b.connecter(Reglage::Exige, MDP, T0).await.unwrap();
    assert!(matches!(b.confirmer(&partielle.secret, TokenKind::Enrolement, "123456", T0).await, Err(Error::Conflict(_))), "rien en attente");
    let secret = b.enroler(T0).await.unwrap();
    assert!(matches!(b.confirmer(&partielle.secret, TokenKind::Enrolement, "12a456", T0).await, Err(Error::Validation(_))));
    let tard = T0 + ENROLEMENT_TTL_S;
    assert!(matches!(b.confirmer(&partielle.secret, TokenKind::Enrolement, &code_totp(&OutilsReels, &secret, pas_de(tard)), tard).await, Err(Error::Conflict(_))), "échu");
    let secret = b.enroler(T0 + 1).await.unwrap();
    b.confirmer(&partielle.secret, TokenKind::Enrolement, &code_totp(&OutilsReels, &secret, pas_de(T0 + 1)), T0 + 1).await.unwrap();
    assert!(matches!(b.enroler(T0 + 2).await, Err(Error::Conflict(_))), "déjà actif");
}

#[tokio::test] // @edge — enrôlement depuis une session complète (compte connecté sous `facultatif`)
async fn enrolement_depuis_une_session_complete() {
    let b = Banc::new();
    let (session, etape) = b.connecter(Reglage::Facultatif, MDP, T0).await.unwrap();
    assert_eq!(etape, Etape::Complete);
    let secret = b.enroler(T0).await.unwrap();
    let (_, neuve) = b.confirmer(&session.secret, TokenKind::Session, &code_totp(&OutilsReels, &secret, pas_de(T0)), T0).await.unwrap();
    assert_ne!(neuve.secret, session.secret, "session neuve");
    assert!(b.jetons.resolve(&b.gen.digest(&session.secret), TokenKind::Session, T0).await.unwrap().is_none(), "l'ancienne est consommée");
}

#[tokio::test] // @negative — sans clé d'instance, l'enrôlement est indisponible (409)
async fn sans_boite_indisponible() {
    let b = Banc::new();
    let r = StartEnrolment::<_, _, BoiteAes> { accounts: &b.comptes, factors: &b.facteurs, boite: None, outils: &OutilsReels, clock: &Horloge(T0) }
        .execute(&b.moi())
        .await;
    assert!(matches!(r, Err(Error::Conflict(_))));
}

#[tokio::test] // @happy — l'opérateur retire le facteur : le compte enrôle de nouveau
async fn reinitialisation_par_l_operateur() {
    let b = Banc::new();
    b.enrole().await;
    let uc = ResetSecondFactor { accounts: &b.comptes, factors: &b.facteurs, tokens: &b.jetons };
    assert!(uc.execute("a@exemple.test").await.unwrap());
    assert!(b.jetons.lignes.lock().unwrap().is_empty(), "sessions révoquées");
    assert_eq!(b.connecter(Reglage::Exige, MDP, T0 + 60).await.unwrap().1, Etape::Enrolement);
    assert!(!uc.execute("a@exemple.test").await.unwrap());
    assert!(matches!(uc.execute("inconnu@exemple.test").await, Err(Error::NotFound(_))));
}
