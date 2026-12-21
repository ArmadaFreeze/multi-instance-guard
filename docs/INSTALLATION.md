# Installation et désinstallation

MultiInstance Guard cible Windows 10 et Windows 11 et utilise **Windows PowerShell 5.1**, WPF et Windows Forms. Le lanceur et les raccourcis utilisent Windows PowerShell en mode STA. L'application demande les droits administrateur au démarrage pour accéder aux métadonnées et aux processus qui nécessitent une élévation.

## Démarrage portable

1. Extrayez le paquet complet dans un dossier permanent.
2. Exécutez Launch-MultiInstanceGuard.bat.
3. Acceptez la demande UAC si vous souhaitez démarrer l'application.
4. L'application apparaît dans la zone de notification Windows. Utilisez son menu **Quitter** pour la fermer proprement.

Le lanceur appelle powershell.exe avec NoProfile, STA, WindowStyle Hidden et ExecutionPolicy Bypass. Le paramètre ExecutionPolicy s'applique uniquement au processus PowerShell lancé ; le script ne modifie pas la stratégie d'exécution de la machine.

## Installation pour l'utilisateur courant

Depuis le dossier du paquet, exécutez Install-MultiInstanceGuard.bat ou :

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-MultiInstanceGuard.ps1

L'installation copie les fichiers de l'application dans :

    %LOCALAPPDATA%\Programs\MultiInstanceGuard

Elle crée le groupe **MultiInstance Guard** dans le menu Démarrer avec deux raccourcis :
- **MultiInstance Guard** : démarre l'application en mode STA ;
- **Désinstaller MultiInstance Guard** : lance le désinstalleur installé.

L'installation est limitée au profil Windows courant. Avant de créer le dossier du programme ou de copier des fichiers, le script vérifie que SystemRoot, APPDATA, LOCALAPPDATA et Windows PowerShell 5.1 sont présents et accessibles, puis initialise Windows Script Host et prépare les deux dossiers cibles. En cas d'échec pendant une première installation, les dossiers créés par cette exécution sont retirés ; une installation ou un groupe de raccourcis préexistants ne sont pas supprimés par ce rollback. Elle ne modifie pas les paramètres utilisateur existants dans %APPDATA%\MultiInstanceGuard. Relancez l'installateur pour remplacer les fichiers lors d'une mise à jour ; fermez d'abord l'application pour éviter de remplacer des fichiers utilisés.

**Limite des mises à niveau :** le rollback décrit ci-dessus couvre une première installation lorsque les dossiers cibles viennent d'être créés par l'appel courant. Lors d'une mise à niveau, les fichiers de programme existants sont remplacés un par un avec `Copy-Item -Force` ; cette opération n'est pas transactionnelle. Si une copie échoue en cours de mise à niveau, certains fichiers peuvent déjà avoir été remplacés et ne sont pas automatiquement restaurés. Fermez l'application, conservez le paquet complet, puis relancez l'installateur. Si l'installation reste incohérente, désinstallez puis réinstallez le programme ; les données dans `%APPDATA%\MultiInstanceGuard` sont conservées. La restauration automatique des fichiers d'une mise à niveau reste une amélioration à réaliser.

## Données et démarrage avec Windows

Les paramètres et le journal sont stockés séparément des fichiers du programme :

    %APPDATA%\MultiInstanceGuard

Le désinstalleur ne supprime pas ce dossier. Les données restent disponibles après désinstallation et peuvent être réutilisées lors d'une réinstallation.

L'option **Démarrer avec Windows** de l'application gère une tâche planifiée nommée MultiInstanceGuard. Elle peut être supprimée pendant la désinstallation. Si Windows refuse la suppression depuis la session courante, le désinstalleur demande l'UAC uniquement pour retirer cette tâche ; les raccourcis et fichiers du programme sont ensuite supprimés dans le profil de l'utilisateur initial.

## Désinstallation

Fermez d'abord MultiInstance Guard depuis le menu **Quitter** de l'icône de notification. Puis lancez le raccourci **Désinstaller MultiInstance Guard** du menu Démarrer, ou depuis le paquet :

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-MultiInstanceGuard.ps1

Le désinstalleur demande d'abord la saisie de OUI. Avant toute suppression, il valide le dossier Windows et les chemins APPDATA / LOCALAPPDATA du profil courant. Si ces chemins ne sont pas absolus et accessibles, il s'arrête avant de retirer la tâche ou les fichiers. Si la tâche planifiée ne peut pas être supprimée avec les droits courants, il demande l'UAC uniquement pour cette opération ; les variables APPDATA et LOCALAPPDATA restent celles du processus de désinstallation initial. Il retire :
- la tâche planifiée MultiInstanceGuard, lorsqu'elle existe ;
- le groupe de raccourcis du menu Démarrer ;
- le dossier du programme sous %LOCALAPPDATA%\Programs.

Il conserve %APPDATA%\MultiInstanceGuard, y compris la configuration, les sauvegardes et le journal d'activité.

## Génération facultative d'un EXE

La génération doit être réalisée sur Windows :

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-EXE.ps1

Le script installe le module communautaire PS2EXE dans le périmètre utilisateur si nécessaire, puis génère dist\MultiInstanceGuard.exe. Une connexion Internet est nécessaire lors de la première installation de PS2EXE. Le binaire doit ensuite être testé séparément du lancement par script : UAC, interface, zone de notification, fermeture propre et installation.

La présence du script de build ne signifie pas qu'un EXE a été généré ou validé. Consultez docs/TESTS.md pour les essais Windows requis.

## Dépannage

- **L'application ne démarre pas :** vérifiez que Windows PowerShell 5.1 est disponible, acceptez l'UAC et lancez le fichier BAT depuis le paquet complet.
- **L'installateur ne crée pas les raccourcis :** vérifiez que Windows Script Host (WScript.Shell) est disponible et que le profil utilisateur autorise l'écriture dans le menu Démarrer. Les chemins SystemRoot, APPDATA et LOCALAPPDATA doivent être absolus et accessibles ; l'installateur s'arrête avant la copie si un de ces prérequis ou Windows PowerShell 5.1 manque.
- **Le désinstalleur ne peut pas inspecter la tâche de démarrage :** il interrompt la procédure avant de supprimer les raccourcis ou les fichiers. Vérifiez que le service Planificateur de tâches Windows fonctionne et que la tâche racine `MultiInstanceGuard` est lisible, puis relancez le désinstalleur. Ne lancez pas tout le désinstalleur sous le profil d'un autre administrateur : cela pourrait viser son propre dossier `APPDATA` / `LOCALAPPDATA`.
- **Un dossier de profil ou SystemRoot est inaccessible :** le désinstalleur s'arrête avant toute suppression. Ouvrez une session Windows avec le profil qui a installé l'application et vérifiez que les dossiers APPDATA, LOCALAPPDATA et Windows sont disponibles.
- **La tâche est visible mais sa suppression est refusée :** le désinstalleur demande l'UAC uniquement pour l'opération `schtasks.exe`; une annulation ou un échec laisse les fichiers du programme et les raccourcis en place.
- **Une mise à jour échoue :** quittez l'application et relancez l'installation depuis un dossier contenant le paquet complet.
- **La configuration doit être sauvegardée :** copiez le dossier %APPDATA%\MultiInstanceGuard avant toute opération de maintenance.

Les vérifications ci-dessus décrivent les scripts d'installation présents dans le dépôt. La validation effective sur une installation Windows propre reste un essai fonctionnel à exécuter ; les tests statiques ne la remplacent pas.
