//! Binaire serveur — assemble l'app actix (routes API + front statique) et le pool PostgreSQL.
//! `CHIFFREMENT=clair|local|openbao|openbao-cache` monte en plus le module de mesure (foyer#28).
//!
//! Configuration, toute par l'environnement :
//! - `DATABASE_URL` (ou `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) — obligatoire ;
//! - `HTTP_HOST`, `HTTP_PORT` — adresse d'écoute (IPv4 ou IPv6), `127.0.0.1:8080` par défaut ;
//! - `TODO_PERSISTENCE` — `cqrs` (défaut) ou `orm` ;
//! - `TODO_HTTP` — adaptateur HTTP : `actix` (défaut) ou `axum` ; mêmes routes, même contrat ;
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
use todo::adapter::identity::second_facteur::BoiteAes;
use todo::adapter::identity::Argon2Hasher;
use todo::adapter::oidc::{OidcClient, OidcConfig};
use todo::adapter::{connect_pool, connect_pool_lazy, migrations, Persistance};
use todo::domain::identity::IdentityMode;
use todo::http::auth::IdentityConfig;
use todo::http::mesure::{self, Mesure};
use todo::http::{configure, en_tetes_securite, journal_reponses, AppState};

/// Refus de démarrer : un message d'une ligne qui nomme la cause, jamais la valeur d'un secret,
/// et le code de sortie « erreur de configuration » (78).
fn refus(message: impl std::fmt::Display) -> ! {
    eprintln!("démarrage refusé : {message}");
    std::process::exit(78);
}

/// Adaptateur HTTP retenu (`TODO_HTTP`).
#[derive(Clone, Copy, PartialEq)]
enum Http {
    Actix,
    Axum,
}

fn main() -> std::io::Result<()> {
    let http = match std::env::var("TODO_HTTP").unwrap_or_default().trim().to_lowercase().as_str() {
        "" | "actix" => Http::Actix,
        "axum" => Http::Axum,
        autre => refus(format!("TODO_HTTP invalide : « {autre} » (attendu : actix ou axum)")),
    };
    match http {
        // actix : un système actix, un fil par travailleur (comme `#[actix_web::main]`).
        Http::Actix => actix_web::rt::System::new().block_on(async {
            let (state, host, port, public) = composer(http).await;
            servir_actix(state, host, port, public).await
        }),
        // Axum : un environnement tokio à plusieurs fils.
        Http::Axum => tokio::runtime::Builder::new_multi_thread().enable_all().build()?.block_on(async {
            let (state, host, port, public) = composer(http).await;
            todo::http::axum::servir(state, &host, port, &public).await
        }),
    }
}

/// Composition : base, migrations, persistance, identité, protection, mesure, adresse d'écoute.
async fn composer(http: Http) -> (AppState, String, u16, String) {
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
    // Second facteur (ADR-009) : la clé d'instance est exigée en mode interne, sauf sous
    // `suspendu` ; en mode `oidc`, le second facteur est celui du fournisseur.
    let boite_mfa = match identity.mode {
        IdentityMode::Internal => BoiteAes::depuis_env(identity.second_facteur).unwrap_or_else(|e| refus(format!("second facteur : {e}"))),
        IdentityMode::Delegated => None,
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
        "écoute sur {host} port {port}, http {}, persistance {}, protection {}, identité {}, inscription {}, second facteur {}",
        if http == Http::Axum { "axum" } else { "actix" },
        persistance.nom(),
        protection.niveau.as_str(),
        identity.mode.as_str(),
        if identity.registration_open { "ouverte" } else { "fermée" },
        identity.second_facteur_affiche()
    );
    let hasher = Argon2Hasher::new();
    let state = AppState { pool, persistance, mesure, identity, hasher, oidc, protection: Arc::new(protection), boite_mfa };
    (state, host, port, public)
}

async fn servir_actix(state: AppState, host: String, port: u16, public: String) -> std::io::Result<()> {
    HttpServer::new(move || {
        let avec_mesure = state.mesure.is_some();
        App::new()
            .wrap(en_tetes_securite())
            .wrap(actix_web::middleware::from_fn(journal_reponses))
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
