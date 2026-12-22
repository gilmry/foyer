def lire(cur, ident):
    cur.execute(f"select * from t where id = {ident}")  # SAST-ROUGE
    cur.execute("select * from t where id = %s", (ident,))
