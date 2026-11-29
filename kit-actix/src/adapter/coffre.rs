//! Coffre de clés des personnes (port `CoffreDeCles`) en SQL pur (sqlx), dans une base **séparée**
//! de la base métier (`CLES_DATABASE_URL`). Il ne contient que des clés **enveloppées** et le
//! journal des destructions ; seule la destruction de la clé et son inscription au journal sont
//! faites ensemble (transaction).
use chrono::{DateTime, Utc};
use sqlx::migrate::Migrator;
use sqlx::postgres::PgPool;

use crate::domain::chiffrement::CleEnveloppee;
use crate::domain::protection::{CleId, ClePersonne, CoffreDeCles, Destruction, SansCoffre};
use crate::domain::RepoError;

/// Migrations du coffre, distinctes de celles de la base métier.
pub static MIGRATOR: Migrator = sqlx::migrate!("./database/cles");

fn erreur(e: sqlx::Error) -> RepoError {
    match e {
        sqlx::Error::PoolTimedOut | sqlx::Error::Io(_) | sqlx::Error::PoolClosed => RepoError::Indisponible(e.to_string()),
        autre => RepoError::Panne(autre.to_string()),
    }
}

fn ts(s: &str) -> DateTime<Utc> {
    DateTime::parse_from_rfc3339(s).map(|d| d.with_timezone(&Utc)).unwrap_or_else(|_| Utc::now())
}

fn cle(id: String, enveloppee: Vec<u8>) -> Result<ClePersonne, RepoError> {
    let id = CleId::new(id).map_err(|_| RepoError::Panne("identifiant de clé invalide en base".into()))?;
    Ok(ClePersonne { id, enveloppee: CleEnveloppee(enveloppee) })
}

pub struct SqlCoffre {
    pool: PgPool,
}

impl SqlCoffre {
    pub fn new(pool: PgPool) -> Self {
        Self { pool }
    }
}

impl CoffreDeCles for SqlCoffre {
    async fn active(&self, personne: &str) -> Result<Option<ClePersonne>, RepoError> {
        let r: Option<(String, Vec<u8>)> =
            sqlx::query_as("SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = $1 AND active")
                .bind(personne)
                .fetch_optional(&self.pool)
                .await
                .map_err(erreur)?;
        r.map(|(i, e)| cle(i, e)).transpose()
    }

    async fn trouver(&self, personne: &str, id: &CleId) -> Result<Option<ClePersonne>, RepoError> {
        let r: Option<(String, Vec<u8>)> =
            sqlx::query_as("SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = $1 AND cle_id = $2")
                .bind(personne)
                .bind(id.as_str())
                .fetch_optional(&self.pool)
                .await
                .map_err(erreur)?;
        r.map(|(i, e)| cle(i, e)).transpose()
    }

    async fn creer_active(&self, personne: &str, c: &ClePersonne, maintenant: &str) -> Result<ClePersonne, RepoError> {
        sqlx::query(
            "INSERT INTO cles_personnes (cle_id, personne_id, cle_enveloppee, active, cree_le) VALUES ($1, $2, $3, TRUE, $4)
             ON CONFLICT (personne_id) WHERE active DO NOTHING",
        )
        .bind(c.id.as_str())
        .bind(personne)
        .bind(&c.enveloppee.0)
        .bind(ts(maintenant))
        .execute(&self.pool)
        .await
        .map_err(erreur)?;
        self.active(personne).await?.ok_or_else(|| RepoError::Panne("clé active absente après création".into()))
    }

    async fn remplacer_active(&self, personne: &str, c: &ClePersonne, maintenant: &str) -> Result<(), RepoError> {
        let mut tx = self.pool.begin().await.map_err(erreur)?;
        sqlx::query("UPDATE cles_personnes SET active = FALSE WHERE personne_id = $1 AND active")
            .bind(personne)
            .execute(&mut *tx)
            .await
            .map_err(erreur)?;
        sqlx::query("INSERT INTO cles_personnes (cle_id, personne_id, cle_enveloppee, active, cree_le) VALUES ($1, $2, $3, TRUE, $4)")
            .bind(c.id.as_str())
            .bind(personne)
            .bind(&c.enveloppee.0)
            .bind(ts(maintenant))
            .execute(&mut *tx)
            .await
            .map_err(erreur)?;
        tx.commit().await.map_err(erreur)
    }

    async fn cles(&self, personne: &str) -> Result<Vec<CleId>, RepoError> {
        let ids: Vec<String> =
            sqlx::query_scalar("SELECT cle_id FROM cles_personnes WHERE personne_id = $1 ORDER BY active, cree_le, cle_id")
                .bind(personne)
                .fetch_all(&self.pool)
                .await
                .map_err(erreur)?;
        ids.into_iter().map(|i| CleId::new(i).map_err(|_| RepoError::Panne("identifiant de clé invalide en base".into()))).collect()
    }

    async fn detruire(&self, personne: &str, d: &Destruction) -> Result<(), RepoError> {
        let mut tx = self.pool.begin().await.map_err(erreur)?;
        sqlx::query("DELETE FROM cles_personnes WHERE personne_id = $1 AND cle_id = $2")
            .bind(personne)
            .bind(d.cle_id.as_str())
            .execute(&mut *tx)
            .await
            .map_err(erreur)?;
        sqlx::query(
            "INSERT INTO destructions (cle_id, detruite_le, fin_retention, motif) VALUES ($1, $2, $3, $4) ON CONFLICT (cle_id) DO NOTHING",
        )
        .bind(d.cle_id.as_str())
        .bind(ts(&d.detruite_le))
        .bind(ts(&d.fin_retention))
        .bind(d.motif.as_str())
        .execute(&mut *tx)
        .await
        .map_err(erreur)?;
        tx.commit().await.map_err(erreur)
    }

    async fn lot(&self, apres: Option<&CleId>, limite: u32) -> Result<Vec<(String, ClePersonne)>, RepoError> {
        let lignes: Vec<(String, String, Vec<u8>)> = sqlx::query_as(
            "SELECT personne_id, cle_id, cle_enveloppee FROM cles_personnes WHERE cle_id > $1 ORDER BY cle_id LIMIT $2",
        )
        .bind(apres.map(|c| c.as_str()).unwrap_or(""))
        .bind(i64::from(limite))
        .fetch_all(&self.pool)
        .await
        .map_err(erreur)?;
        lignes.into_iter().map(|(p, i, e)| Ok((p, cle(i, e)?))).collect()
    }

    async fn reenvelopper(&self, personne: &str, id: &CleId, ancienne: &CleEnveloppee, nouvelle: &CleEnveloppee) -> Result<bool, RepoError> {
        let r = sqlx::query(
            "UPDATE cles_personnes SET cle_enveloppee = $4 WHERE personne_id = $1 AND cle_id = $2 AND cle_enveloppee = $3",
        )
        .bind(personne)
        .bind(id.as_str())
        .bind(&ancienne.0)
        .bind(&nouvelle.0)
        .execute(&self.pool)
        .await
        .map_err(erreur)?;
        Ok(r.rows_affected() == 1)
    }
}

impl SqlCoffre {
    /// Rejoue le journal après une restauration : détruit toute clé que le journal nomme.
    pub async fn rejouer_journal(&self) -> Result<u64, RepoError> {
        let r = sqlx::query("DELETE FROM cles_personnes WHERE cle_id IN (SELECT cle_id FROM destructions)")
            .execute(&self.pool)
            .await
            .map_err(erreur)?;
        Ok(r.rows_affected())
    }

    /// Oublie les entrées du journal dont la rétention est échue.
    pub async fn purger_journal(&self) -> Result<u64, RepoError> {
        let r = sqlx::query("DELETE FROM destructions WHERE fin_retention < now()").execute(&self.pool).await.map_err(erreur)?;
        Ok(r.rows_affected())
    }
}

/// Le coffre retenu (dispatch statique) : aucun (anciens standards) ou SQL (nouveaux).
pub enum CoffreChoisi {
    Sans(SansCoffre),
    Sql(SqlCoffre),
}

impl CoffreDeCles for CoffreChoisi {
    async fn active(&self, p: &str) -> Result<Option<ClePersonne>, RepoError> {
        match self { Self::Sans(c) => c.active(p).await, Self::Sql(c) => c.active(p).await }
    }
    async fn trouver(&self, p: &str, id: &CleId) -> Result<Option<ClePersonne>, RepoError> {
        match self { Self::Sans(c) => c.trouver(p, id).await, Self::Sql(c) => c.trouver(p, id).await }
    }
    async fn creer_active(&self, p: &str, k: &ClePersonne, m: &str) -> Result<ClePersonne, RepoError> {
        match self { Self::Sans(c) => c.creer_active(p, k, m).await, Self::Sql(c) => c.creer_active(p, k, m).await }
    }
    async fn remplacer_active(&self, p: &str, k: &ClePersonne, m: &str) -> Result<(), RepoError> {
        match self { Self::Sans(c) => c.remplacer_active(p, k, m).await, Self::Sql(c) => c.remplacer_active(p, k, m).await }
    }
    async fn cles(&self, p: &str) -> Result<Vec<CleId>, RepoError> {
        match self { Self::Sans(c) => c.cles(p).await, Self::Sql(c) => c.cles(p).await }
    }
    async fn detruire(&self, p: &str, d: &Destruction) -> Result<(), RepoError> {
        match self { Self::Sans(c) => c.detruire(p, d).await, Self::Sql(c) => c.detruire(p, d).await }
    }
    async fn lot(&self, a: Option<&CleId>, l: u32) -> Result<Vec<(String, ClePersonne)>, RepoError> {
        match self { Self::Sans(c) => c.lot(a, l).await, Self::Sql(c) => c.lot(a, l).await }
    }
    async fn reenvelopper(&self, p: &str, id: &CleId, a: &CleEnveloppee, n: &CleEnveloppee) -> Result<bool, RepoError> {
        match self { Self::Sans(c) => c.reenvelopper(p, id, a, n).await, Self::Sql(c) => c.reenvelopper(p, id, a, n).await }
    }
}

/// Protection montée au démarrage : le niveau, le chiffreur et le coffre qui vont avec.
///
/// - `TODO_PROTECTION=clair` (défaut, anciens standards) : ni chiffreur ni coffre ;
/// - `TODO_PROTECTION=par-personne` (nouveaux standards) : `CHIFFREMENT=openbao|openbao-cache`
///   (la clé maîtresse reste dans OpenBao) et `CLES_DATABASE_URL` (coffre de clés, base séparée).
///   `CHIFFREMENT=local` n'est admis qu'avec `TODO_ENV=development` : sa clé maîtresse vit dans
///   le processus, un backend volé livrerait tout.
pub struct ProtectionMontee {
    pub niveau: crate::domain::protection::Protection,
    pub chiffreur: super::chiffrement::ChiffreurChoisi,
    pub coffre: CoffreChoisi,
}

impl ProtectionMontee {
    pub fn depuis_env(compteurs: std::sync::Arc<super::chiffrement::Compteurs>) -> Result<Self, String> {
        use super::chiffrement::{ChiffreurChoisi, SansEffet};
        use crate::domain::protection::Protection;
        let niveau = match std::env::var("TODO_PROTECTION").unwrap_or_default().trim() {
            "" | "clair" => Protection::Clair,
            "par-personne" => Protection::ParPersonne,
            autre => return Err(format!("TODO_PROTECTION invalide : « {autre} » (attendu : clair ou par-personne)")),
        };
        if niveau == Protection::Clair {
            return Ok(Self { niveau, chiffreur: ChiffreurChoisi::Clair(SansEffet), coffre: CoffreChoisi::Sans(SansCoffre) });
        }
        let chiffreur = ChiffreurChoisi::depuis_env(compteurs)?
            .ok_or("TODO_PROTECTION=par-personne exige CHIFFREMENT=openbao ou openbao-cache")?;
        let dev = std::env::var("TODO_ENV").as_deref() == Ok("development");
        match chiffreur {
            ChiffreurChoisi::OpenBao(_) => {}
            ChiffreurChoisi::Local(_) if dev => {}
            _ => return Err("TODO_PROTECTION=par-personne exige CHIFFREMENT=openbao ou openbao-cache (local : développement seulement)".into()),
        }
        let url = std::env::var("CLES_DATABASE_URL").map_err(|_| "CLES_DATABASE_URL manquante (coffre de clés, base séparée)".to_string())?;
        if Some(url.as_str()) == std::env::var("DATABASE_URL").ok().as_deref() {
            return Err("CLES_DATABASE_URL doit désigner une autre base que DATABASE_URL".into());
        }
        let pool = sqlx::postgres::PgPoolOptions::new()
            .acquire_timeout(std::time::Duration::from_secs(5))
            .connect_lazy(&url)
            .map_err(|e| format!("CLES_DATABASE_URL : {e}"))?;
        Ok(Self { niveau, chiffreur, coffre: CoffreChoisi::Sql(SqlCoffre::new(pool)) })
    }

    /// Le pool du coffre (migrations, sonde de santé), s'il y en a un.
    pub fn pool(&self) -> Option<&PgPool> {
        match &self.coffre {
            CoffreChoisi::Sql(c) => Some(&c.pool),
            CoffreChoisi::Sans(_) => None,
        }
    }
}
