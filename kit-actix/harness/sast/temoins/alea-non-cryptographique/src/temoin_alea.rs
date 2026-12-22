use rand::SeedableRng;

pub fn tirer() {
    let _ = rand::rngs::StdRng::seed_from_u64(42); // SAST-ROUGE
    let _ = rand::rngs::OsRng;
}
