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

Le validateur `tests/Validate-Project.ps1` appelle également `tests/Validate-Installer.ps1` dans le même job Windows PowerShell 5.1. Cette suite vérifie statiquement les points d'entrée et raccourcis d'installation/désinstallation, la confirmation explicite, la découverte de la tâche planifiée en échec fermé, la vérification de son absence après suppression, l'élévation UAC limitée à la suppression de cette tâche, la validation préalable des chemins du profil d'origine, la conservation de `%APPDATA%\\MultiInstanceGuard` et les empreintes SHA-256 des scripts d'installation et de désinstallation. Elle ne lance pas ces scripts et ne remplace donc pas un essai d'installation ou de désinstallation sur Windows.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification ou tester une fermeture de processus réelle.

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
| Installation | Installation propre, prévalidation de l'environnement, sauvegarde préalable des dossiers existants, mise à niveau avec échec forcé pendant la copie, restauration du programme et du menu Démarrer, rollback des seuls dossiers créés lors d'une première installation, conservation des données et réinstallation. |
| Distribution | Génération PS2EXE et exécution de l'EXE sur une installation Windows propre. |

## Essais ciblés — états de sécurité et mise en page adaptative

Ces scénarios nécessitent une session Windows avec WPF réellement affiché. La validation XML et les assertions statiques ne vérifient pas les mesures de rendu, le comportement DPI ni les transitions visuelles.

| Scénario | Action | Résultat attendu |
|---|---|---|
| Badge de version | Démarrer l'application et comparer le badge d'en-tête à la version applicative. | Le badge affiche la version complète de l'application. |
| Mode aperçu | Désactiver la fermeture automatique et lancer une analyse avec un doublon de test. | Le tableau de bord indique « MODE APERÇU » ; le doublon est journalisé, aucun processus n'est arrêté. |
| Fermeture automatique | Activer explicitement la fermeture automatique avec une règle dédiée à un exécutable de test. | Le panneau affiche « FERMETURE AUTOMATIQUE ACTIVÉE » avec son style d'alerte ; seule l'instance correspondant à la règle de test est traitée. |
| Pause et reprise | Activer la fermeture automatique, mettre la surveillance en pause, puis reprendre. | Pendant la pause, le panneau indique « SURVEILLANCE EN PAUSE » ; après reprise, il reflète le mode de fermeture automatique. |
| Seuil compact | Redimensionner la fenêtre de part et d'autre du seuil de 1120 DIP. | En mode compact, les commandes d'état passent sous le résumé, les indicateurs passent à deux colonnes et les cartes de paramètres s'empilent ; en mode large, la disposition de bureau revient. |
| Petit écran | Démarrer sur un écran dont la zone de travail est plus petite que la taille nominale de la fenêtre. | La fenêtre est dimensionnée à la zone disponible et reste redimensionnable ; les commandes restent accessibles. |
| Moniteur déconnecté | Enregistrer une position sur un second moniteur, fermer l'application, déconnecter ce moniteur puis redémarrer. | La géométrie restaurée est réduite et repositionnée dans la zone de travail présente ; aucune fenêtre ne reste hors écran. |
| Géométrie invalide | Dans un profil de test, enregistrer une largeur, hauteur ou position NaN/Infinity, puis redémarrer. | Les valeurs invalides sont ignorées et une position de repli centrée dans la zone de travail est utilisée. |
| Échelle DPI | Répéter les tests compacts à 100 %, 125 %, 150 % et 200 %, avec différentes positions de barre des tâches. | Aucun panneau ni bouton essentiel ne se chevauche ; la fenêtre reste dans la zone de travail. |

Pour tout scénario de fermeture, utiliser un exécutable factice isolé. Relever son PID et son chemin complet avant et après le test ; ne pas utiliser une application de production.

## Règle de compte rendu

Pour chaque essai, consigner séparément :

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC ou de la génération EXE.
