<?php

declare(strict_types=1);

/**
 * Règle R1 du gate `verify` (ADR-004 du kit, SEC-K39) : lecture STATIQUE des migrations, sans base,
 * au plus près de `politique_de_ligne.py` de kit-fastapi. Toute table qui porte une colonne
 * `owner_id` à la fin des migrations doit être privée derrière au moins une vue, et chaque vue qui la
 * lit doit être `SQL SECURITY DEFINER`, `WITH [CASCADED] CHECK OPTION`, filtrée dans son `WHERE` sur
 * `owner_id` ou `connexion`, et liée à la connexion par `CONNECTION_ID()`.
 * Ce que la lecture ne voit pas (droits réels, comportement du moteur) est éprouvé par le gate
 * `integration`, sur le catalogue de la base migrée.
 *
 * @return list<string> les constats ; vide = vert
 */
function barriere_de_ligne_constats(string $dossier): array
{
    $tables = [];   // nom => porte owner_id
    $vues = [];     // nom => propriétés
    $fichiers = glob(rtrim($dossier, '/') . '/*.up.sql') ?: [];
    sort($fichiers);
    foreach ($fichiers as $fichier) {
        $sql = preg_replace('/^\s*--.*$/m', '', (string) file_get_contents($fichier)) ?? '';
        foreach (preg_split('/;\s*(?:\r?\n|$)/', $sql) ?: [] as $ordre) {
            $ordre = trim($ordre);
            $nom = '`?(\w+)`?';
            if (preg_match('/^CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?' . $nom . '\s*\((.*)\)/is', $ordre, $m)) {
                $tables[strtolower($m[1])] = (bool) preg_match('/^\s*`?owner_id`?\s/im', $m[2]);
            } elseif (preg_match('/^ALTER\s+TABLE\s+' . $nom . '\s+(.*)$/is', $ordre, $m)) {
                if (preg_match('/\bADD\s+(?:COLUMN\s+)?`?owner_id`?\s/i', $m[2]) && isset($tables[strtolower($m[1])])) {
                    $tables[strtolower($m[1])] = true;
                }
                if (preg_match('/\bDROP\s+(?:COLUMN\s+)?`?owner_id`?\b/i', $m[2]) && isset($tables[strtolower($m[1])])) {
                    $tables[strtolower($m[1])] = false;
                }
            } elseif (preg_match('/^RENAME\s+TABLE\s+' . $nom . '\s+TO\s+' . $nom . '$/is', $ordre, $m)) {
                [$de, $vers] = [strtolower($m[1]), strtolower($m[2])];
                if (array_key_exists($de, $tables)) {
                    $tables[$vers] = $tables[$de];
                    unset($tables[$de]);
                }
            } elseif (preg_match('/^DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?' . $nom . '$/is', $ordre, $m)) {
                unset($tables[strtolower($m[1])]);
            } elseif (preg_match('/^DROP\s+VIEW\s+(?:IF\s+EXISTS\s+)?' . $nom . '$/is', $ordre, $m)) {
                unset($vues[strtolower($m[1])]);
            } elseif (preg_match('/^CREATE\s+(?:OR\s+REPLACE\s+)?(.*?)\bVIEW\s+' . $nom . '\s+AS\s+(.*)$/is', $ordre, $m)) {
                preg_match_all('/\b(?:FROM|JOIN)\s+`?(\w+)`?/i', $m[3], $sources);
                $vues[strtolower($m[2])] = [
                    'definer' => (bool) preg_match('/\bSQL\s+SECURITY\s+DEFINER\b/i', $m[1]),
                    'check' => (bool) preg_match('/\bWITH\s+(?:CASCADED\s+)?CHECK\s+OPTION\s*$/i', $m[3]),
                    'filtre' => (bool) preg_match('/\bWHERE\s+(?:\w+\.)?(?:owner_id|connexion)\s*=/i', $m[3]),
                    'connexion' => (bool) preg_match('/\bCONNECTION_ID\(\)/i', $m[3]),
                    'sources' => array_map('strtolower', $sources[1]),
                ];
            }
        }
    }

    $constats = [];
    foreach ($tables as $table => $proprietaire) {
        if (!$proprietaire) {
            continue;
        }
        $lisent = array_filter($vues, static fn (array $v): bool => in_array($table, $v['sources'], true));
        if ($lisent === []) {
            $constats[] = "R1: la table à propriétaire « $table » n'est derrière aucune vue filtrante (ADR-004)";
        }
        foreach ($lisent as $vue => $v) {
            foreach (['definer' => 'n\'est pas SQL SECURITY DEFINER', 'check' => 'n\'a pas WITH CHECK OPTION (CASCADED)',
                'filtre' => 'ne filtre pas sur owner_id ou connexion', 'connexion' => 'n\'est pas liée à CONNECTION_ID()'] as $cle => $defaut) {
                if (!$v[$cle]) {
                    $constats[] = "R1: la vue « $vue » sur « $table » $defaut (ADR-004)";
                }
            }
        }
    }

    return $constats;
}
