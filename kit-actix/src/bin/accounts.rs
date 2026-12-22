//! Commande d'opérateur des comptes (mode interne) — passe par les **mêmes** cas d'usage que l'API.
//!
//! - `accounts create <courriel>` : mot de passe lu sur l'entrée standard (une ligne), ou, si
//!   l'entrée est un terminal ou vide, tiré au hasard et affiché **une seule fois** ;
//! - `accounts revoke <courriel>` : révoque toutes les sessions et tous les jetons du compte ;
//! - `accounts reset-second-factor <courriel>` : retire le second facteur et les codes de
//!   récupération (appareil perdu), révoque les sessions ; au prochain mot de passe juste, le
//!   compte enrôle un facteur neuf si l'instance l'exige (ADR-009) ;
//! - `accounts adopt <courriel>` : rattache au compte les todos sans propriétaire (antérieurs à la
//!   migration 0002).
//!
//! - `accounts erase <courriel>` : droit à l'effacement (clé détruite d'abord, puis le compte) ;
//! - `accounts renew-keys <courriel>|--all` : révocation après compromission (nouvelle clé, données
//!   réécrites, anciennes clés détruites, motif « compromission ») ;
//! - `accounts protect-existing` : rétrofit, chiffre les valeurs claires héritées (courriels,
//!   indexés à l'aveugle, puis todos) ;
//! - `accounts replay-journal` : après restauration du coffre, redétruit les clés du journal ;
//! - `accounts purge-journal` : oublie les entrées dont la rétention est échue.
//!
//! Aucun compte n'est jamais posé par migration : c'est le seul chemin, avec l'inscription
//! ouverte par configuration (`TODO_REGISTRATION=open`).
use std::io::{BufRead, IsTerminal};

use todo::adapter::identity::second_facteur::SqlxSecondFactorRepository;
use todo::adapter::identity::{Argon2Hasher, RandomTokenGenerator, SqlxAccountRepository, SqlxTokenRepository};
use std::sync::Arc;

use todo::adapter::chiffrement::Compteurs;
use todo::adapter::coffre::{CoffreChoisi, ProtectionMontee};
use todo::adapter::{connect_pool, CqrsTodoRepository, RealClock, UuidGenerator};
use todo::application::protection::{EffacerPersonne, ProtegerComptes, ProtegerExistant, ReenvelopperCles, RenouvelerCles, RETENTION_JOURNAL_S};
use todo::domain::protection::Protecteur;
use todo::domain::comptes::AccountProtege;
use todo::domain::TodoProtege;
use todo::application::identity::{RegisterAccount, RevokeAll};
use todo::application::second_facteur::ResetSecondFactor;
use todo::application::Error;
use todo::domain::identity::{AccountRepository, Email, TokenGenerator};
use todo::domain::TodoStore;

const USAGE: &str = "usage : accounts create|revoke|reset-second-factor|adopt|erase <courriel> | renew-keys <courriel>|--all | protect-existing | rewrap | replay-journal | purge-journal";

fn sortir(message: impl std::fmt::Display, code: i32) -> ! {
    eprintln!("{message}");
    std::process::exit(code);
}

fn decrire(e: Error) -> String {
    match e {
        Error::Validation(v) => v.join(" "),
        Error::Conflict(m) => m,
        Error::NotFound(_) => "Compte inconnu.".into(),
        Error::Repo(m) => format!("base : {m}"),
        autre => format!("{autre:?}"),
    }
}

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (action, courriel) = match args.as_slice() {
        [a] => (a.clone(), String::new()),
        [a, c] => (a.clone(), c.clone()),
        _ => sortir(USAGE, 2),
    };
    let pool = connect_pool().await.unwrap_or_else(|e| sortir(format!("connexion : {e}"), 78));
    let comptes = SqlxAccountRepository::new(pool.clone());
    let tokens = SqlxTokenRepository::new(pool.clone());
    let protection = || ProtectionMontee::depuis_env(Arc::new(Compteurs::default())).unwrap_or_else(|e| sortir(format!("protection : {e}"), 78));
    // Le courriel est protégé comme les todos (ADR-002, point 11) : toute commande passe par là.
    let montee = protection();
    let accounts = AccountProtege {
        store: &comptes,
        protecteur: Protecteur { niveau: montee.niveau, chiffreur: &montee.chiffreur, coffre: &montee.coffre, ids: &UuidGenerator, clock: &RealClock },
    };
    let compte = |courriel: String| {
        let accounts = &accounts;
        async move {
            let email = Email::new(&courriel).unwrap_or_else(|_| sortir("Adresse de messagerie invalide.", 1));
            match accounts.find_by_email(&email).await.unwrap_or_else(|e| sortir(e.message().to_string(), 1)) {
                Some(r) => r.account.id().to_string(),
                None => sortir("Compte inconnu.", 1),
            }
        }
    };
    let courriel = courriel.as_str();
    match action.as_str() {
        // Après `cle-maitresse.sh tourner` + `importer` (ADR-002, point 6.2) : les clés de personne
        // passent sous la version courante ; le bilan dit jusqu'où relever `min_decryption_version`.
        "rewrap" => {
            let p = protection();
            let uc = ReenvelopperCles { chiffreur: &p.chiffreur, coffre: &p.coffre, lot: 500 };
            match uc.execute().await {
                Ok(b) => {
                    let v = |o: Option<u32>| o.map_or("-".to_string(), |n| format!("v{n}"));
                    println!("réenveloppé : {}/{} clé(s), versions en usage {}..{}", b.reenveloppees, b.cles, v(b.version_min), v(b.version_max));
                }
                Err(e) => sortir(decrire(e), 1),
            }
        }
        "erase" | "renew-keys" | "protect-existing" | "replay-journal" | "purge-journal" => {
            let p = protection();
            let store = CqrsTodoRepository::new(pool.clone());
            let todos = TodoProtege {
                store: &store,
                protecteur: Protecteur { niveau: p.niveau, chiffreur: &p.chiffreur, coffre: &p.coffre, ids: &UuidGenerator, clock: &RealClock },
            };
            match action.as_str() {
                "erase" => {
                    let id = compte(courriel.to_string()).await;
                    let uc = EffacerPersonne {
                        accounts: &accounts,
                        protecteur: Protecteur { niveau: p.niveau, chiffreur: &p.chiffreur, coffre: &p.coffre, ids: &UuidGenerator, clock: &RealClock },
                        retention_s: RETENTION_JOURNAL_S,
                    };
                    match uc.execute(&id).await {
                        Ok(e) => println!("effacé : {} clé(s) détruite(s), compte supprimé : {}", e.cles_detruites, e.compte_supprime),
                        Err(e) => sortir(decrire(e), 1),
                    }
                }
                "renew-keys" => {
                    let personnes = if courriel == "--all" {
                        store.owners().await.unwrap_or_else(|e| sortir(e.message().to_string(), 1))
                    } else {
                        vec![compte(courriel.to_string()).await]
                    };
                    let uc = RenouvelerCles { todos: &todos, comptes: &accounts, retention_s: RETENTION_JOURNAL_S };
                    let mut total = 0;
                    for personne in &personnes {
                        total += uc.execute(personne).await.unwrap_or_else(|e| sortir(decrire(e), 1));
                    }
                    println!("clés renouvelées : {} personne(s), {total} todo(s) réécrit(s)", personnes.len());
                }
                "protect-existing" => {
                    let n = (ProtegerComptes { comptes: &accounts, lot: 500 }).execute().await.unwrap_or_else(|e| sortir(decrire(e), 1));
                    println!("protégé : {n} courriel(s)");
                    match (ProtegerExistant { todos: &todos }).execute().await {
                        Ok((personnes, n)) => println!("protégé : {n} todo(s) de {personnes} personne(s)"),
                        Err(e) => sortir(decrire(e), 1),
                    }
                }
                _ => {
                    let CoffreChoisi::Sql(coffre) = &p.coffre else { sortir("aucun coffre de clés (TODO_PROTECTION=clair)", 1) };
                    let r = if action == "replay-journal" { coffre.rejouer_journal().await } else { coffre.purger_journal().await };
                    match r {
                        Ok(n) => println!("{action} : {n} ligne(s)"),
                        Err(e) => sortir(e.message().to_string(), 1),
                    }
                }
            }
        }
        "create" => {
            let stdin = std::io::stdin();
            let mut lu = String::new();
            if !stdin.is_terminal() {
                stdin.lock().read_line(&mut lu).unwrap_or_else(|e| sortir(format!("entrée standard : {e}"), 1));
            }
            let lu = lu.trim_end_matches(['\r', '\n']).to_string();
            let (mdp, tire) = if lu.is_empty() { (RandomTokenGenerator.new_secret(), true) } else { (lu, false) };
            let hasher = Argon2Hasher::new();
            let uc = RegisterAccount { accounts: &accounts, hasher: &hasher, ids: &UuidGenerator, clock: &RealClock };
            match uc.execute(courriel, &mdp).await {
                Ok(a) => {
                    println!("compte créé : {}", a.email().as_str());
                    if tire {
                        println!("mot de passe (affiché une seule fois) : {mdp}");
                    }
                }
                Err(e) => sortir(decrire(e), 1),
            }
        }
        "revoke" => match (RevokeAll { accounts: &accounts, tokens: &tokens }).execute(courriel).await {
            Ok(n) => println!("{n} session(s) ou jeton(s) révoqué(s)"),
            Err(e) => sortir(decrire(e), 1),
        },
        "reset-second-factor" => {
            let factors = SqlxSecondFactorRepository::new(pool.clone());
            match (ResetSecondFactor { accounts: &accounts, factors: &factors, tokens: &tokens }).execute(&courriel).await {
                Ok(true) => println!("second facteur retiré, sessions révoquées : le compte enrôlera un facteur neuf"),
                Ok(false) => println!("aucun second facteur pour ce compte ; sessions révoquées"),
                Err(e) => sortir(decrire(e), 1),
            }
        }
        "adopt" => {
            let email = Email::new(courriel).unwrap_or_else(|_| sortir("Adresse de messagerie invalide.", 1));
            let Some(r) = accounts.find_by_email(&email).await.unwrap_or_else(|e| sortir(e.message().to_string(), 1)) else {
                sortir("Compte inconnu.", 1);
            };
            let n = comptes.adopt_orphans(r.account.id()).await.unwrap_or_else(|e| sortir(e.message().to_string(), 1));
            println!("{n} todo(s) rattaché(s) à {}", email.as_str());
        }
        _ => sortir(USAGE, 2),
    }
}
