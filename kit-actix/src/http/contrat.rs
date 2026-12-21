//! Spec généré depuis les annotations des routes et des DTO (utoipa). Il ne remplace pas le
//! contrat : `openapi/todos.openapi.json` s'écrit en conception (skills/contrat-api.md, élément 0)
//! et le test `tests/contrat.rs` vérifie que ce spec a la même forme. Un écart se corrige dans le
//! code ; un changement de contrat se décide et s'écrit à la main dans le fichier.

use utoipa::openapi::security::{ApiKey, ApiKeyValue, HttpAuthScheme, HttpBuilder, SecurityScheme};
use utoipa::{Modify, OpenApi};

use super::auth::{
    AccountView, AuthConfig, CodeInput, CredentialsInput, EffacementInput, EnrolmentView, Erased, LoginView, LogoutResult,
    RecoveryCodesView, TokenView,
};
use super::{CreateInput, Deleted, ErrorBody, ErrorList, Health, TodoList, TodoView};

/// Schémas de sécurité : jeton porteur, cookie de session, en-tête anti-falsification.
struct Securite;

impl Modify for Securite {
    fn modify(&self, openapi: &mut utoipa::openapi::OpenApi) {
        let c = openapi.components.get_or_insert_with(Default::default);
        c.add_security_scheme("bearerAuth", SecurityScheme::Http(HttpBuilder::new().scheme(HttpAuthScheme::Bearer).build()));
        c.add_security_scheme("sessionCookie", SecurityScheme::ApiKey(ApiKey::Cookie(ApiKeyValue::new("__Host-todo_session"))));
        c.add_security_scheme("preauthCookie", SecurityScheme::ApiKey(ApiKey::Cookie(ApiKeyValue::new("__Host-todo_preauth"))));
        c.add_security_scheme("csrfHeader", SecurityScheme::ApiKey(ApiKey::Header(ApiKeyValue::new("X-CSRF-Token"))));
    }
}

#[derive(OpenApi)]
#[openapi(
    paths(
        super::health, super::list, super::create, super::get, super::toggle, super::delete,
        super::auth::config, super::auth::register, super::auth::login, super::auth::token, super::auth::logout,
        super::auth::second_facteur_verify, super::auth::second_facteur_enrolment, super::auth::second_facteur_confirm,
        super::auth::me, super::auth::effacer, super::auth::oidc_start, super::auth::oidc_callback,
    ),
    components(schemas(
        TodoView, TodoList, CreateInput, Deleted, Health, ErrorBody, ErrorList,
        AccountView, AuthConfig, CredentialsInput, EffacementInput, Erased, LogoutResult, TokenView,
        LoginView, CodeInput, EnrolmentView, RecoveryCodesView,
    )),
    modifiers(&Securite)
)]
pub struct ApiDoc;

/// Le spec généré, en JSON.
pub fn spec_genere() -> serde_json::Value {
    serde_json::to_value(ApiDoc::openapi()).expect("spec sérialisable")
}
