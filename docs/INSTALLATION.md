# Installation et désinstallation

MultiInstance Guard cible Windows 10 et Windows 11 et utilise **Windows PowerShell 5.1**, WPF et Windows Forms. Le lanceur et les raccourcis utilisent Windows PowerShell en mode STA. L'application demande les droits administrateur au démarrage pour accéder aux métadonnées et aux processus qui nécessitent une élévation.

> **Sécurité des lanceurs BAT :** les trois fichiers `.bat` appellent initialement `powershell.exe` par recherche de commande. Lancez-les uniquement depuis une session utilisateur non élevée ; ne choisissez jamais **Exécuter en tant qu'administrateur** et ne les appelez pas depuis un terminal déjà élevé. L'application et les scripts PowerShell déclenchent eux-mêmes les demandes UAC nécessaires après le démarrage de PowerShell. Le raccourci du menu Démarrer créé par l'installateur pointe vers l'interpréteur absolu issu de `[System.Environment]::SystemDirectory`.

## Démarrage portable

1. Extrayez le paquet complet dans un dossier permanent.
2. Depuis une session non élevée, exécutez Launch-MultiInstanceGuard.bat.
3. Acceptez la demande UAC si vous souhaitez démarrer l'application.
4. L'application apparaît dans la zone de notification Windows. Utilisez son menu **Quitter** pour la fermer proprement.

Le lanceur appelle powershell.exe avec NoProfile, STA, WindowStyle Hidden et ExecutionPolicy Bypass. Le paramètre ExecutionPolicy s'applique uniquement au processus PowerShell lancé ; le script ne modifie pas la stratégie d'exécution de la machine.

## Installation pour l'utilisateur courant

Depuis une session non élevée, exécutez Install-MultiInstanceGuard.bat ou :

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-MultiInstanceGuard.ps1

L'installation copie les fichiers de l'application dans :

    %LOCALAPPDATA%\Programs\MultiInstanceGuard

Elle crée le groupe **MultiInstance Guard** dans le menu Démarrer avec deux raccourcis :
- **MultiInstance Guard** : démarre l'application en mode STA ;
- **Désinstaller MultiInstance Guard** : lance le désinstalleur installé.

L'installation est limitée au profil Windows courant. Avant de créer le dossier du programme ou de copier des fichiers, le script vérifie le répertoire système obtenu via `[System.Environment]::SystemDirectory`, `APPDATA`, `LOCALAPPDATA` et Windows PowerShell 5.1, puis initialise Windows Script Host. Avant de modifier une installation existante, il copie le contenu du dossier du programme et du groupe de raccourcis dans un dossier de sauvegarde temporaire. Si une sauvegarde échoue, l'installation s'arrête avant de modifier les destinations. Après ces sauvegardes, il prépare les deux destinations et copie les fichiers du paquet. Un verrou global associé au SID du compte Windows est partagé par l'installateur et le désinstalleur ; il sérialise les installations, mises à niveau et désinstallations de ce même utilisateur, même si plusieurs sessions sont ouvertes. Une seconde opération s'arrête avant toute modification des fichiers si le verrou est déjà détenu.

En cas d'échec pendant le déploiement, l'installateur tente de restaurer les dossiers et raccourcis préexistants à partir de ces sauvegardes ; pour une première installation, il retire uniquement les dossiers créés par cette exécution. Si la restauration elle-même échoue, l'erreur indique que le rollback est incomplet et conserve la sauvegarde temporaire pour récupération manuelle. Si l'installation réussit mais que la suppression des sauvegardes temporaires échoue, un avertissement affiche leur emplacement. Ce mécanisme réduit le risque d'une mise à niveau partielle, sans garantir une restauration si Windows bloque aussi les opérations de rollback. Fermez l'application avant l'installation ou la mise à niveau afin d'éviter les fichiers verrouillés. L'installation ne modifie pas les paramètres utilisateur dans `%APPDATA%\MultiInstanceGuard`. L'installation et la désinstallation utilisent le même verrou nommé par SID Windows : une opération concurrente est refusée avant toute modification. Si un processus précédent s'est terminé brutalement et a laissé le verrou abandonné, l'opération courante s'arrête sans poursuivre ; vérifiez les sauvegardes `%TEMP%\MultiInstanceGuard-Install-*` avant une nouvelle tentative.

## Mise à niveau et récupération

Relancez l'installateur depuis le paquet complet pour mettre à jour l'application. Si l'installateur signale un rollback incomplet, relevez le chemin de sauvegarde indiqué dans l'erreur et conservez ce dossier avant toute nouvelle tentative ; il contient les copies des destinations existantes prises avant le déploiement. Les données utilisateur dans `%APPDATA%\MultiInstanceGuard` restent séparées du dossier du programme et ne sont pas visées par l'installateur.

## Données et démarrage avec Windows

Les paramètres et le journal sont stockés séparément des fichiers du programme :

    %APPDATA%\MultiInstanceGuard

Le désinstalleur ne supprime pas ce dossier. Les données restent disponibles après désinstallation et peuvent être réutilisées lors d'une réinstallation.

L'option **Démarrer avec Windows** de l'application gère une tâche planifiée nommée MultiInstanceGuard. Elle peut être supprimée pendant la désinstallation. Si Windows refuse la suppression depuis la session courante, le désinstalleur demande l'UAC uniquement pour retirer cette tâche ; les raccourcis et fichiers du programme sont ensuite supprimés dans le profil de l'utilisateur initial.

## Désinstallation

Fermez d'abord MultiInstance Guard depuis le menu **Quitter** de l'icône de notification. Puis lancez le raccourci **Désinstaller MultiInstance Guard** du menu Démarrer, ou, depuis une session non élevée, depuis le paquet :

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
- **L'installateur ne crée pas les raccourcis :** vérifiez que Windows Script Host (WScript.Shell) est disponible et que le profil utilisateur autorise l'écriture dans le menu Démarrer. Le répertoire système fourni par `[System.Environment]::SystemDirectory`, ainsi que APPDATA et LOCALAPPDATA, doit être absolu et accessible ; l'installateur s'arrête avant la copie si un de ces prérequis ou Windows PowerShell 5.1 manque.
- **Le désinstalleur ne peut pas inspecter la tâche de démarrage :** il interrompt la procédure avant de supprimer les raccourcis ou les fichiers. Vérifiez que le service Planificateur de tâches Windows fonctionne et que la tâche racine `MultiInstanceGuard` est lisible, puis relancez le désinstalleur. Ne lancez pas tout le désinstalleur sous le profil d'un autre administrateur : cela pourrait viser son propre dossier `APPDATA` / `LOCALAPPDATA`.
- **Le répertoire système Windows ou un dossier de profil est inaccessible :** le désinstalleur s'arrête avant toute suppression. Ouvrez une session Windows avec le profil qui a installé l'application et vérifiez que le répertoire système, APPDATA et LOCALAPPDATA sont disponibles.
- **La tâche est visible mais sa suppression est refusée :** le désinstalleur demande l'UAC uniquement pour l'opération `schtasks.exe`; une annulation ou un échec laisse les fichiers du programme et les raccourcis en place.
- **Une mise à jour échoue :** quittez l'application et relancez l'installation depuis un dossier contenant le paquet complet.
- **La configuration doit être sauvegardée :** copiez le dossier %APPDATA%\MultiInstanceGuard avant toute opération de maintenance.

Les vérifications ci-dessus décrivent les scripts d'installation présents dans le dépôt. La validation effective sur une installation Windows propre reste un essai fonctionnel à exécuter ; les tests statiques ne la remplacent pas.
