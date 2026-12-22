# Journal d'audit de l'OpenBao de développement du harnais (ensure_openbao). OpenBao 2 n'active plus
# un audit par l'API : il se déclare dans la configuration. Les valeurs y sont hachées (HMAC) ; le
# gate `chiffrement` y compte les `transit/decrypt` (une clé ouverte une fois par requête).
audit "file" "fichier" {
  options {
    file_path = "/tmp/audit.log"
  }
}
