# Validation et tests — MultiInstance Guard

## Validation automatisée

Le workflow **Windows static validation** (fichier .github/workflows/windows-static-validation.yml) s'exécute à chaque push sur **main**, à chaque Pull Request visant **main** et sur déclenchement manuel.

Il utilise un runner Windows 2022 et Windows PowerShell 5.1. Le script tests/Validate-Project.ps1 effectue des contrôles statiques sans lancer l'application :

- parsing de tous les fichiers PowerShell avec le parseur officiel ;
- extraction et validation XML du XAML embarqué ;
- unicité des noms x:Name ;
- résolution des références littérales Get-Control ;
- vérification de quelques invariants de sécurité : mode aperçu initial, mode global désactivé, exclusion du PID applicatif et revalidation de l'identité du processus avant Kill() ;
- vérification de l'acheminement des actions de la zone de notification vers le Dispatcher WPF et de la libération des ressources.
- exécution de `tests/Test-ProcessIdentity.ps1` pour contrôler les refus en cas d'identité de processus incohérente ou indisponible et la protection obligatoire des processus critiques.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification ou tester une fermeture de processus réelle.

Le test d'identité extrait uniquement les fonctions pures `Test-ProcessIdentity` et `Test-IsProtectedProcessName` ; il ne démarre pas WPF et ne termine aucun processus réel. Il vérifie les correspondances de chemin/démarrage, les métadonnées indisponibles et la liste de blocage critique non configurable. L'ancienne clé `ProtectCriticalProcesses` est ignorée.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 de test, après chaque changement qui touche l'interface, le moteur de surveillance, le démarrage ou l'arrêt. Pour les essais de fermeture, utiliser exclusivement un petit exécutable de test contrôlé.

| Domaine | Vérification |
|---|---|
| Démarrage | Lancement BAT et EXE, mode STA, demande UAC et annulation UAC. |
| Interface | Ouverture des quatre espaces, redimensionnement, réduction et restauration répétées. |
| Zone de notification | Clic gauche/droit, menu contextuel, Ouvrir, Analyser, Pause, Reprendre et Quitter. |
| Surveillance | Analyse manuelle et périodique, absence de chevauchement, pause/reprise et processus qui disparaissent pendant le scan. |
| Règles | Ajout, activation, désactivation, suppression et détection de plusieurs instances de test. |
| Sécurité | Mode aperçu, exclusions, confirmation de fermeture et vérification qu'aucun processus non ciblé n'est fermé. |
| Données | Sauvegarde/restauration de configuration, configuration corrompue, export TXT/CSV et rotation du journal. |
| Installation | Installation propre, mise à jour, conservation des données, désinstallation et réinstallation. |
| Distribution | Génération PS2EXE et exécution de l'EXE sur une installation Windows propre. |

## Règle de compte rendu

Pour chaque essai, consigner séparément :

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC ou de la génération EXE.
