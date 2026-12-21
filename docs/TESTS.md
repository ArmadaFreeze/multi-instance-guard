# Validation et tests — MultiInstance Guard

## Validation automatisée

Le workflow **Windows static validation** (fichier `.github/workflows/windows-static-validation.yml`) s'exécute à chaque push sur `main`, `feature/**`, `fix/**` ou `ci/**`, à chaque Pull Request visant `main` et sur déclenchement manuel.

Il utilise un runner Windows 2022 et Windows PowerShell 5.1. Le workflow exécute `tests/Validate-Project.ps1` (validation statique, invariants et décisions synthétiques de scan). À la fin, ce validateur appelle `tests/Test-ProcessIdentity.ps1` dans le même job (39 cas non destructifs : 9 de comparaison d'identité, 19 de politique de fermeture, 4 de validation d'identité du keeper et 7 de sélection du keeper), puis `tests/Test-StartupTask.ps1` (8 cas de transitions d'état du démarrage avec commandes et réponses du Planificateur simulées). Il appelle également `tests/Validate-Installer.ps1`, qui vérifie les contrats d'installation/désinstallation et les empreintes des scripts concernés.

- parsing de tous les fichiers PowerShell avec le parseur officiel ;
- cohérence de la constante `AppVersion` avec le bandeau WPF et les deux métadonnées de version PS2EXE ;
- extraction et validation XML du XAML embarqué ;
- unicité des noms x:Name ;
- résolution des références littérales Get-Control ;
- vérification des invariants de sécurité : mode aperçu initial, mode global désactivé, exclusion du PID applicatif et de son image EXE, protection obligatoire des noms critiques et des chemins sous Windows, identité PID/chemin/heure vérifiée avant Kill(), keeper vivant revalidé avant les deux parcours de fermeture ;
- vérification de l'acheminement des actions de la zone de notification vers le Dispatcher WPF et de la libération des ressources ;
- vérification de l'état réel de la tâche de démarrage, de la remontée des erreurs de suppression et de la restauration de la case UI en cas d'échec ;
- comparaison du SHA-256 de `MultiInstanceGuard.ps1` avec son entrée dans `SHA256SUMS.txt` ;
- vérification que la désactivation du démarrage distingue une tâche déjà absente d'une erreur réelle et ne masque pas un refus d'accès au planificateur ;
- vérification que l'heure de démarrage capturée dans le worker est utilisée dans les deux parcours d'application des règles ;
- validation des prérequis `SystemRoot`, `APPDATA`, `LOCALAPPDATA` et PowerShell 5.1 avant les effets de bord de l'installateur, de la présence des deux raccourcis et du retrait limité à la tâche par UAC ;
- vérification statique que l'installateur et le désinstalleur partagent le même mutex global par SID, que les opérations concurrentes s'arrêtent avant les modifications et que le verrou est libéré après le traitement ;
- vérification statique du contrat de rollback transactionnel : les deux dossiers existants sont sauvegardés avant toute mutation, une erreur doit déclencher leur restauration et une restauration incomplète doit conserver et signaler la sauvegarde ; cette vérification n'exécute pas de copie ni de mise à niveau réelle ;
- tests purs du compteur de génération de surveillance : une pause suivie d'une reprise pendant le scan invalide le résultat automatique, tandis qu'un scan manuel reste explicite.

Le script `tests/Test-ProcessIdentity.ps1` extrait uniquement les fonctions de décision pures depuis l'AST PowerShell. Le script `tests/Test-StartupTask.ps1` extrait `Set-StartupTask` et remplace les appels au Planificateur et à `schtasks.exe` par des mocks. Les deux suites n'ouvrent aucune fenêtre, ne créent/suppriment aucune tâche réelle et n'appellent jamais `Kill()` sur un processus réel. `tests/Validate-Installer.ps1` analyse les scripts et vérifie leur contrat statique ; il n'exécute pas l'installation ou la désinstallation.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification ou tester une fermeture de processus réelle.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 de test, après chaque changement qui touche l'interface, le moteur de surveillance, le démarrage ou l'arrêt. Pour les essais de fermeture, utiliser exclusivement un petit exécutable de test contrôlé.

| Domaine | Vérification |
|---|---|
| Démarrage | Lancement BAT et EXE, mode STA, demande UAC et annulation UAC ; activation/désactivation de la tâche planifiée et remontée d'un échec de suppression. |
| Interface | Ouverture des quatre espaces, redimensionnement, réduction et restauration répétées. |
| Zone de notification | Clic gauche/droit, menu contextuel, Ouvrir, Analyser, Pause, Reprendre et Quitter. |
| Surveillance | Analyse manuelle et périodique, absence de chevauchement, pause/reprise et processus qui disparaissent pendant le scan. |
| Asynchronisme | Vérifier que l'inventaire s'exécute hors du dispatcher, que plusieurs demandes ne créent pas de scans concurrents et que le menu de notification reste réactif pendant un inventaire. |
| Pause et arrêt | Mettre en pause puis reprendre avant la fin d'un scan automatique (le résultat doit rester invalide), vérifier qu'une analyse manuelle depuis l'icône reste possible sans reprendre la surveillance, puis quitter pendant un scan et vérifier l'arrêt/libération du worker sans attente bloquante. |
| Identité processus | Vérifier PID, chemin et heure de démarrage avant fermeture ; si l'heure de démarrage est inaccessible ou change, la fermeture automatique doit être refusée. |
| Règles | Ajout, activation, désactivation, suppression et détection de plusieurs instances de test. |
| Sécurité | Mode aperçu, exclusions, confirmation de fermeture et vérification qu'aucun processus non ciblé n'est fermé. |
| Données | Sauvegarde/restauration de configuration, cohérence du timer et des cases du menu natif après restauration, vérification de présence/suppression de la tâche de démarrage Windows et cohérence de la case UI en cas d'échec, configuration corrompue, export TXT/CSV et rotation du journal. |
| Installation | Installation propre, prévalidation de l'environnement, création des deux raccourcis, lancer deux installateurs simultanément pour le même compte (la seconde exécution doit s'arrêter sans modifier les destinations), rollback d'une première installation échouée, sauvegarde/restauration des dossiers lors d'une mise à niveau interrompue, confirmation OUI, UAC limité à la tâche, échec/annulation sans suppression des fichiers, conservation des données et réinstallation. |
| Distribution | Génération PS2EXE et exécution de l'EXE sur une installation Windows propre. |

## Règle de compte rendu

Pour chaque essai, consigner séparément :

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC ou de la génération EXE.

## Tests d'identité et de décision de fermeture

Le workflow exécute `tests/Validate-Project.ps1` sous Windows PowerShell 5.1 ; ce validateur appelle aussi `tests/Test-ProcessIdentity.ps1` dans le même job afin que les deux suites restent couvertes même lorsque GitHub utilise la définition de workflow de la branche de base. Le script de test extrait les fonctions pures de l'AST PowerShell et exécute 9 cas de comparaison d'identité, 19 cas de politique de fermeture, 4 cas de validation du keeper avant fermeture et 7 cas de sélection du keeper (39 au total). Ils couvrent notamment les PID, chemins et heures de démarrage manquants ou divergents, les noms de processus Windows critiques, les chemins sous Windows et le cas `Windows.old`, l'image compilée de MultiInstance Guard, ainsi que la réutilisation d'un PID, les heures de démarrage inconnues et le keeper partagé entre les deux parcours. Ces tests ne démarrent pas WPF et ne ferment aucun processus réel.
