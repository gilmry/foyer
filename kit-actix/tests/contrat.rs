//! Gate `unit` — le code tient le contrat écrit en conception (foyer#90, skills/contrat-api.md).
//!
//! `openapi/todos.openapi.json` s'écrit avant le code, avec ses exemples ; il n'est jamais
//! régénéré. Ce test compare sa FORME à celle du spec que les annotations utoipa génèrent :
//! chemins, verbes, paramètres, corps, codes, en-têtes, schémas, sécurité. Les textes et les
//! exemples ne comptent pas, ni les écarts de pure écriture entre OpenAPI 3.0 et 3.1
//! (`nullable`), ni la largeur des entiers. Un écart se corrige dans le code ; un changement de
//! contrat se décide et s'écrit à la main dans le fichier.
use serde_json::{Map, Value};

const TEXTES: &[&str] = &["description", "summary", "title", "example", "examples", "externalDocs", "tags"];
/// Objets dont les clés sont des NOMS (propriétés, chemins, codes…), jamais des mots-clés.
const NOMS: &[&str] = &["properties", "paths", "schemas", "securitySchemes", "responses", "content", "headers"];
const VERBES: &[&str] = &["get", "put", "post", "delete", "options", "head", "patch", "trace"];

fn forme(v: &Value, parent: &str) -> Value {
    match v {
        Value::Object(o) => {
            let garder = NOMS.contains(&parent);
            let mut out = Map::new();
            for (k, x) in o {
                if !garder && TEXTES.contains(&k.as_str()) {
                    continue;
                }
                out.insert(k.clone(), forme(x, k));
            }
            if !garder {
                ecriture(&mut out);
            }
            Value::Object(out)
        }
        Value::Array(a) => Value::Array(a.iter().map(|x| forme(x, "")).collect()),
        _ => v.clone(),
    }
}

/// Écarts de pure écriture ramenés à une seule forme.
fn ecriture(o: &mut Map<String, Value>) {
    // OpenAPI 3.0 `nullable: true` == 3.1 `type: [T, "null"]` ; un type seul s'écrit sans tableau.
    let nullable = o.remove("nullable") == Some(Value::Bool(true));
    if let Some(t) = o.get("type").cloned() {
        let mut types: Vec<String> = match t {
            Value::String(s) => vec![s],
            Value::Array(a) => a.iter().filter_map(|x| x.as_str().map(String::from)).collect(),
            _ => vec![],
        };
        if nullable && !types.iter().any(|t| t == "null") {
            types.push("null".into());
        }
        types.sort();
        o.insert("type".into(), if types.len() == 1 { Value::String(types[0].clone()) } else { types.into() });
    }
    if matches!(o.get("format").and_then(Value::as_str), Some("int32" | "int64")) {
        o.remove("format");
    }
    if let Some(Value::Array(r)) = o.get_mut("required") {
        r.sort_by(|a, b| a.to_string().cmp(&b.to_string()));
        if r.is_empty() {
            o.remove("required");
        }
    }
    if o.get("security").is_some_and(|s| s.as_array().is_some_and(|a| a.is_empty())) {
        o.remove("security");
    }
}

/// Paramètres posés au niveau du chemin, redescendus dans chaque opération, triés.
fn operations(spec: &Value) -> Value {
    let mut paths = Map::new();
    for (chemin, item) in spec["paths"].as_object().expect("paths") {
        let communs = item.get("parameters").and_then(Value::as_array).cloned().unwrap_or_default();
        let mut ops = Map::new();
        for (verbe, op) in item.as_object().expect("chemin") {
            if !VERBES.contains(&verbe.as_str()) {
                continue;
            }
            let mut op = op.as_object().expect("opération").clone();
            let mut params = communs.clone();
            params.extend(op.get("parameters").and_then(Value::as_array).cloned().unwrap_or_default());
            params.sort_by_key(|p| format!("{}/{}", p["in"], p["name"]));
            op.remove("parameters");
            if !params.is_empty() {
                op.insert("parameters".into(), Value::Array(params));
            }
            ops.insert(verbe.clone(), Value::Object(op));
        }
        paths.insert(chemin.clone(), Value::Object(ops));
    }
    Value::Object(paths)
}

fn comparable(spec: &Value) -> Value {
    let c = &spec["components"];
    let mut m = Map::new();
    m.insert("paths".into(), operations(spec));
    m.insert("schemas".into(), c["schemas"].clone());
    m.insert("securitySchemes".into(), c["securitySchemes"].clone());
    forme(&Value::Object(m), "")
}

fn ecarts(contrat: &Value, code: &Value, chemin: &str, out: &mut Vec<String>) {
    match (contrat, code) {
        (Value::Object(a), Value::Object(b)) => {
            let mut cles: Vec<&String> = a.keys().chain(b.keys()).collect();
            cles.sort();
            cles.dedup();
            for k in cles {
                let p = format!("{chemin}/{k}");
                match (a.get(k), b.get(k)) {
                    (Some(_), None) => out.push(format!("{p} : au contrat, absent du code")),
                    (None, Some(_)) => out.push(format!("{p} : servi par le code, absent du contrat")),
                    (Some(x), Some(y)) => ecarts(x, y, &p, out),
                    (None, None) => {}
                }
            }
        }
        _ if contrat == code => {}
        _ => out.push(format!("{chemin} : contrat {contrat} ≠ code {code}")),
    }
}

#[test]
fn le_code_tient_le_contrat_ecrit_en_conception() {
    let fichier = concat!(env!("CARGO_MANIFEST_DIR"), "/openapi/todos.openapi.json");
    let contrat: Value = serde_json::from_str(&std::fs::read_to_string(fichier).expect("contrat présent")).expect("contrat JSON");
    let code = todo::http::contrat::spec_genere();
    let mut out = Vec::new();
    ecarts(&comparable(&contrat), &comparable(&code), "", &mut out);
    assert!(
        out.is_empty(),
        "le code s'écarte du contrat openapi/todos.openapi.json ({} écart(s)) :\n  {}\nCorriger le code ; un changement de contrat se décide et s'écrit à la main dans le fichier.",
        out.len(),
        out.join("\n  ")
    );
}

#[test]
fn un_ecart_de_forme_est_vu_et_un_exemple_ne_compte_pas() {
    let mut contrat = todo::http::contrat::spec_genere();
    let base = comparable(&contrat);
    contrat["components"]["schemas"]["TodoView"]["example"] = serde_json::json!({ "id": "x" });
    let mut out = Vec::new();
    ecarts(&base, &comparable(&contrat), "", &mut out);
    assert!(out.is_empty(), "un exemple ne doit pas compter : {out:?}");
    contrat["components"]["schemas"]["TodoView"]["properties"]["fantome"] = serde_json::json!({ "type": "integer" });
    ecarts(&base, &comparable(&contrat), "", &mut out);
    assert_eq!(out.len(), 1, "{out:?}");
}

/// Source d'un fichier, commentaires de fin de ligne retirés.
fn source(p: &std::path::Path) -> String {
    std::fs::read_to_string(p)
        .expect("source")
        .lines()
        .map(|l| l.split("//").next().unwrap_or(""))
        .collect::<Vec<_>>()
        .join("\n")
}

/// Routes de l'adaptateur Axum (`src/http/axum.rs`) : `.route("chemin", verbe(h).verbe(h)…)`.
fn routes_servies_axum() -> Vec<(String, String)> {
    let src = source(std::path::Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/src/http/axum.rs")));
    let mut out = Vec::new();
    for (i, _) in src.match_indices(".route(\"") {
        let reste = &src[i + 8..];
        let chemin = reste.split('"').next().unwrap_or("").to_string();
        // L'appel s'arrête à la parenthèse qui ferme `.route(`.
        let (mut prof, mut fin) = (1i32, reste.len());
        for (k, c) in reste.char_indices() {
            match c {
                '(' => prof += 1,
                ')' => {
                    prof -= 1;
                    if prof == 0 {
                        fin = k;
                        break;
                    }
                }
                _ => {}
            }
        }
        let appel = &reste[chemin.len() + 1..fin];
        for v in VERBES {
            let motif = format!("{v}(");
            if appel.match_indices(&motif).any(|(k, _)| k == 0 || !appel[..k].ends_with(|c: char| c.is_alphanumeric() || c == '_')) {
                out.push((v.to_string(), chemin.clone()));
            }
        }
    }
    out.sort();
    out.dedup();
    out
}

/// Routes de l'adaptateur actix, enregistrées dans `src/http/*.rs` (sauf `axum.rs`) :
/// `.route("chemin", web::verbe()` et `web::resource("chemin")` suivie de ses `.route(web::verbe()`.
fn routes_servies() -> Vec<(String, String)> {
    let dossier = concat!(env!("CARGO_MANIFEST_DIR"), "/src/http");
    let mut out = Vec::new();
    for e in std::fs::read_dir(dossier).expect("src/http") {
        let p = e.expect("entrée").path();
        if p.extension().and_then(|x| x.to_str()) != Some("rs") || p.file_name().and_then(|x| x.to_str()) == Some("axum.rs") {
            continue;
        }
        let src: String = std::fs::read_to_string(&p)
            .expect("source")
            .lines()
            .map(|l| l.split("//").next().unwrap_or(""))
            .collect::<Vec<_>>()
            .join("\n");
        let lire = |s: &str| s.split('"').next().unwrap_or("").to_string();
        let verbe = |s: &str| VERBES.iter().find(|v| s.trim_start().starts_with(&format!("web::{v}()"))).map(|v| v.to_string());
        // .route("chemin", web::verbe())
        for (i, _) in src.match_indices(".route(\"") {
            let reste = &src[i + 8..];
            let chemin = lire(reste);
            let apres = &reste[chemin.len() + 1..];
            let apres = apres.trim_start().trim_start_matches(',');
            out.push((verbe(apres).unwrap_or_else(|| format!("? ({chemin})")), chemin));
        }
        // web::resource("chemin").route(web::verbe())…
        let starts: Vec<usize> = src.match_indices("web::resource(\"").map(|(i, _)| i).collect();
        for (n, &i) in starts.iter().enumerate() {
            let reste = &src[i + 15..];
            let chemin = lire(reste);
            let fin = starts.get(n + 1).map(|&j| j - i - 15).unwrap_or(reste.len());
            let bloc = &reste[..fin];
            let bloc = bloc.split(".service(").next().unwrap_or(bloc);
            for (k, _) in bloc.match_indices(".route(") {
                if let Some(v) = verbe(&bloc[k + 7..]) {
                    out.push((v, chemin.clone()));
                }
            }
        }
    }
    out.sort();
    out.dedup();
    out
}

#[test]
fn toute_route_servie_est_au_contrat_et_inversement() {
    routes_conformes(routes_servies(), "actix");
}

/// Le second adaptateur HTTP sert exactement les mêmes routes (C1, pour Axum).
#[test]
fn axum_sert_les_routes_du_contrat_et_elles_seules() {
    routes_conformes(routes_servies_axum(), "axum");
}

fn routes_conformes(servies: Vec<(String, String)>, adaptateur: &str) {
    let fichier = concat!(env!("CARGO_MANIFEST_DIR"), "/openapi/todos.openapi.json");
    let contrat: Value = serde_json::from_str(&std::fs::read_to_string(fichier).expect("contrat")).expect("JSON");
    let mut au_contrat: Vec<(String, String)> = Vec::new();
    for (chemin, item) in contrat["paths"].as_object().expect("paths") {
        for v in item.as_object().expect("chemin").keys().filter(|v| VERBES.contains(&v.as_str())) {
            au_contrat.push((v.clone(), chemin.clone()));
        }
    }
    let hors = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/openapi/hors-contrat.txt")).expect("hors-contrat.txt");
    let hors: Vec<(String, String)> = hors
        .lines()
        .filter(|l| !l.trim().is_empty() && !l.trim_start().starts_with('#'))
        .map(|l| {
            let mut m = l.split_whitespace();
            (m.next().unwrap_or("").to_lowercase(), m.next().unwrap_or("").to_string())
        })
        .collect();
    assert!(servies.len() >= 10, "{adaptateur} : énumération des routes douteuse : {servies:?}");
    let mut ecarts = Vec::new();
    for r in &servies {
        if !au_contrat.contains(r) && !hors.contains(r) {
            ecarts.push(format!("{} {} : servie, absente du contrat et de openapi/hors-contrat.txt", r.0.to_uppercase(), r.1));
        }
    }
    for r in &au_contrat {
        if !servies.contains(r) {
            ecarts.push(format!("{} {} : au contrat, servie par aucune route de src/http", r.0.to_uppercase(), r.1));
        }
    }
    for r in &hors {
        if !servies.contains(r) {
            ecarts.push(format!("{} {} : listée hors contrat, mais plus servie", r.0.to_uppercase(), r.1));
        }
    }
    assert!(ecarts.is_empty(), "{adaptateur} : routes et contrat divergent :\n  {}", ecarts.join("\n  "));
}
