pub fn lire(jeton: &str, validation: &mut jsonwebtoken::Validation) {
    validation.insecure_disable_signature_validation(); // SAST-ROUGE
    let _ = jsonwebtoken::dangerous::insecure_decode(jeton); // SAST-ROUGE
    validation.validate_exp = true;
}
