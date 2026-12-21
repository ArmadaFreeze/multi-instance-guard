# Validation et tests — MultiInstance Guard

## Validation automatisée

Dans `main`, le workflow **Windows static validation** (`.github/workflows/windows-static-validation.yml`) se déclenche sur les pushes vers `main`, les Pull Requests visant `main` et le déclenchement manuel. La définition présente dans `feature/async-process-inventory` ajoute les pushes vers `feature/**`, `fix/**` et `ci/**`. Le workflow **Installer contract validation** de cette branche suit désormais les mêmes familles de branches. Pour un événement `pull_request`, GitHub utilise la définition de workflow de la branche de base : ajouter des filtres `push` uniquement dans la branche de la PR ne change donc pas le déclencheur des Pull Requests. La version de base dans `main` déclenche le workflow installateur sur les pushes `main` et `feature/**`. La présence d'un workflow ne vaut pas preuve d'exécution : seul un run associé au SHA contrôlé confirme que les tests ont été lancés. La PR #25 propose de retirer le filtre de base de l'événement `pull_request` pour inclure aussi les PR empilées sur `feature/**` et les autres branches de travail ; tant que cette proposition n'est pas intégrée dans `main`, utilisez le déclenchement manuel pour une PR dont la base n'est pas `main`.

## Déclencher la validation sur une branche de travail

Pour obtenir un résultat CI sur une branche `feature/*`, `fix/*` ou `ci/*`, poussez un commit sur cette branche : les deux workflows présents dans cette branche déclarent un déclencheur `push` pour ces préfixes. Le commit doit contenir les fichiers de workflow et les tests correspondants.

Pour un lancement manuel :

1. Ouvrez l'onglet **Actions** du dépôt.
2. Sélectionnez **Windows static validation**.
3. Choisissez la branche exacte à contrôler dans le sélecteur de branche.
4. Lancez **Run workflow**.
5. Ouvrez l'exécution et vérifiez le commit SHA affiché, le job et son résultat final.

Le workflow de validation statique existe également sur `main`, ce qui le rend disponible pour un lancement manuel. Le fichier du workflow dans la branche de travail ajoute ses déclencheurs `push` et doit être conservé cohérent avec les tests qu'il appelle.

Pour une Pull Request vers `main`, GitHub utilise la définition de workflow de la branche de base pour décider du déclenchement. Les modifications de déclencheurs présentes uniquement dans la branche source n'activent pas à elles seules un nouveau déclencheur `pull_request`. C'est pourquoi la suite `Validate-Project.ps1` doit appeler directement les tests ajoutés dans la branche, afin qu'ils soient exécutés par le workflow de base qui valide la PR.

Ne notez pas une validation comme réussie sur la seule présence du workflow : consignez le SHA réellement testé et le statut du run. Si aucun run n'est créé, classez le contrôle comme **non exécuté** et vérifiez les permissions GitHub Actions et les paramètres du dépôt.

Le workflow utilise un runner Windows 2022 et Windows PowerShell 5.1. Il exécute `tests/Validate-Project.ps1`, qui vérifie le parsing PowerShell, le XAML, les références WPF et plusieurs invariants de sécurité. Le validateur appelle ensuite les suites suivantes dans le même job :

- `tests/Test-ProcessIdentity.ps1` : 40 cas non destructifs (9 comparaisons d'identité, 20 décisions de fermeture, 4 vérifications du keeper avant fermeture et 7 sélections du keeper).
- `tests/Test-ProcessSelectionIdentity.ps1` : 9 cas non destructifs pour la conservation de la sélection dans l'explorateur ; PID identique, chemin complet insensible à la casse et heure de démarrage connue doivent tous correspondre. Les cas négatifs couvrent la réutilisation d'un PID, un chemin différent, une heure inconnue et les chemins absents.
- `tests/Test-NativeProcessHandle.ps1` : 16 assertions d'intégration Windows. Le test extrait et compile les deux helpers C# de production (`NativeProcessSafety` et `ScanStopCallback`), vérifie que le callback `BeginStop` expose un délégué CLR `AsyncCallback`, puis contrôle les droits minimaux et l'identité PID/chemin/heure des handles cible et keeper. Un processus PowerShell enfant contrôlé sort naturellement ; le même handle keeper doit passer de l'état actif à l'état signalé. Un second runspace isolé exécute `Start-Sleep` : un probe CLR de test capture l'état `Stopped` du pipeline avant que le callback de production dispose de l'objet `PowerShell`, puis ne signale la fin qu'après le retour du callback ; la suite vérifie aussi le runspace `Closed`. Aucun `TerminateProcess` n'est appelé ; tous les handles natifs et objets de test sont libérés dans `finally`.
- `tests/Test-GlobalExclusions.ps1` : 12 cas non destructifs sur les exclusions Windows, WindowsApps, intégrées et personnalisées, la comparaison insensible à la casse et les préférences d'activation ; une assertion AST vérifie que les exclusions globales ne court-circuitent pas les règles individuelles.
- `tests/Test-ExitLifecycle.ps1` : 8 contrôles du cycle d'arrêt (admission/refus d'un nouveau scan, exécution ou rejet d'un délégué différé selon l'état de sortie, et vérification que le gestionnaire WPF `Closing` marque la sortie avant l'arrêt des timers lorsqu'une vraie fermeture est demandée).
- `tests/Test-TrayGesture.ps1` : 8 cas non destructifs pour l'indépendance du clic gauche simple et du double-clic ; les clics droits ne déclenchent jamais la restauration.
- `tests/Test-StartupTask.ps1` : 9 cas de transitions simulées de la tâche de démarrage ; le wrapper `Invoke-Schtasks` est remplacé par un faux résultat, et un test dédié remplace `SystemRoot` par un faux répertoire contenant un faux `schtasks.exe` pour vérifier que le chemin obtenu reste celui de l'API système. Aucune tâche réelle n'est manipulée.
- `tests/Validate-Installer.ps1` : vérification statique des contrats d'installation/désinstallation et des empreintes des scripts concernés.
- `tests/Test-InstallerTransaction.ps1` : quatre scénarios de déploiement sur des répertoires temporaires.

Les **86 cas unitaires simulés** ci-dessus restent distincts des **16 assertions d'intégration natives** : ces dernières compilent les deux helpers C# et appellent les API Windows sur le processus PowerShell de test et sur un processus enfant contrôlé qui sort naturellement ; elles vérifient aussi le callback réel sur un pipeline/runspace de test isolé. Aucun processus tiers n'est terminé par l'API native. Elles sont exécutées par `Validate-Project.ps1` sur le runner Windows 2022.

- parsing de tous les fichiers PowerShell avec le parseur officiel ;
- cohérence de la constante `AppVersion` avec le bandeau WPF et les deux métadonnées de version PS2EXE ;
- extraction et validation XML du XAML embarqué ;
- unicité des noms x:Name ;
- résolution des références littérales Get-Control ;
- vérification des invariants de sécurité : mode aperçu initial, mode global désactivé, exclusion du PID applicatif et de son image EXE, protection des noms critiques, du drapeau natif IsProcessCritical et des chemins sous Windows, identité PID/chemin/heure vérifiée sur le handle cible à droits minimaux avant TerminateProcess(), et keeper épinglé par un handle PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE dont l'état est relu avant chaque fermeture ;
- vérification que la racine Windows protégée est dérivée du parent de `[System.Environment]::SystemDirectory`, après validation du chemin absolu existant, et non de la variable d'environnement `WINDIR` ;
- vérification que `MouseClick` démarre un délai égal à `SystemInformation.DoubleClickTime` au lieu de restaurer immédiatement ;
- vérification que `MouseDoubleClick` annule le clic simple en attente, ne restaure qu'à gauche et passe par le Dispatcher WPF ;
- vérification des deux préférences indépendantes et de leur synchronisation au chargement, à l'enregistrement et après restauration JSON ;
- vérification de l'acheminement des actions de la zone de notification vers le Dispatcher WPF et de la libération des ressources ;
- vérification de l'état réel de la tâche de démarrage, de la remontée des erreurs de suppression et de la restauration de la case UI en cas d'échec ;
- vérification que les chemins de `schtasks.exe` et du PowerShell ciblé par le raccourci installateur proviennent de `[System.Environment]::SystemDirectory`, indépendamment de `SystemRoot` hérité et de `PATH` ;
- vérification des sept entrées SHA-256 de `SHA256SUMS.txt` : six fichiers texte avec normalisation des fins de ligne et préservation du BOM, plus l'icône binaire comparée octet par octet ;
- vérification que la désactivation du démarrage distingue une tâche déjà absente d'une erreur réelle et ne masque pas un refus d'accès au planificateur ;
- vérification que le handle cible demande PROCESS_QUERY_LIMITED_INFORMATION et PROCESS_TERMINATE, que le PID, le chemin, l'heure locale et IsProcessCritical sont lus sur ce handle et que TerminateProcess réutilise le même handle ;
- vérification que le keeper est épinglé sur un autre handle PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, que PID/chemin/heure sont lus sur ce handle et que WaitForSingleObject vérifie le même objet noyau avant chaque TerminateProcess ;
- vérification que FILETIME est converti en heure locale pour correspondre à Process.StartTime ;
- vérification que l'heure de démarrage capturée dans le worker est utilisée dans les deux parcours d'application des règles ;
- validation du répertoire système obtenu via `[System.Environment]::SystemDirectory`, des chemins `APPDATA`/`LOCALAPPDATA` et de Windows PowerShell 5.1 avant les effets de bord de l'installateur, de la présence des deux raccourcis et du retrait limité à la tâche par UAC ;
- vérification statique que l'installateur et le désinstalleur partagent le même mutex global par SID, que les opérations concurrentes s'arrêtent avant les modifications et que le verrou est libéré après le traitement ;
- vérification statique du contrat de rollback transactionnel : les deux dossiers existants sont sauvegardés avant toute mutation, une erreur doit déclencher leur restauration et une restauration incomplète doit conserver et signaler la sauvegarde ;
- vérification par exécution du système de fichiers du rollback et du succès d'une mise à niveau, du nettoyage d'une première installation échouée et du rejet d'une seconde installation concurrente ;
- tests purs du compteur de génération de surveillance : une pause suivie d'une reprise pendant le scan invalide le résultat automatique, tandis qu'un scan manuel reste explicite.

Le script `tests/Test-ProcessIdentity.ps1` extrait uniquement les fonctions de décision pures depuis l'AST PowerShell. Le script `tests/Test-StartupTask.ps1` extrait `Set-StartupTask` et remplace `Invoke-Schtasks` par un double de test ; en production, `Get-WindowsSystemExecutablePath` obtient `[System.Environment]::SystemDirectory` auprès de l'OS et construit le chemin explicite de `schtasks.exe`, sans dépendre de `SystemRoot` hérité ni de `PATH`. La suite startup vérifie qu'un faux `SystemRoot` contenant un faux `schtasks.exe` ne détourne pas ce chemin. Les suites n'ouvrent aucune fenêtre, ne créent/suppriment aucune tâche réelle et n'appellent jamais `Kill()` sur un processus réel. `tests/Validate-Installer.ps1` analyse les scripts et vérifie leur contrat statique ; il n'exécute pas l'installation ou la désinstallation. `tests/Validate-Project.ps1` vérifie également que les trois anciens wrappers BAT sont absents du dépôt et que `README.md`, `README.txt` et `docs/INSTALLATION.md` demandent d'ouvrir Windows PowerShell 5.1 depuis le menu Démarrer avant d'exécuter un script par son chemin complet. `tests/Test-InstallerTransaction.ps1` lance l'installateur réel du dépôt avec `SystemRoot`, `APPDATA` et `LOCALAPPDATA` redirigés vers des dossiers temporaires, et remplace seulement l'objet COM `WScript.Shell` par un faux objet qui écrit des fichiers de raccourcis factices.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification, exercer le vrai COM Windows Script Host / Task Scheduler / UAC ou tester une fermeture de processus réelle.

## Tests d'installation transactionnelle

`tests/Test-InstallerTransaction.ps1` est appelé par `tests/Validate-Project.ps1` dans le même job Windows PowerShell 5.1 que les autres contrôles. La définition de `installer-validation.yml` portée par cette branche ajoute également une étape directe qui lance cette suite sur les pushes de la branche ; la version de ce workflow dans `main` lance les contrats installateur mais ne contient pas cette étape transactionnelle explicite. Pour une Pull Request vers `main`, le workflow `Windows static validation` utilise le `Validate-Project.ps1` de la révision testée, qui appelle la suite transactionnelle. Le test exécute quatre scénarios et verrouille **24 assertions** sur de vrais fichiers et dossiers temporaires, mais sans écrire dans le profil Windows de l'utilisateur. La mise à niveau réussie injecte un `SystemRoot` falsifié sans y placer `powershell.exe` et vérifie que le raccourci de désinstallation vise le PowerShell résolu depuis `[System.Environment]::SystemDirectory` :

- **Mise à niveau interrompue :** provoque une erreur lors de la deuxième sauvegarde de raccourci, après le remplacement du raccourci de l'application et la copie des fichiers du paquet ; vérifie la restauration de l'ancien script, du README, des deux anciens raccourcis, d'un fichier non géré et du groupe du menu Démarrer.
- **Première installation interrompue :** provoque la même erreur après création des destinations et vérifie que seuls les dossiers créés par l'appel sont retirés.
- **Mise à niveau réussie :** vérifie que le script applicatif du paquet a été copié, que les fichiers non gérés sont conservés et que les deux raccourcis factices ont été écrits.
- **Verrou partagé installateur/désinstalleur :** détient le mutex global propre au SID sur le thread principal et lance, dans des runspaces séparés, l'installateur puis le désinstallateur ; les deux doivent être refusés avant toute opération COM ou modification des dossiers. Des marqueurs confirment que les destinations restent intactes.

Le test remplace uniquement l'activation COM de `WScript.Shell` par un objet factice ; les chemins Windows et profils sont redirigés vers l'arborescence temporaire du test. Aucun raccourci réel, objet COM Windows, tâche planifiée, élévation UAC ou installation sous le vrai `%LOCALAPPDATA%` n'est utilisé. Le cas de rollback lui-même incomplet reste contrôlé statiquement par `tests/Validate-Installer.ps1`, qui vérifie que la sauvegarde n'est pas effacée lorsque la restauration échoue.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 de test, après chaque changement qui touche l'interface, le moteur de surveillance, le démarrage ou l'arrêt. Pour les essais de fermeture, utiliser exclusivement un petit exécutable de test contrôlé.

| Domaine | Vérification |
|---|---|
| Démarrage | Lancement de `MultiInstanceGuard.ps1` depuis Windows PowerShell 5.1 ouvert depuis le menu Démarrer, et lancement EXE ; mode STA, demande UAC et annulation UAC ; activation/désactivation de la tâche planifiée et remontée d'un échec de suppression. |
| Interface | Ouverture des quatre espaces, redimensionnement, réduction et restauration répétées ; fermeture par le bouton X avec « Réduire dans la zone de notification » activé puis désactivé ; navigation clavier et focus visible sur boutons, champs, onglets, cellules et listes ; noms accessibles avec un lecteur d'écran ; actions de sélection désactivées avant sélection ; états vides des listes. |
| Zone de notification | Clic gauche simple (restauration après le délai système de double-clic) et double-clic gauche (restauration configurable séparément) ; un double-clic ne doit pas déclencher aussi l'action simple en attente. Clic droit (menu contextuel sans restauration), Ouvrir, Analyser, Pause, Reprendre et Quitter. Vérifier la persistance des deux réglages après enregistrement et restauration JSON. |
| Surveillance | Analyse manuelle et périodique, absence de chevauchement, pause/reprise et processus qui disparaissent pendant le scan ; vérifier que la sélection reste uniquement si PID + chemin + heure de démarrage correspondent, et se vide si l'heure est inconnue, si le processus a disparu ou ne correspond plus au filtre. Vérifier aussi qu'un processus déjà protégé ne peut pas être ajouté une seconde fois via l'action contextuelle. |
| Asynchronisme | Vérifier que l'inventaire s'exécute hors du dispatcher, que plusieurs demandes ne créent pas de scans concurrents, que le menu de notification reste réactif et que l'indicateur de progression apparaît au début puis disparaît après succès, erreur et arrêt. |
| Pause et arrêt | Mettre en pause puis reprendre avant la fin d'un scan automatique (le résultat doit rester invalide), vérifier qu'une analyse manuelle depuis l'icône reste possible sans reprendre la surveillance, puis quitter pendant un scan et vérifier l'arrêt/libération du worker sans attente bloquante. |
| Identité processus | Vérifier PID, chemin et heure de démarrage avant fermeture ; si l'heure de démarrage est inaccessible ou change, la fermeture automatique doit être refusée. |
| Règles | Ajout, activation, désactivation, suppression et détection de plusieurs instances de test. |
| Sécurité | Mode aperçu, exclusions, confirmation de fermeture et vérification qu'aucun processus non ciblé n'est fermé. |
| Données | Sauvegarde/restauration de configuration, cohérence du timer et des cases du menu natif après restauration, vérification de présence/suppression de la tâche de démarrage Windows et cohérence de la case UI en cas d'échec, configuration corrompue, export TXT/CSV et rotation du journal. |
| Installation | Installation propre, prévalidation de l'environnement, création des deux raccourcis, lancer deux opérations simultanées pour le même compte (deux installateurs, ou un installateur et un désinstalleur ; la seconde doit s'arrêter sans modifier les destinations), rollback d'une première installation échouée, sauvegarde/restauration des dossiers lors d'une mise à niveau interrompue, confirmation OUI, UAC limité à la tâche, échec/annulation sans suppression des fichiers, conservation des données et réinstallation. |
| Distribution | Génération PS2EXE et exécution de l'EXE sur une installation Windows propre. |

## Règle de compte rendu

Pour chaque essai, consigner séparément :

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC ou de la génération EXE.

## Tests du cycle d'arrêt et des callbacks différés

`tests/Test-ExitLifecycle.ps1` extrait `Test-ScanAdmission` et `New-QueuedUiCallback` depuis l'AST du script principal. Il ne démarre pas WPF, ne crée aucun runspace et n'interagit pas avec un véritable Dispatcher.

Les huit contrôles couvrent :

- le refus d'une nouvelle analyse après le passage de `ExitRequested` à `$true`, et son acceptation avant la fermeture ;
- un callback construit avant la demande de fermeture, mais invoqué après le changement du drapeau : il doit être ignoré ;
- un callback invoqué pendant le fonctionnement normal : il doit s'exécuter ;
- deux assertions structurelles confirmant que la garde de `Invoke-GuardScan` précède la création du runspace et que `Queue-UiAction` enveloppe le délégué avant `Dispatcher.BeginInvoke` ;
- deux assertions sur le gestionnaire WPF `Closing` : la branche qui masque la fenêtre dans la zone de notification retourne sans demander la sortie, tandis qu'une vraie fermeture définit `ExitRequested` avant l'arrêt des timers.

Cette suite verrouille les décisions pures et les points d'intégration dans le code. En complément, `tests/Validate-Project.ps1` contrôle statiquement le chemin d'arrêt asynchrone : `BeginStop` reçoit l'objet `PowerShell` comme `AsyncState` et utilise un délégué `AsyncCallback` statique compilé en C#. Le callback CLR récupère l'objet, appelle `EndStop`, puis libère `PowerShell` et ferme/libère le runspace. Il n'exécute aucun script PowerShell sur le thread de callback : Microsoft précise qu'un délégué `AsyncCallback` construit par conversion d'un scriptblock peut échouer lorsque ce thread ne possède pas de runspace PowerShell par défaut. Le validateur interdit donc le retour à ce modèle. Il vérifie aussi que les références de scan sont effacées et qu'aucun `Stop()` synchrone n'est appelé dans le callback. Le smoke test vérifie le retour réel de `BeginStop`/`EndStop`, l'état `Stopped` du pipeline, la fermeture du runspace isolé et le signal de fin du callback. Le validateur vérifie en outre que, après le retour de `Dispatcher.Run()`, l'hôte PowerShell attend jusqu'à 15 secondes le nettoyage asynchrone avant de quitter, et journalise un avertissement en cas de dépassement. Ces contrôles ne remplacent pas les essais interactifs de fermeture WPF/WinForms, du tray et de l'arrêt de l'interface pendant un scan.

## Tests des gestes de la zone de notification

`tests/Test-TrayGesture.ps1` extrait `Test-TrayRestoreGesture` depuis l'AST de l'application et vérifie huit combinaisons : clic gauche simple activé/désactivé, double-clic gauche activé/désactivé, clic droit simple/double et les deux préférences désactivées. Cette suite teste la décision pure ; elle ne crée pas de véritable `NotifyIcon` ni de fenêtre WPF.

Le validateur statique relie cette décision aux gestionnaires de production : le premier `MouseClick` démarre un `DispatcherTimer` réglé sur `SystemInformation.DoubleClickTime`, le gestionnaire `MouseDoubleClick` arrête ce timer et ne restaure que pour le bouton gauche. Ainsi, un double-clic gauche n'exécute pas aussi l'action de clic simple en attente, et un double-clic droit ne restaure pas la fenêtre. La suite vérifie aussi que le timer en attente est arrêté par `Exit-Guard`, par `Window.Closing` lorsqu'une vraie fermeture est acceptée et par `Window.Closed`.

La reconnaissance réelle des gestes, le délai système, le menu contextuel et la restauration effective doivent toujours être essayés sur Windows 10/11.

## Tests d'identité et de décision de fermeture

Le workflow exécute `tests/Validate-Project.ps1` sous Windows PowerShell 5.1 ; ce validateur appelle aussi `tests/Test-ProcessIdentity.ps1` dans le même job afin que les deux suites restent couvertes même lorsque GitHub utilise la définition de workflow de la branche de base. Le script de test extrait les fonctions pures de l'AST PowerShell et exécute 9 cas de comparaison d'identité, 20 cas de politique de fermeture, 4 cas de validation du keeper avant fermeture et 7 cas de sélection du keeper (40 au total). Ils couvrent notamment les PID, chemins et heures de démarrage manquants ou divergents, les noms de processus Windows critiques, le drapeau natif IsProcessCritical (et le refus sur erreur de requête), les chemins sous Windows et le cas `Windows.old`, l'image compilée de MultiInstance Guard, ainsi que la réutilisation d'un PID, les heures de démarrage inconnues et le keeper partagé entre les deux parcours. Ces tests ne démarrent pas WPF et ne ferment aucun processus réel.
