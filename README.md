# MultiInstance Guard

> Application Windows de surveillance des instances multiples de processus, avec règles par exécutable, mode global, exclusions et journal d'activité.

**Version documentée :** `2.0.4`  
**Plateforme :** Windows 10 / Windows 11  
**Technologies :** Windows PowerShell 5.1, WPF, Windows Forms (`NotifyIcon`)

## Informations du dépôt GitHub

- **Nom du dépôt recommandé :** `multi-instance-guard`
- **Description GitHub :** `Application Windows en PowerShell/WPF pour surveiller les instances multiples de processus, gérer des règles et exclusions, et journaliser les détections.`
- **Topics suggérés :** `windows`, `powershell`, `wpf`, `process-monitor`, `system-utility`, `tray-icon`, `process-management`

## Présentation

MultiInstance Guard surveille les processus Windows afin de repérer plusieurs instances lancées depuis le même fichier exécutable. L'utilisateur peut définir des règles ciblées pour certains fichiers `.exe` ou activer un mode global assorti d'exclusions.

L'application propose une interface WPF en français, un tableau de bord, un explorateur de processus, un journal d'activité et une icône dans la zone de notification. La fermeture automatique des instances supplémentaires est une fonction optionnelle : **le mode aperçu est utilisé par défaut et aucune instance n'est fermée tant que la fermeture automatique n'a pas été activée explicitement.**

## Fonctionnalités

### Surveillance et règles

- Surveillance périodique des processus Windows accessibles.
- Règles individuelles basées sur le chemin complet d'un exécutable.
- Mode global facultatif pour détecter les instances multiples d'un même chemin EXE.
- Comparaison des chemins sans distinction de casse.
- Conservation de préférence de l'instance la plus ancienne.
- Identité du keeper mémorisée par PID et heure de démarrage, afin qu'une réutilisation de PID ne conserve pas une nouvelle instance à la place de l'ancienne.
- Le mode global et les règles individuelles partagent ce keeper lorsqu'ils couvrent le même exécutable.
- Avant toute fermeture, le keeper est épinglé par un handle natif doté des droits de lecture d'identité et `SYNCHRONIZE` ; son PID, son chemin et son heure de création sont vérifiés sur ce handle. `WaitForSingleObject` contrôle ensuite le même objet noyau avant chaque fermeture : si le keeper sort ou si son état est incertain, aucun doublon du groupe n'est fermé, même si Windows réutilise son PID.
- Pause, reprise et analyse manuelle ; un résultat automatique est invalidé si une transition pause/reprise intervient pendant l'inventaire, même si la surveillance a repris avant sa finalisation.
- Intervalle d'analyse configurable de 2 à 30 secondes (3 secondes par défaut dans la configuration initiale).

### Explorateur de processus

- Affichage du nom, du PID, du nombre d'instances et du chemin de l'exécutable.
- Recherche par nom, PID ou chemin.
- Ajout du processus sélectionné aux règles de protection.
- La sélection reste conservée après une actualisation uniquement si le PID, le chemin complet et l'heure de démarrage vérifiable correspondent encore ; si l'heure est inconnue, si le processus a disparu ou si le PID a été réutilisé, la sélection est effacée.
- Les actions qui dépendent d'une sélection sont désactivées tant qu'aucune ligne valide n'est choisie ; un processus déjà protégé est indiqué comme « Déjà dans les règles ».
- Les tableaux et listes utilisent la virtualisation et le recyclage des conteneurs. Les champs et vues exposent des noms accessibles et des indicateurs de focus clavier.
- Les règles, exclusions, processus et le journal affichent un état vide explicite, y compris lorsqu'une recherche ne renvoie aucun résultat.
- Une barre de progression discrète signale l'inventaire asynchrone en cours, avec un nom accessible pour les lecteurs d'écran.
- Ouverture de l'emplacement du fichier et copie du chemin.

### Exclusions et sécurité

- Exclusion du dossier Windows configurable pour le mode global.
- Exclusion des applications provenant de `WindowsApps` configurable.
- Liste d'exclusions intégrées pour plusieurs catégories d'applications courantes.
- Exclusions personnalisées par chemin d'exécutable.
- Protection obligatoire et non désactivable des noms de processus Windows critiques.
- Aucun processus dont l'exécutable se trouve sous le dossier Windows ne peut être fermé, même si les exclusions du mode global sont modifiées. La racine de protection est calculée depuis le parent de `[System.Environment]::SystemDirectory`, après vérification du chemin réel ; elle ne repose pas sur `WINDIR` hérité.
- Le PID de MultiInstance Guard, les instances utilisant le même EXE compilé et les hôtes `powershell.exe` / `pwsh.exe` utilisés en mode script sont protégés.
- Dans une version compilée, si le chemin de l'EXE applicatif ne peut pas être déterminé, toute fermeture automatique est refusée par sécurité.
- Avant une fermeture, le PID, le chemin du fichier et l'heure de démarrage capturée pendant l'inventaire sont revalidés. Toute donnée absente, modifiée ou inaccessible bloque la fermeture.
- La cible est ouverte une seule fois avec les droits natifs minimaux `PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE` ; PID, chemin, heure de création et `IsProcessCritical` sont interrogés sur ce handle, puis `TerminateProcess` utilise exactement le même handle. Aucun `Process.Handle` à droits étendus ni `Process.Kill()` n'est utilisé pour la cible.
- Le keeper est également épinglé par un handle natif `PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE` ; son identité est vérifiée à l'ouverture, puis `WaitForSingleObject` contrôle ce même objet noyau avant chaque fermeture. Un PID réutilisé ne peut pas remplacer silencieusement le keeper.
- L'heure de création native est convertie en heure locale, conformément à `System.Diagnostics.Process.StartTime`, pour préserver la comparaison d'identité sur les machines dont le fuseau horaire n'est pas UTC.
- Confirmation configurable avant l'activation du mode global et de la fermeture automatique.

> **Attention :** le mode global peut considérer comme doublons des applications qui prennent volontairement en charge plusieurs instances. Commencez en mode aperçu et ajoutez des exclusions. Les barrières Windows et d'identité réduisent les risques de fermeture incorrecte, mais ne remplacent pas les essais sur des processus de test contrôlés.

### Interface et zone de notification

- Interface WPF sombre organisée en quatre espaces : tableau de bord, protection et processus, journal d'activité, paramètres.
- Réduction dans la zone de notification.
- Restauration au clic gauche simple après le délai système de reconnaissance du double-clic, ou au double-clic gauche ; chaque comportement possède son propre réglage. Un double-clic annule le clic simple en attente et le clic droit conserve le menu contextuel sans restaurer la fenêtre.
- Menu contextuel de l'icône : ouvrir, analyser, mettre en pause/reprendre, activer/désactiver le mode global, activer/désactiver la fermeture automatique et quitter.
- Les deux préférences sont persistées dans le JSON et incluses dans les sauvegardes/restaurations de configuration.
- Notifications Windows et sons configurables.

### Journal et configuration

- Journal des détections, fermetures, erreurs et changements de configuration.
- Filtre de recherche et défilement automatique.
- Export du journal au format TXT ou CSV.
- Enregistrement local du journal avec limite d'historique et rotation lorsque le fichier devient volumineux.
- Configuration persistante au format JSON.
- Sauvegarde et restauration de la configuration.
- Sauvegarde précédente conservée lors de l'enregistrement de la configuration.

### Intégration Windows

- Lancement portable depuis une console Windows PowerShell 5.1 ; les raccourcis installés utilisent un chemin absolu vers l'interpréteur système.
- Installateur créant une installation utilisateur et un raccourci dans le menu Démarrer.
- Option de démarrage avec Windows via le Planificateur de tâches.
- Désinstallateur supprimant l'application installée, son raccourci et sa tâche planifiée, tout en conservant volontairement les données utilisateur.
- Script facultatif de génération d'un EXE avec le module communautaire PS2EXE.

## Prérequis

- Windows 10 ou Windows 11.
- Windows PowerShell 5.1.
- Composants WPF / .NET Framework disponibles sur Windows.
- Droits administrateur : l'application demande une élévation UAC au démarrage pour pouvoir inspecter certains processus et agir sur des processus lancés avec des privilèges élevés.

Le lancement normal de l'application ne requiert pas de connexion Internet. La génération facultative d'un `.exe` peut télécharger PS2EXE depuis PowerShell Gallery si le module n'est pas déjà installé.

## Installation rapide

Consultez le [guide d’installation et de désinstallation](docs/INSTALLATION.md) pour les prérequis, les chemins installés, les raccourcis du menu Démarrer et le retour arrière automatique d'une installation ou d'une mise à niveau interrompue.

**Sécurité du lancement :** les anciens wrappers BAT ont été retirés, car leur recherche de `powershell.exe` pouvait être détournée depuis le dossier courant ou le `PATH`. Démarrez Windows PowerShell 5.1 depuis le menu Démarrer, dans une session utilisateur non élevée, puis exécutez le script voulu avec son chemin complet. Le script de l'application demande lui-même l'UAC nécessaire ; l'installateur reste dans le profil courant et le désinstallateur ne demande l'UAC que pour retirer la tâche planifiée si nécessaire. Les raccourcis du menu Démarrer créés par l'installateur utilisent le chemin absolu de PowerShell obtenu depuis `[System.Environment]::SystemDirectory`.


1. Téléchargez l'archive du projet et extrayez le dossier complet dans un emplacement permanent.
2. Ouvrez **Windows PowerShell 5.1** depuis le menu Démarrer, sans sélectionner « Exécuter en tant qu'administrateur ».
3. Exécutez le script principal avec le chemin du dossier extrait, par exemple :

```powershell
& 'C:\chemin\vers\MultiInstanceGuard\MultiInstanceGuard.ps1'
```

4. Acceptez l'UAC demandé par l'application. L'icône apparaît dans la zone de notification Windows.

Pour installer les raccourcis du menu Démarrer, dans une console Windows PowerShell 5.1 ouverte depuis le menu Démarrer, exécutez :

```powershell
& 'C:\chemin\vers\MultiInstanceGuard\Install-MultiInstanceGuard.ps1'
```

L'application est copiée dans :

```text
%LOCALAPPDATA%\Programs\MultiInstanceGuard
```

Les paramètres et journaux sont conservés séparément dans :

```text
%APPDATA%\MultiInstanceGuard
```

L'installateur obtient le répertoire système via `[System.Environment]::SystemDirectory`, puis valide `APPDATA`, `LOCALAPPDATA`, Windows PowerShell 5.1 et les fichiers requis avant toute copie. Avant de mettre à jour des fichiers, il sauvegarde les dossiers du programme et du menu Démarrer dans un dossier temporaire ; si le déploiement échoue, il tente de restaurer les contenus précédents. Si cette restauration échoue, il conserve la sauvegarde et signale son emplacement. Lors d'une première installation, il ne retire que les dossiers créés par l'appel qui a échoué. Les deux raccourcis **MultiInstance Guard** et **Désinstaller MultiInstance Guard** sont créés dans le menu Démarrer.

## Utilisation recommandée

1. Lancez l'application et vérifiez que le tableau de bord indique le **mode aperçu**.
2. Ajoutez un exécutable précis dans l'espace **Protection et processus**, ou utilisez l'explorateur de processus pour l'ajouter directement.
3. Observez les détections dans le journal sans activer la fermeture automatique.
4. En mode global, configurez les exclusions avant toute action automatique.
5. N'activez la fermeture automatique qu'après avoir compris les détections et confirmé que les programmes concernés ne doivent réellement fonctionner qu'en une seule instance.

## Générer un exécutable Windows (.exe)

Le paquet contient `Build-EXE.ps1`. Sur Windows, ouvrez PowerShell dans le dossier du projet et exécutez :

```powershell
.\Build-EXE.ps1
```

Le script installe le module `ps2exe` depuis PowerShell Gallery si nécessaire, puis génère :

```text
dist\MultiInstanceGuard.exe
```

Cette génération est facultative. Le projet peut être lancé directement depuis `MultiInstanceGuard.ps1` dans Windows PowerShell 5.1, sans compiler d'EXE. Le module PS2EXE est un composant communautaire externe ; examinez ses conditions et sa provenance avant utilisation.

## Démarrage avec Windows

L'option correspondante crée une tâche dans le Planificateur de tâches Windows, déclenchée à l'ouverture de session et configurée avec le niveau d'exécution le plus élevé. Elle implique donc une exécution avec privilèges élevés. Désactivez-la depuis les paramètres de l'application avant de supprimer manuellement la tâche, si nécessaire.

## Désinstallation

Fermez d'abord l'application, puis lancez le raccourci **Désinstaller MultiInstance Guard** du menu Démarrer. Depuis le paquet, vous pouvez également ouvrir Windows PowerShell 5.1 depuis le menu Démarrer et exécuter :

```powershell
& 'C:\chemin\vers\MultiInstanceGuard\Uninstall-MultiInstanceGuard.ps1'
```

Le désinstallateur demande une confirmation `OUI`, vérifie la tâche planifiée et les chemins du profil d'origine ; si nécessaire, il demande l'UAC uniquement pour retirer la tâche. Une annulation ou un échec interrompt le retrait des fichiers. Il supprime :

- le dossier d'installation utilisateur ;
- le raccourci du menu Démarrer ;
- la tâche planifiée de démarrage, si elle existe.

Il **conserve** `%APPDATA%\MultiInstanceGuard` afin de préserver les règles, paramètres et journaux. Supprimez ce dossier manuellement uniquement si vous souhaitez également effacer ces données.

## Données et confidentialité

Le fonctionnement normal est local : l'application inspecte les métadonnées des processus nécessaires à la détection et écrit les paramètres et journaux sur le poste. Le code fourni ne met pas en place de télémétrie ni de transmission réseau des données de processus. La génération facultative de l'EXE peut, elle, nécessiter un téléchargement de PS2EXE depuis PowerShell Gallery.

## Limites connues

- L'inventaire des processus (énumération, chemin et heure de démarrage) est exécuté dans un runspace PowerShell distinct. Le regroupement, l'évaluation des règles, les actions de protection et les mises à jour WPF restent sur le dispatcher de l'interface.
- Le résultat d'un scan automatique est rejeté après toute transition pause/reprise intervenue pendant le runspace ; les scans manuels restent explicites. Ce comportement et le cycle d'arrêt du worker doivent encore être exercés sur Windows PowerShell 5.1, ainsi que la réactivité réelle de WPF et de la zone de notification. Une validation statique ne remplace pas ces essais.
- Le mode global ne connaît pas la logique interne de chaque application et ne peut pas savoir si plusieurs instances sont légitimes.
- Certains chemins et informations de processus peuvent être inaccessibles selon les droits ou l'état du processus.
- Les gestes de restauration de la zone de notification (clic gauche et double-clic configurables séparément) sont présents en version 2.0.4 et vérifiés statiquement ; leur comportement réel doit encore être confirmé sur les versions de Windows visées.
- La génération de l'EXE n'a pas été réalisée dans l'environnement de préparation.

## Validation et tests

`tests/Test-GlobalExclusions.ps1` ajoute 12 scénarios simulés couvrant les exclusions Windows, WindowsApps, intégrées et personnalisées, les différences de casse et les préférences d'activation. Une vérification structurelle garantit que les exclusions du mode global ne court-circuitent pas les règles individuelles.

Le workflow GitHub Actions `.github/workflows/windows-static-validation.yml` est configuré pour lancer les contrôles sur un runner Windows 2022 avec Windows PowerShell 5.1. Il vérifie la syntaxe des scripts, le XAML embarqué, la cohérence de la version entre `AppVersion`, le bandeau WPF et les métadonnées PS2EXE, les noms et références des contrôles WPF, les garde-fous de fermeture, le cycle de vie du runspace et des callbacks WPF différés, la synchronisation des paramètres après restauration d'une sauvegarde, l'état de la tâche planifiée et le manifeste SHA-256.

Le script `tests/Test-ExitLifecycle.ps1` vérifie huit cas non destructifs : admission/refus des scans selon l'état de sortie, rejet ou exécution des callbacks différés selon la valeur du drapeau au moment de leur invocation, liaison des gardes aux fonctions de production et comportement du gestionnaire WPF `Closing` avant l'arrêt des timers. Les tests invoquent les délégués et inspectent le gestionnaire sans créer de fenêtre WPF.

`tests/Test-TrayGesture.ps1` vérifie huit cas non destructifs pour distinguer le clic gauche simple du double-clic gauche et refuser toute restauration sur clic droit. Le clic simple attend le délai système de double-clic ; un double-clic reconnu annule l'action simple en attente. La suite teste la décision pure et vérifie aussi que le timer différé est arrêté par les trois chemins de sortie réels (`Exit-Guard`, `Window.Closing` accepté et `Window.Closed`), tandis que le validateur verrouille son branchement.

`tests/Test-ProcessIdentity.ps1` définit 40 scénarios non destructifs : 9 comparaisons d'identité, 20 décisions de fermeture, 4 validations de l'identité du keeper avant fermeture et 7 vérifications de sélection du keeper. Les cas couvrent notamment les PID, chemins et heures de démarrage manquants ou divergents, les processus Windows critiques, les exécutables sous le dossier Windows, `Windows.old`, l'image compilée de MultiInstance Guard, le mode script PowerShell et la réutilisation de PID lors du choix de l'instance à conserver. Ces cas utilisent des valeurs simulées ; ils ne démarrent pas WPF et ne ferment aucun processus réel.

Le script `tests/Test-StartupTask.ps1` ajoute 9 scénarios simulés : tâche déjà absente, suppression réussie, refus de suppression, tâche toujours présente, erreur de lecture du Planificateur, création réussie, code de création en échec, tâche non visible après création et rejet d'un faux `SystemRoot` contenant un faux `schtasks.exe`. Les appels au Planificateur et au wrapper `Invoke-Schtasks` sont remplacés par des mocks ; en production, `Get-WindowsSystemExecutablePath` utilise `[System.Environment]::SystemDirectory` pour obtenir le chemin OS de `schtasks.exe`, indépendamment de `SystemRoot` hérité et de `PATH`. Aucune tâche réelle n'est manipulée par les tests.
Les cinq suites couvrent **77 scénarios unitaires simulés** au total (12 exclusions globales, 40 cas d'identité/politique de fermeture, 9 cas de tâche planifiée, 8 cas de cycle de vie/fermeture et 8 cas de gestes NotifyIcon). `tests/Validate-Installer.ps1` contrôle statiquement la sauvegarde et la restauration des dossiers lors d'une mise à niveau, le rollback d'une première installation, les prérequis, les raccourcis, le périmètre UAC, la conservation des données et les empreintes des scripts. Ces contrôles ne remplacent pas un essai d'installation sur Windows.

`tests/Test-ProcessSelectionIdentity.ps1` ajoute **9 cas non destructifs** sur la conservation d'une sélection dans l'explorateur : PID, chemin complet et heure de démarrage connue doivent correspondre exactement (chemin comparé sans distinction de casse). Les cas couvrent aussi le PID réutilisé, le chemin modifié et les heures ou chemins inconnus. La fonction pure testée est celle appelée par le rafraîchissement WPF.

`tests/Test-NativeProcessHandle.ps1` ajoute **16 assertions d'intégration Windows**, distinctes des 86 scénarios simulés. Elles compilent les deux helpers C# de production (`NativeProcessSafety` et `ScanStopCallback`), vérifient le type du délégué `AsyncCallback`, les handles de cible et de keeper ainsi que l'identité et la criticité. Un processus enfant contrôlé sort naturellement et son handle keeper reste signalé. Un autre runspace dédié exécute un pipeline `Start-Sleep`, puis le callback CLR réel de `BeginStop` doit terminer le pipeline et fermer le runspace. Après le retour de `Dispatcher.Run()`, l'hôte PowerShell attend jusqu'à 15 secondes la fin de ce nettoyage avant de quitter ; en cas de dépassement, un avertissement est ajouté au journal. Aucun processus tiers n'est terminé : le test n'utilise pas `TerminateProcess`.

`tests/Test-InstallerTransaction.ps1` complète ces suites avec quatre scénarios et 24 assertions : rollback d'une mise à niveau interrompue au deuxième enregistrement de raccourci (après remplacement du premier), rollback d'une première installation, mise à niveau réussie et refus des opérations d'installation/désinstallation concurrentes. Une assertion supplémentaire prouve qu'un `SystemRoot` hérité falsifié, sans exécutable PowerShell à cet emplacement, ne détourne pas la cible du raccourci de désinstallation hors du `SystemDirectory` fourni par l'OS. Le test vérifie aussi la restauration des deux anciens raccourcis et des fichiers préexistants. Il utilise de vrais dossiers temporaires, remplace `WScript.Shell` par un faux objet et lance les deux opérations concurrentes dans des runspaces séparés ; il ne touche pas aux dossiers réels du profil Windows.

**État de validation :** aucun résultat de workflow n'est disponible pour le dernier commit de la PR. Il ne faut donc pas considérer ces vérifications comme réussies avant l'exécution effective de GitHub Actions.

**Non vérifié sur une machine Windows réelle :** démarrage WPF, interactions clic gauche/double-clic/droit et menus du NotifyIcon, séquences répétées réduire/restaurer, UAC, fermeture d'un processus de test réel, installation, désinstallation et génération/exécution PS2EXE. Ces scénarios sont détaillés dans `docs/TESTS.md`.

## Structure du paquet

```text
MultiInstanceGuard/
├── MultiInstanceGuard.ps1
├── Install-MultiInstanceGuard.ps1
├── Uninstall-MultiInstanceGuard.ps1
├── Build-EXE.ps1
├── MultiInstanceGuard.ico
├── README.txt
├── VALIDATION.txt
└── SHA256SUMS.txt
```

## Contributions et signalement de bugs

Les rapports de bugs devraient inclure : version de Windows, version de PowerShell (`$PSVersionTable.PSVersion`), étapes pour reproduire le problème, comportement attendu, comportement observé et extraits pertinents du journal (en retirant les chemins ou informations personnelles si nécessaire).

Pour les problèmes liés à une fermeture automatique, indiquez toujours si le mode global, la règle individuelle et la fermeture automatique étaient activés.
