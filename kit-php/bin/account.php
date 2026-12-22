#!/usr/bin/env php
<?php

declare(strict_types=1);

/**
 * Comptes en ligne de commande : php bin/account.php create|token <courriel>
 *
 *   create <courriel>   crée un compte. Le mot de passe est lu sur l'entrée standard (une ligne)
 *                       quand elle n'est pas un terminal ; sinon il est tiré et affiché UNE fois.
 *   token <courriel>    émet un jeton porteur pour ce compte et l'affiche UNE fois.
 *   erase <courriel>    droit à l'effacement (ADR-002, point 5) : détruit les clés de la personne,
 *                       puis ses tâches et son compte.
 *   rewrap              après une rotation de la clé maîtresse : réenveloppe toutes les clés de
 *                       personne sous la version courante (ADR-002, point 6.2).
 *   replay-journal      après la restauration d'une sauvegarde du coffre : redétruit les clés
 *                       journalisées (ADR-002, point 5).
 *   renew-keys <courriel>|--all
 *                       clés de personne exposées : nouvelle clé, données réécrites dessous, PUIS
 *                       anciennes clés détruites, motif compromission (ADR-002, point 6.3).
 *   protect-existing    rétrofit : protège les valeurs claires héritées, par lots, rejouable
 *                       (ADR-002, point 4).
 *
 * Le mot de passe et le jeton ne passent jamais en argument (ils resteraient dans l'historique et
 * la liste des processus). Sans Composer : même format de hachage que l'adaptateur API Platform.
 */
use TodoApp\Adapter\Services;
use TodoApp\Application\Account\IssueAccessToken;
use TodoApp\Application\Account\RegisterAccount;
use TodoApp\Application\Account\RevoquerAcces;
use TodoApp\Application\Protection\EffacerPersonne;
use TodoApp\Application\Protection\ProtegerExistant;
use TodoApp\Application\Protection\ReenvelopperCles;
use TodoApp\Application\Protection\RenouvelerCles;
use TodoApp\Config;
use TodoApp\Domain\Account\AccountRules;
use TodoApp\Domain\Account\AccountValidationException;
use TodoApp\Domain\Account\EmailAlreadyUsedException;

require dirname(__DIR__) . '/src/bootstrap.php';

[$command, $email] = [$argv[1] ?? '', $argv[2] ?? ''];
$sansCourriel = in_array($command, ['rewrap', 'replay-journal', 'protect-existing'], true);
$avecCourriel = in_array($command, ['create', 'token', 'erase', 'reset-second-factor', 'renew-keys'], true);
if (!($sansCourriel && $email === '') && !($avecCourriel && $email !== '') || isset($argv[3])) {
    fwrite(STDERR, "usage : php bin/account.php create|token|erase|reset-second-factor|renew-keys <courriel>\n"
        . "        php bin/account.php renew-keys --all\n"
        . "        php bin/account.php rewrap|replay-journal|protect-existing\n");
    exit(2);
}

try {
    $services = new Services(Config::load());

    // Protection par personne (ADR-002) : opérations du coffre de clés.
    if ($command === 'rewrap') {
        $bilan = (new ReenvelopperCles($services->chiffreur(), $services->coffre()))->execute();
        printf("réenveloppé : %d/%d clé(s), versions en usage %s\n", $bilan['reenveloppees'], $bilan['cles'],
            $bilan['min'] === null ? 'aucune' : sprintf('v%d..v%d', $bilan['min'], $bilan['max']));
        exit(0);
    }
    if ($command === 'replay-journal') {
        printf("replay-journal : %d ligne(s)\n", $services->coffre()->rejouerJournal());
        exit(0);
    }
    if ($command === 'protect-existing') {
        $bilan = (new ProtegerExistant($services->accounts(), $services->todos(), $services->protecteur()))->execute();
        printf("protect-existing : %d personne(s), %d tâche(s), %d courriel(s) protégé(s)\n", $bilan['personnes'], $bilan['taches'], $bilan['courriels']);
        exit(0);
    }
    if ($command === 'renew-keys') {
        // Une personne (par son courriel) ou toutes (--all) ; rien n'est affiché de la personne.
        if ($email === '--all') {
            $personnes = [];
            for ($apres = null; ($lot = $services->accounts()->ids($apres, 100)) !== []; $apres = end($lot)) {
                array_push($personnes, ...$lot);
            }
        } else {
            $account = $services->accounts()->findByEmail(AccountRules::normalizeEmail($email));
            if ($account === null) {
                fwrite(STDERR, "compte inconnu\n");
                exit(1);
            }
            $personnes = [$account->id()];
        }
        $renouveler = new RenouvelerCles($services->todos(), $services->accounts(), $services->protecteur());
        $taches = $detruites = 0;
        foreach ($personnes as $personne) {
            $bilan = $renouveler->execute($personne);
            $taches += $bilan['taches'];
            $detruites += $bilan['detruites'];
        }
        printf("renew-keys : %d personne(s), %d tâche(s) réécrite(s), %d ancienne(s) clé(s) détruite(s)\n", count($personnes), $taches, $detruites);
        exit(0);
    }
    if ($command === 'reset-second-factor') {
        // Facteur perdu, codes de récupération épuisés (ADR-003) : après vérification de l'identité
        // HORS de l'application, on efface le facteur et ses codes ; la prochaine connexion
        // réenrôle. Les sessions et jetons en cours sont révoqués avec lui (comme kit-fastapi et
        // kit-actix) : un facteur perdu a pu être volé, ce qu'il a ouvert ne lui survit pas.
        $account = $services->accounts()->findByEmail(AccountRules::normalizeEmail($email));
        if ($account === null) {
            fwrite(STDERR, "compte inconnu\n");
            exit(1);
        }
        $services->secondFactor()->remettreAZero($account->id());
        $jetons = (new RevoquerAcces($services->tokens(), $services->accounts(), $services->clock()))->execute($account->id());
        printf("second facteur remis à zéro : il sera réenrôlé à la prochaine connexion (%d jeton(s) et toutes les sessions révoqués)\n", $jetons);
        exit(0);
    }
    if ($command === 'erase') {
        // Droit à l'effacement : d'abord les clés (journalisées sans donnée personnelle), puis le
        // compte, ses jetons et ses tâches. Rien n'est affiché de la personne.
        $account = $services->accounts()->findByEmail(AccountRules::normalizeEmail($email));
        if ($account === null) {
            fwrite(STDERR, "compte inconnu\n");
            exit(1);
        }
        $bilan = (new EffacerPersonne($services->accounts(), $services->todos(), $services->protecteur()))->execute($account->id());
        printf("effacé : %d clé(s) détruite(s), %d tâche(s), compte %s\n", $bilan['cles'], $bilan['taches'], $bilan['compte'] ? 'supprimé' : 'absent');
        exit(0);
    }

    if ($command === 'create') {
        $generated = false;
        if (stream_isatty(STDIN)) {
            $password = $services->tokenGenerator()->generate();
            $generated = true;
        } else {
            $password = rtrim((string) fgets(STDIN), "\r\n");
        }
        $account = (new RegisterAccount($services->accounts(), $services->hasher(), $services->clock(), $services->ids()))
            ->execute($email, $password);
        echo 'compte créé : ' . $account->email() . "\n";
        if ($generated) {
            echo "mot de passe (affiché une seule fois) : $password\n";
        }
        exit(0);
    }

    $account = $services->accounts()->findByEmail(AccountRules::normalizeEmail($email));
    if ($account === null) {
        fwrite(STDERR, "compte inconnu\n");
        exit(1);
    }
    $issued = (new IssueAccessToken($services->tokens(), $services->tokenGenerator(), $services->clock(), $services->tokenFingerprint()))->execute($account->id());
    // Le jeton seul sur la sortie standard, pour être capté par un script sans passer à l'écran.
    fwrite(STDERR, 'jeton émis, valable jusqu\'au ' . $issued['expiresAt']->format('Y-m-d') . " (affiché une seule fois) :\n");
    echo $issued['token'] . "\n";
    exit(0);
} catch (AccountValidationException $e) {
    fwrite(STDERR, implode("\n", $e->errors()) . "\n");
    exit(1);
} catch (EmailAlreadyUsedException $e) {
    fwrite(STDERR, $e->getMessage() . "\n");
    exit(1);
} catch (PDOException $e) {
    fwrite(STDERR, 'échec de base de données (SQLSTATE ' . $e->getCode() . ").\n");
    exit(1);
} catch (Throwable $e) {
    fwrite(STDERR, 'échec : ' . $e->getMessage() . "\n");
    exit(1);
}
