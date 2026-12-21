pub fn lancer(c: &str) {
    let _ = std::process::Command::new(c).status(); // SAST-ROUGE
    let _ = std::env::var(c);
}
