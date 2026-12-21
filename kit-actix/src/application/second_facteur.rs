//! Cas d'usage du second facteur (ADR-009, transposition de l'ADR-003 de kit-fastapi) — **Rust
//! pur**, génériques sur les ports du domaine.
//!
//! - [`StartEnrolment`] : un secret tiré, rendu UNE fois (secret et lien `otpauth://`), gardé
//!   chiffré (le compte en donnée associée), inactif jusqu'à la confirmation ; un nouvel enrôlement
//!   remplace celui qui attendait. Un compte à facteur actif est refusé (409) : le remplacer passe
//!   par l'opérateur (`accounts reset-second-factor`).
//! - [`ConfirmEnrolment`] : le premier code juste, dans les dix minutes, active le facteur (son pas
//!   est consommé) ; dix codes de récupération sont tirés, rendus une fois, gardés sous empreinte ;
//!   la session présentée est consommée et une session COMPLÈTE neuve est ouverte.
//! - [`VerifySecondFactor`] : un code de l'application (fenêtre ±1 pas, pas déjà accepté refusé) ou
//!   un code de récupération (usage unique) ; la session partielle est consommée (un seul succès,
//!   même sous des requêtes simultanées) et une session complète neuve est ouverte.
//!
//! Chaque code faux est un échec du courriel, compté par le MÊME verrouillage que le mot de passe
//! (même sujet, réservé avant la vérification). Toute consommation (pas TOTP, code de
//! récupération, activation, session partielle) est un geste atomique du port.

use super::identity::issue;
use super::Error;
use crate::domain::identity::{Account, AccountRepository, CurrentUser, IssuedToken, TokenGenerator, TokenKind, TokenRepository};
use crate::domain::second_facteur::{
    code_affiche, est_code_totp, lien_otpauth, normaliser_code, pas_accepte, secret_affiche, BoiteASecret, OutilsSecondFacteur,
    SecondFactor, SecondFactorRepository, ENROLEMENT_TTL_S, NB_CODES,
};
use crate::domain::Clock;

pub const CODE_INVALIDE: &str = "Code invalide.";

fn deja_actif() -> Error {
    Error::Conflict("Un second facteur est déjà actif.".into())
}
fn pas_d_enrolement() -> Error {
    Error::Conflict("Aucun enrôlement en attente.".into())
}
fn indisponible() -> Error {
    Error::Conflict("Second facteur indisponible.".into())
}

/// Réserve un essai sur le sujet du compte (l'empreinte de son courriel, comme le mot de passe).
async fn reserver<A: AccountRepository, G: TokenGenerator>(accounts: &A, generator: &G, account: &Account, now: i64) -> Result<String, Error> {
    let subject = generator.digest(account.email().as_str());
    if let Err(locked) = accounts.reserve_attempt(&subject, now).await? {
        return Err(Error::Locked((locked.until - now).max(1)));
    }
    Ok(subject)
}

/// Rendu de l'enrôlement : secret en base 32 et lien `otpauth://`, une seule fois.
pub struct Enrolement {
    pub secret: String,
    pub lien: String,
}

pub struct StartEnrolment<'a, A: AccountRepository, F: SecondFactorRepository, B: BoiteASecret> {
    pub accounts: &'a A,
    pub factors: &'a F,
    /// `None` : aucune clé (`TODO_SECOND_FACTEUR=suspendu` sans `TODO_MFA_KEY`) → 409.
    pub boite: Option<&'a B>,
    pub outils: &'a (dyn OutilsSecondFacteur + Sync),
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A: AccountRepository, F: SecondFactorRepository, B: BoiteASecret> StartEnrolment<'a, A, F, B> {
    pub async fn execute(&self, user: &CurrentUser) -> Result<Enrolement, Error> {
        let boite = self.boite.ok_or_else(indisponible)?;
        let account = self.accounts.find(user.id()).await?.ok_or_else(pas_d_enrolement)?;
        if self.factors.active(account.id()).await?.is_some() {
            return Err(deja_actif());
        }
        let secret = self.outils.secret_totp();
        let (secret_chiffre, cle_id) = boite.chiffrer(&secret, account.id())?;
        self.factors
            .open_enrolment(&SecondFactor {
                account_id: account.id().to_string(),
                secret_chiffre,
                cle_id,
                dernier_pas: None,
                actif: false,
                cree_le: self.clock.unix(),
            })
            .await?;
        Ok(Enrolement { secret: secret_affiche(&secret), lien: lien_otpauth(&secret, account.email().as_str()) })
    }
}

pub struct ConfirmEnrolment<'a, A, F, B, T, G>
where
    A: AccountRepository,
    F: SecondFactorRepository,
    B: BoiteASecret,
    T: TokenRepository,
    G: TokenGenerator,
{
    pub accounts: &'a A,
    pub factors: &'a F,
    pub boite: Option<&'a B>,
    pub outils: &'a (dyn OutilsSecondFacteur + Sync),
    pub tokens: &'a T,
    pub generator: &'a G,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A, F, B, T, G> ConfirmEnrolment<'a, A, F, B, T, G>
where
    A: AccountRepository,
    F: SecondFactorRepository,
    B: BoiteASecret,
    T: TokenRepository,
    G: TokenGenerator,
{
    /// `presentee` : le secret de la session présentée, de type `kind` (partielle `enrolement`,
    /// ou complète) ; consommée au succès. Rend les codes de récupération et la session neuve.
    pub async fn execute(&self, user: &CurrentUser, presentee: &str, kind: TokenKind, code: &str) -> Result<(Vec<String>, IssuedToken), Error> {
        let boite = self.boite.ok_or_else(indisponible)?;
        let now = self.clock.unix();
        let account = self.accounts.find(user.id()).await?.ok_or_else(pas_d_enrolement)?;
        let attente = self.factors.pending(account.id()).await?;
        let Some(attente) = attente.filter(|f| now < f.cree_le + ENROLEMENT_TTL_S) else {
            return Err(pas_d_enrolement());
        };
        let subject = reserver(self.accounts, self.generator, &account, now).await?;
        let pas = boite
            .dechiffrer(&attente.secret_chiffre, &attente.cle_id, account.id())
            .and_then(|secret| pas_accepte(self.outils, &secret, code, now, None));
        let Some(pas) = pas else {
            return Err(Error::Validation(vec![CODE_INVALIDE.into()])); // l'essai reste compté
        };
        if !self.factors.activate(account.id(), pas, now - ENROLEMENT_TTL_S, now).await? {
            return Err(pas_d_enrolement()); // une confirmation simultanée l'a déjà activé
        }
        if !self.tokens.consume(&self.generator.digest(presentee), kind, now).await? {
            return Err(Error::Refuse(CODE_INVALIDE));
        }
        let clairs: Vec<String> = (0..NB_CODES).map(|_| self.outils.code_de_recuperation()).collect();
        let empreintes: Vec<String> = clairs.iter().filter_map(|c| boite.empreintes_code(c).into_iter().next()).collect();
        self.factors.replace_codes(account.id(), &empreintes, now).await?;
        self.accounts.reset_lock(&subject).await?;
        let session = issue(self.tokens, self.generator, &account.as_current_user(), TokenKind::Session, now).await?;
        Ok((clairs.iter().map(|c| code_affiche(c)).collect(), session))
    }
}

pub struct VerifySecondFactor<'a, A, F, B, T, G>
where
    A: AccountRepository,
    F: SecondFactorRepository,
    B: BoiteASecret,
    T: TokenRepository,
    G: TokenGenerator,
{
    pub accounts: &'a A,
    pub factors: &'a F,
    pub boite: Option<&'a B>,
    pub outils: &'a (dyn OutilsSecondFacteur + Sync),
    pub tokens: &'a T,
    pub generator: &'a G,
    pub clock: &'a (dyn Clock + Sync),
}

impl<'a, A, F, B, T, G> VerifySecondFactor<'a, A, F, B, T, G>
where
    A: AccountRepository,
    F: SecondFactorRepository,
    B: BoiteASecret,
    T: TokenRepository,
    G: TokenGenerator,
{
    /// `partielle` : le secret de la session partielle `mfa` présentée, consommée au succès.
    pub async fn execute(&self, user: &CurrentUser, partielle: &str, code: &str) -> Result<(Account, IssuedToken), Error> {
        let now = self.clock.unix();
        let account = self.accounts.find(user.id()).await?.ok_or(Error::Refuse(CODE_INVALIDE))?;
        let subject = reserver(self.accounts, self.generator, &account, now).await?;
        if !self.accepter(account.id(), code, now).await? {
            return Err(Error::Refuse(CODE_INVALIDE)); // l'essai reste compté
        }
        if !self.tokens.consume(&self.generator.digest(partielle), TokenKind::Mfa, now).await? {
            return Err(Error::Refuse(CODE_INVALIDE)); // une vérification simultanée l'a consommée
        }
        self.accounts.reset_lock(&subject).await?;
        let session = issue(self.tokens, self.generator, &account.as_current_user(), TokenKind::Session, now).await?;
        Ok((account, session))
    }

    async fn accepter(&self, account_id: &str, code: &str, now: i64) -> Result<bool, Error> {
        let Some(facteur) = self.factors.active(account_id).await? else {
            return Ok(false);
        };
        if est_code_totp(code) {
            let boite = self.boite.ok_or_else(indisponible)?;
            let Some(secret) = boite.dechiffrer(&facteur.secret_chiffre, &facteur.cle_id, account_id) else {
                return Ok(false);
            };
            return Ok(match pas_accepte(self.outils, &secret, code, now, facteur.dernier_pas) {
                Some(pas) => self.factors.accept_step(account_id, pas).await?,
                None => false,
            });
        }
        let Some(canonique) = normaliser_code(code) else {
            return Ok(false);
        };
        let Some(boite) = self.boite else {
            return Ok(false);
        };
        Ok(self.factors.use_code(account_id, &boite.empreintes_code(&canonique), now).await?)
    }
}

/// Commande d'opérateur : retire le second facteur d'un compte (appareil perdu, codes épuisés) et
/// révoque ses sessions ; au prochain mot de passe juste, il enrôle un facteur neuf si l'instance
/// l'exige.
pub struct ResetSecondFactor<'a, A: AccountRepository, F: SecondFactorRepository, T: TokenRepository> {
    pub accounts: &'a A,
    pub factors: &'a F,
    pub tokens: &'a T,
}

impl<'a, A: AccountRepository, F: SecondFactorRepository, T: TokenRepository> ResetSecondFactor<'a, A, F, T> {
    pub async fn execute(&self, email: &str) -> Result<bool, Error> {
        let email = crate::domain::identity::Email::new(email)?;
        let record = self.accounts.find_by_email(&email).await?.ok_or_else(|| Error::NotFound(email.as_str().into()))?;
        let retire = self.factors.delete(record.account.id()).await?;
        self.tokens.revoke_all(record.account.id()).await?;
        Ok(retire)
    }
}
