MULTIINSTANCE GUARD 2.0.4
=======================

Une application Windows pour surveiller les instances multiples d'un même fichier EXE.
Interface WPF sombre, icône dédiée, menu de zone de notification, configuration persistante, exclusions, journal, explorateur
de processus, sauvegarde/restauration de configuration et lancement avec Windows.

INSTALLATION RAPIDE
-------------------
SÉCURITÉ DES LANCEURS BAT
------------------------
Les trois fichiers .bat appellent initialement powershell.exe par recherche de commande.
Lancez-les uniquement depuis une session utilisateur non élevée : ne choisissez jamais
« Exécuter en tant qu'administrateur » et ne les appelez pas depuis un terminal déjà élevé.
L'application et les scripts PowerShell gèrent eux-mêmes leurs éventuelles demandes UAC.
Le raccourci MultiInstance Guard du menu Démarrer utilise, lui, le chemin PowerShell absolu
obtenu via System.Environment.SystemDirectory.

1. Extrayez le dossier complet dans un emplacement permanent.
2. Depuis une session non élevée, double-cliquez sur Launch-MultiInstanceGuard.bat.
3. Acceptez la demande UAC : les privilèges administrateur sont nécessaires pour inspecter
   certains processus et agir sur des applications lancées avec des droits élevés.
4. L'application apparaît dans la zone de notification Windows. Fermez-la via le menu Quitter
   de l'interface ou le menu contextuel de l'icône (la croix réduit dans la zone si cette
   option est activée).

INSTALLATION DANS LE MENU DÉMARRER
---------------------------------
Depuis une session non élevée, double-cliquez sur Install-MultiInstanceGuard.bat, ou exécutez depuis PowerShell :
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-MultiInstanceGuard.ps1

L'installation copie l'application dans %LOCALAPPDATA%\Programs\MultiInstanceGuard et ajoute
un raccourci au menu Démarrer. Les fichiers de configuration restent séparés de l'application.

CRÉER UN EXÉCUTABLE .EXE (OPTIONNEL)
-----------------------------------
Le paquet contient Build-EXE.ps1. Exécutez-le sur Windows avec une connexion Internet :
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-EXE.ps1

Le script installe le module communautaire PS2EXE depuis PowerShell Gallery si nécessaire et
produit dist\MultiInstanceGuard.exe. Le build EXE n'a pas pu être exécuté dans l'environnement
de préparation non-Windows ; le lanceur .bat reste le moyen de démarrage inclus et testé
statiquement ici.

FONCTIONS
---------
- Règles individuelles basées sur le chemin complet de l'exécutable.
- Mode global facultatif avec exclusions Windows, WindowsApps, exclusions intégrées et
  exclusions personnalisées par chemin.
  Ces exclusions ne neutralisent pas les règles individuelles explicitement activées.
- Explorateur des processus visibles : nom, PID, nombre d'instances, chemin, ajout direct
  aux règles, ouverture de l'emplacement et copie du chemin.
- Mode aperçu : les doublons sont journalisés, mais aucun processus n'est fermé.
- Fermeture automatique disponible uniquement après activation explicite et confirmation.
- Conservation de préférence de l'instance la plus ancienne ; l'identité du keeper associe PID et heure de démarrage pour écarter les PID réutilisés, et les parcours global et individuel partagent ce keeper lorsqu'ils ciblent le même exécutable.
- Avant toute fermeture, le keeper est épinglé par un handle natif doté des droits de lecture d'identité et de synchronisation ; PID, chemin et heure de création sont vérifiés sur ce handle. Son état est interrogé à nouveau sur le même handle juste avant chaque fermeture. Si le keeper quitte ou n'est plus vérifiable, aucun doublon du groupe n'est fermé, même si Windows réutilise le PID.
- Protection obligatoire et non désactivable des processus Windows critiques.
- Aucun exécutable situé sous le dossier Windows ne peut être fermé. La racine protégée provient du parent de `[System.Environment]::SystemDirectory`, validé par Windows, et non de la variable `WINDIR` héritée.
- Le PID et l'image EXE de MultiInstance Guard sont protégés.
- Toute donnée d'identité du processus absente, modifiée ou inaccessible bloque la fermeture automatique.
- Notifications, sons, réduction dans la zone de notification et menu contextuel. Les actions du menu sont remises au dispatcher WPF pour éviter de bloquer le callback natif de l’icône.
- Clic gauche simple et double-clic configurables indépendamment pour restaurer la fenêtre depuis l'icône ; le clic droit conserve le menu contextuel.
- Lancement avec Windows via le Planificateur de tâches (privilèges élevés). Les exécutables `schtasks.exe` et `powershell.exe` des raccourcis sont résolus depuis le répertoire système renvoyé par Windows, pas depuis `SystemRoot` hérité ni `PATH`.
- Journal d'activité exportable en TXT ou CSV.
- Sauvegarde/restauration de la configuration JSON.
- Réglage de l'intervalle de scan et du délai anti-notification.

SÉCURITÉ / LIMITES
------------------
- La fermeture automatique est désactivée par défaut : le mode aperçu ne ferme rien.
- Le mode global peut détecter comme doublons des applications qui supportent réellement
  plusieurs instances. Conservez le mode aperçu au départ et ajoutez des exclusions si besoin.
- L'exclusion intégrée évite plusieurs navigateurs, suites bureautiques, launchers de jeux,
  utilitaires et hôtes courants. Elle ne constitue pas une garantie exhaustive.
- La protection des processus critiques, du dossier Windows, de l'EXE MultiInstance Guard et des hôtes PowerShell du mode script est permanente et ne peut pas être désactivée. Cette liste statique reste une barrière supplémentaire, pas une garantie absolue.
- La cible est ouverte avec les droits natifs minimaux PROCESS_QUERY_LIMITED_INFORMATION et PROCESS_TERMINATE ; PID, chemin, heure de création et IsProcessCritical sont vérifiés sur ce handle, qui est aussi utilisé pour TerminateProcess.
- Le keeper est épinglé avec PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE ; WaitForSingleObject vérifie le même processus avant chaque fermeture, sans résoudre à nouveau son PID.
- `schtasks.exe` et le PowerShell ciblé par les raccourcis sont résolus depuis `[System.Environment]::SystemDirectory`, et non depuis le `SystemRoot` hérité du processus parent ni via `PATH`.
- L'heure de création native est convertie en heure locale pour correspondre à System.Diagnostics.Process.StartTime.
- En mode EXE compilé, si le chemin de l'application ne peut pas être déterminé, aucune fermeture automatique n'est autorisée.
- L’interface principale utilise une fenêtre WPF non modale et sa propre boucle Dispatcher ; cela évite qu’une fenêtre ShowDialog masquée perturbe les menus de l’icône de notification.
- L’inventaire des processus et la lecture de leurs métadonnées sont exécutés dans un runspace PowerShell séparé. Le regroupement, l’évaluation des règles et les mises à jour WPF restent sur le Dispatcher. Les scans sont sérialisés ; un résultat automatique est invalidé si une transition pause/reprise intervient pendant le scan, même si la surveillance a repris avant sa finalisation. Les analyses manuelles restent explicites.
- Une fermeture effective via la croix WPF invalide les callbacks de notification déjà en file ; la fermeture annulée pour réduire dans la zone de notification laisse l'application active.
- L'application ne désactive pas de services Windows, ne modifie pas les exécutables surveillés
  et ne collecte aucune donnée réseau.
- Les paramètres et journaux sont stockés dans : %APPDATA%\MultiInstanceGuard

PRÉREQUIS
---------
- Windows 10 ou Windows 11.
- Windows PowerShell 5.1 (intégré à Windows).
- WPF / .NET Framework Windows.

DÉSINSTALLATION
---------------
Depuis une session non élevée, double-cliquez sur Uninstall-MultiInstanceGuard.bat, ou exécutez depuis PowerShell :
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-MultiInstanceGuard.ps1

Le script supprime l'application installée, son raccourci et sa tâche de démarrage, mais
conserve volontairement %APPDATA%\MultiInstanceGuard pour ne pas effacer vos règles/journaux.

AJOUT 2.0.4 — ZONE DE NOTIFICATION ET ARRÊT
------------------------------------------
- Les réglages de restauration au clic gauche et au double-clic sont indépendants et
  enregistrés dans la configuration JSON.
- Une fermeture réelle de la fenêtre marque l'arrêt avant de stopper les timers ;
  les callbacks de notification déjà en attente sont ignorés après cette demande.
- Huit contrôles non destructifs vérifient l'admission des scans, les callbacks
  différés et le gestionnaire WPF Closing. Ils n'ouvrent pas de fenêtre WPF.

AJOUT 2.0.4 — INTERACTIONS DE LA ZONE DE NOTIFICATION
------------------------------------------------------
- Le clic gauche simple et le double-clic gauche disposent de réglages indépendants pour restaurer la fenêtre. Le clic simple attend le délai système de double-clic ; un double-clic annule sa restauration en attente et le clic droit conserve le menu sans restaurer.
- Le timer du clic simple en attente est arrêté lors d'une sortie réelle, y compris par la croix WPF, et lors de la destruction de la fenêtre.
- Les préférences sont chargées, enregistrées et restaurées avec la configuration JSON.
- La fermeture effective via la croix marque la sortie avant l'arrêt des timers ; la réduction dans la zone de notification annule la fermeture sans déclencher la sortie.
- Les cinq suites automatisées comportent 77 cas non destructifs : 12 exclusions globales, 40 cas d'identité/fermeture, 8 contrôles du cycle de sortie, 9 transitions simulées de tâche planifiée/résolution du binaire système et 8 combinaisons de gestes NotifyIcon (clic gauche simple/double, préférences indépendantes et rejet du clic droit). Leur exécution doit être confirmée sur Windows PowerShell 5.1.
- `tests/Test-InstallerTransaction.ps1` couvre quatre scénarios et 24 assertions sur dossiers temporaires, dont un cas prouvant qu'un `SystemRoot` hérité falsifié ne détourne pas la cible PowerShell du raccourci de désinstallation.
- `tests/Test-StartupTask.ps1` contient 9 cas, dont un test qui fournit un faux SystemRoot avec un faux schtasks.exe et confirme que le chemin choisi reste celui du répertoire système fourni par Windows.
- `tests/Test-NativeProcessHandle.ps1` ajoute 16 contrôles d'intégration Windows, distincts des 77 cas simulés : compilation des deux helpers C# de production (`NativeProcessSafety` et `ScanStopCallback`), vérification du délégué `AsyncCallback`, PID invalide, handles à droits minimaux de la cible et du keeper, identité PID/chemin/heure, criticité Windows et signalement persistant du handle après la sortie naturelle d'un processus enfant. Un test démarre aussi un pipeline `Start-Sleep` dans un runspace isolé puis confirme que le callback CLR réel de `BeginStop` termine le pipeline et ferme ce runspace. Après la fermeture du Dispatcher WPF, le script attend jusqu'à 15 secondes la fin de ce nettoyage avant de laisser l'hôte PowerShell quitter ; un dépassement est écrit dans le journal. Aucun processus tiers n'est terminé par cette suite.

CORRECTIF 2.0.3 — IDENTITÉ DES PROCESSUS
---------------------------------------
- L'heure de démarrage capturée dans l'inventaire est comparée à celle du PID juste avant toute fermeture.
- Si le chemin ou l'heure de démarrage ne peut pas être vérifié, la fermeture automatique est refusée.
- Quarante cas de test non destructifs couvrent 9 comparaisons d'identité, 20 décisions de fermeture, 4 validations d'identité du keeper et 7 sélections du keeper ; leur exécution Windows doit être confirmée sur le commit de la PR.
- L’inventaire de processus est réalisé en arrière-plan ; les handles `Process` sont libérés dans le worker, sans transférer d’objets `Process` vers l’interface.
- La fermeture de l'application demande l'arrêt asynchrone du worker ; les résultats obsolètes ne sont pas appliqués après une mise en pause.

CORRECTIF 2.0.2 — MENU DE LA ZONE DE NOTIFICATION
-------------------------------------------------
- Remplacement de la fenêtre principale modale ShowDialog() par Show() + Dispatcher.Run().
- Les événements de menu de l’icône sont désormais mis en file sur le dispatcher WPF,
  afin que le callback natif de Windows retourne immédiatement.
- Destruction propre du NotifyIcon et du ContextMenuStrip à la fermeture.
- Pour mettre à jour une installation existante, fermez l’ancienne version puis relancez
  Install-MultiInstanceGuard.bat depuis cette archive.
