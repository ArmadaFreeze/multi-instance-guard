# Validation et tests — MultiInstance Guard

## Validation automatisée

Le workflow **Windows static validation** (fichier .github/workflows/windows-static-validation.yml) s'exécute à chaque push sur **main**, à chaque Pull Request visant **main** et sur déclenchement manuel.

Il utilise un runner Windows 2022 et Windows PowerShell 5.1. Le script tests/Validate-Project.ps1 effectue des contrôles statiques sans lancer l'application :

- parsing de tous les fichiers PowerShell avec le parseur officiel ;
- extraction et validation XML du XAML embarqué ;
- unicité des noms x:Name ;
- résolution des références littérales Get-Control ;
- vérification des invariants de sécurité : mode aperçu initial, mode global désactivé, protection du PID et de l'EXE compilé, blocage permanent des processus critiques et des chemins Windows, transmission de l'heure capturée et refus si une donnée d'identité est inconnue ;
- vérification de l'acheminement des actions de la zone de notification vers le Dispatcher WPF et de la libération des ressources.
- exécution de `tests/Test-ProcessIdentity.ps1` pour contrôler les refus en cas d'identité de processus incohérente ou indisponible et la protection obligatoire des processus critiques.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification ou tester une fermeture de processus réelle.

Le test d'identité extrait uniquement la fonction pure `Get-GuardTerminationBlockReason` ; il ne démarre pas WPF et ne termine aucun processus réel. Il couvre PID, chemin, heure de démarrage, EXE applicatif compilé, chemin EXE inaccessible en version compilée, noms critiques, dossier Windows et le cas voisin `Windows.old`. L'ancienne clé `ProtectCriticalProcesses` est ignorée.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 de test, après chaque changement qui touche l'interface, le moteur de surveillance, le démarrage ou l'arrêt. Pour les essais de fermeture, utiliser exclusivement un petit exécutable de test contrôlé.

| Domaine | Vérification |
|---|---|
| Démarrage | Lancement BAT et EXE, mode STA, demande UAC et annulation UAC. |
| Interface | Ouverture des quatre espaces, redimensionnement, réduction et restauration répétées. |
| Zone de notification | Clic gauche/droit, menu contextuel, Ouvrir, Analyser, Pause, Reprendre et Quitter. |
| Surveillance | Analyse manuelle et périodique, absence de chevauchement, pause/reprise et processus qui disparaissent pendant le scan. |
| Règles | Ajout, activation, désactivation, suppression et détection de plusieurs instances de test. |
| Sécurité | Tester le refus pour le PID courant, l'EXE applicatif, un nom critique, tout chemin sous Windows, un PID réutilisé et une identité inaccessible ; fermeture réelle uniquement sur processus contrôlés. |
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
