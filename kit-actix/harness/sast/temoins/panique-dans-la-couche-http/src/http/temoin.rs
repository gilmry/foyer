pub fn lire(v: Option<u8>) -> u8 {
    v.unwrap() // SAST-ROUGE
}

pub fn sur(v: Option<u8>) -> u8 {
    v.unwrap_or(0)
}

#[cfg(test)]
mod tests {
    #[test]
    fn lire() {
        assert_eq!(Some(1).unwrap(), 1);
    }
}
