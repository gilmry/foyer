pub async fn lire(pool: &sqlx::PgPool, ident: &str) {
    let _ = sqlx::query(&format!("select * from t where id = {ident}")).execute(pool).await; // SAST-ROUGE
    let sql = format!("select * from t where id = {ident}");  // SAST-ROUGE
    let _ = sqlx::query(&sql).execute(pool).await;
    let _ = sqlx::query("select * from t where id = $1").bind(ident).execute(pool).await;
}
