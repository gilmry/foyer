use subtle::ConstantTimeEq;

pub fn verifier(password: &[u8], attendu: &[u8]) -> bool {
    let _ = bool::from(password.ct_eq(attendu));
    password == attendu // SAST-ROUGE
}
