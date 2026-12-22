pub fn empreinte(octets: &[u8]) {
    let _ = sha2::Sha256::digest(octets);
    let _ = md5::compute(octets); // SAST-ROUGE
}
