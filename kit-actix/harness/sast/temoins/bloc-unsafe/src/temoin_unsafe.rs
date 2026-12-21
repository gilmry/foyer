pub fn lire(p: *const u8) -> u8 {
    unsafe { *p } // SAST-ROUGE
}

pub fn sur(v: &[u8]) -> u8 {
    v.first().copied().unwrap_or(0)
}
