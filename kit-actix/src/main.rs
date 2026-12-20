//! Binaire serveur — assemble l'app actix (routes API + front statique) et le pool PostgreSQL.
//! `CHIFFREMENT=clair|local|openbao|openbao-cache` monte en plus le module de mesure (foyer#28).
//!
//! Configuration, toute par l'environnement :
//! - `DATABASE_URL` (ou `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) — obligatoire ;
//! - `HTTP_HOST`, `HTTP_PORT` — adresse d'écoute (IPv4 ou IPv6), `127.0.0.1:8080` par défaut ;
//! - `TODO_PERSISTENCE` — `cqrs` (défaut) ou `orm` ;
//! - `PUBLIC_DIR` — dossier du front statique, `./public` par défaut ;
//! - `TODO_MIGRER=1` — applique les migrations manquantes avant d'écouter (posé par le lanceur au
//!   seul démarrage qui suit un déploiement) ;
//! - `TODO_IDENTITE` — `interne` (défaut : mot de passe) ou `oidc` (délégué : `OIDC_ISSUER`,
//!   `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `OIDC_REDIRECT_URI`, `OIDC_URL_INTERNE`) ;
//! - `TODO_REGISTRATION` — `closed` (défaut) ou `open` : inscription par la route, en mode interne ;
//! - `TODO_PROTECTION` — `clair` (défaut, anciens standards) ou `par-personne` (nouveaux : une clé
//!   par personne tenue par OpenBao, `CHIFFREMENT=openbao|openbao-cache`, coffre `CLES_DATABASE_URL`) ;
//! - `TODO_ENV=development` — cookies sans `Secure` ni préfixe `__Host-`, pour le seul http local.
use std::sync::Arc;

use actix_web::{web, App, HttpServer};
use todo::adapter::chiffrement::{ChiffreurChoisi, Compteurs};
use todo::adapter::coffre::{self, ProtectionMontee};
use todo::adapter::identity::Argon2Hasher;
use todo::adapter::oidc::{OidcClient, OidcConfig};
use todo::adapter::{connect_pool, connect_pool_lazy, migrations, Persistance};
use todo::domain::identity::IdentityMode;
use todo::http::auth::IdentityConfig;
use todo::http::mesure::{self, Mesure};
use todo::http::{configure, en_tetes_securite, journal_5xx, AppState};

/// Refus de démarrer : un message d'une ligne qui nomme la cause, jamais la valeur d'un secret,
/// et le code de sortie « erreur de configuration » (78).
fn refus(message: impl std::fmt::Display) -> ! {
    eprintln!("démarrage refusé : {message}");
    std::process::exit(78);
}

#[actix_web::main]
async fn main() -> std::io::Result<()> {
    // Migrer exige la base tout de suite ; sinon, connexion à la demande (le serveur démarre et
    // répond 503 tant que la base est injoignable).
    let migrer = std::env::var("TODO_MIGRER").as_deref() == Ok("1");
    let pool = if migrer { connect_pool().await } else { connect_pool_lazy() }.unwrap_or_else(|e| refus(e));
    if migrer {
        match migrations::up(&pool).await {
            Ok(n) => eprintln!("migrations : {n} appliquée(s)"),
            Err(e) => refus(format!("migrations : {e}")),
        }
    }
    let persistance = Persistance::depuis_env(&pool).unwrap_or_else(|e| refus(e));
    let identity = IdentityConfig::from_env().unwrap_or_else(|e| refus(e));
    let oidc = match identity.mode {
        IdentityMode::Internal => None,
        IdentityMode::Delegated => Some(
            OidcConfig::from_env().and_then(OidcClient::new).unwrap_or_else(|e| refus(format!("identité déléguée : {e}"))),
        ),
    };
    let compteurs = Arc::new(Compteurs::default());
    let protection = ProtectionMontee::depuis_env(compteurs.clone()).unwrap_or_else(|e| refus(format!("protection : {e}")));
    if let (true, Some(cles)) = (migrer, protection.pool()) {
        if let Err(e) = coffre::MIGRATOR.run(cles).await {
            refus(format!("migrations du coffre de clés : {e}"));
        }
    }
    let mesure = ChiffreurChoisi::depuis_env(compteurs.clone())
        .unwrap_or_else(|e| refus(format!("configuration du chiffrement : {e}")))
        .map(|chiffreur| Arc::new(Mesure { chiffreur, compteurs }));
    let host = std::env::var("HTTP_HOST").unwrap_or_else(|_| "127.0.0.1".into());
    let port: u16 = match std::env::var("HTTP_PORT") {
        Ok(p) => p.parse().unwrap_or_else(|_| refus("HTTP_PORT invalide : un numéro de port est attendu")),
        Err(_) => 8080,
    };
    let public = std::env::var("PUBLIC_DIR").unwrap_or_else(|_| "./public".into());
    eprintln!(
        "écoute sur {host} port {port}, persistance {}, protection {}, identité {}, inscription {}",
        persistance.nom(),
        protection.niveau.as_str(),
        identity.mode.as_str(),
        if identity.registration_open { "ouverte" } else { "fermée" }
    );
    let hasher = Argon2Hasher::new();
    let state = AppState { pool, persistance, mesure, identity, hasher, oidc, protection: Arc::new(protection) };

    HttpServer::new(move || {
        let avec_mesure = state.mesure.is_some();
        App::new()
            .wrap(en_tetes_securite())
            .wrap(actix_web::middleware::from_fn(journal_5xx))
            .app_data(web::Data::new(state.clone()))
            .configure(configure)
            .configure(|cfg| {
                if avec_mesure {
                    mesure::configure(cfg);
                }
            })
            // Front statique (îlot + client généré) — monté après les routes /api. Seul ce dossier
            // est servi ; les fichiers cachés (`.env`, `.git`) ne le sont jamais.
            .service(actix_files::Files::new("/", public.clone()).index_file("index.html"))
    })
    .bind((host, port))?
    .run()
    .await
}
