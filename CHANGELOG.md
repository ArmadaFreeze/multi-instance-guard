# Changelog

## [2.0.4] - 2026-12-21

### Sécurité
- La décision de fermeture interroge le drapeau critique natif Windows avec `IsProcessCritical` en complément des protections par nom et chemin.
- Toute erreur d'ouverture du handle ou de lecture du drapeau critique bloque la fermeture automatique.
- La cible est ouverte avec les seuls droits PROCESS_QUERY_LIMITED_INFORMATION et PROCESS_TERMINATE ; PID, chemin, heure de création et criticité sont vérifiés sur ce même handle, utilisé ensuite par TerminateProcess.
- L'heure FILETIME native est convertie en heure locale pour correspondre à Process.StartTime, quel que soit le fuseau horaire Windows.
- Le keeper est épinglé par un handle natif PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE ; WaitForSingleObject vérifie ce même processus avant chaque fermeture, neutralisant le risque de réutilisation de PID.
- La racine Windows protégée est dérivée du parent de `[System.Environment]::SystemDirectory`, après validation du chemin fourni par l'API système ; elle ne dépend plus de `WINDIR` hérité.
- La création et la suppression de la tâche de démarrage résolvent `schtasks.exe` depuis `[System.Environment]::SystemDirectory`, sans dépendre de `SystemRoot` hérité ni de `PATH`, y compris lors de l'appel UAC du désinstalleur. L'installateur résout aussi le `powershell.exe` de ses raccourcis depuis ce répertoire système.
- Retrait des trois points d'entrée BAT : leur appel de `powershell.exe` par recherche de commande permettait un détournement depuis le dossier courant ou `PATH`. Le lancement portable et les scripts d'installation/désinstallation s'effectuent désormais depuis Windows PowerShell 5.1 ouvert depuis le menu Démarrer ; les raccourcis installés utilisent le chemin système absolu. L'installateur retire également les anciens wrappers des installations existantes.
- Le mode aperçu reste le comportement par défaut ; aucune fermeture automatique n'est activée implicitement.

### Tests de sécurité
- Le smoke test Windows compile `NativeProcessSafety` et `ScanStopCallback` depuis le code de production et vérifie 16 assertions d'intégration, dont le type CLR `AsyncCallback`, la persistance du signalement du handle keeper après la sortie naturelle d'un processus enfant et l'arrêt réel d'un pipeline suivi de la fermeture du runspace par le callback `BeginStop` ; aucun processus tiers n'est terminé par ce test.
- `tests/Test-StartupTask.ps1` vérifie qu'un `SystemRoot` falsifié contenant un faux `schtasks.exe` n'influence pas le chemin de l'exécutable système ; la suite passe à 9 cas et le total simulé à 77.
- Ajout d'un cas de régression pour un processus marqué critique par Windows : la suite d'identité passe à 40 cas non destructifs (9 comparaisons, 20 politiques, 4 identités keeper et 7 sélections keeper).
- La validation statique vérifie les droits natifs minimaux, la vérification d'identité/criticité sur le même handle que TerminateProcess, la libération de ce handle et le refus lorsque Windows renvoie une erreur.

### Interface et configuration
- Ajout d'un réglage visible et indépendant pour restaurer la fenêtre au double-clic sur l'icône de notification.
- Les préférences clic gauche et double-clic sont chargées, enregistrées et restaurées avec la configuration JSON.
- Le clic gauche simple attend le délai système de double-clic ; un double-clic gauche annule la restauration simple en attente et applique uniquement sa préférence. Le double-clic droit ne restaure pas la fenêtre.
- La fermeture effective via la croix WPF marque aussi la sortie avant l'arrêt des timers ; la réduction dans la zone de notification annule la fermeture sans déclencher la sortie.

### Validation
- `tests/Test-NativeProcessHandle.ps1` comporte 16 contrôles d'intégration Windows, dont l'exécution réelle du callback `BeginStop` sur un pipeline isolé et la fermeture du runspace correspondant. Aucun processus tiers n'est terminé par cette suite.
- Extension du validateur statique pour vérifier les contrôles WPF, le branchement des événements clic gauche/double-clic et la synchronisation des préférences.
- Les scans ne démarrent plus après la demande de sortie et les callbacks différés sont rejetés au moment de leur exécution.
- Le callback de `BeginStop` utilise désormais un délégué CLR statique compilé en C#, et non un scriptblock PowerShell converti en `AsyncCallback`, car le callback peut s'exécuter sur un thread sans runspace PowerShell par défaut.
- Après fermeture du Dispatcher, l'hôte PowerShell attend jusqu'à 15 secondes la fin du callback de nettoyage du scan ; le validateur et le smoke test natif vérifient le signal de fin.
- `tests/Test-ExitLifecycle.ps1` comporte huit contrôles non destructifs reliant ces protections aux points d'entrée de production, notamment la branche de réduction et la fermeture effective de la fenêtre.
- Ajout de `tests/Test-TrayGesture.ps1` : huit cas non destructifs couvrent les préférences indépendantes de clic gauche simple/double-clic et le rejet des clics droits ; le timer de distinction est contrôlé statiquement. Le test vérifie aussi l'arrêt du timer en attente dans `Exit-Guard`, `Window.Closing` accepté et `Window.Closed`.
- Les essais interactifs WPF/NotifyIcon restent à exécuter sur Windows ; aucun résultat runtime n'est présumé.




## [2.0.3] - 2026-12-21

### Sécurité
- La fermeture automatique exige une identité complète et revalidée : PID, chemin complet et heure de démarrage capturée pendant l'inventaire.
- Avant toute fermeture, le keeper est revalidé par PID, chemin et heure de démarrage ; chaque cible est refusée si son handle indique que le keeper a quitté.
- Toute donnée d'identité manquante, inaccessible ou incohérente bloque la fermeture.
- La protection des processus Windows critiques est obligatoire et ne peut pas être désactivée par l'interface ou une ancienne configuration.
- Les exécutables situés sous le dossier Windows, le PID courant de l'application et les instances utilisant le même EXE compilé sont protégés.
- En mode compilé, si le chemin de l'EXE applicatif ne peut pas être déterminé, toute fermeture automatique est refusée.
- Le mode aperçu reste le comportement par défaut ; la fermeture automatique demeure opt-in.

### Corrections
- Les exclusions Windows, WindowsApps, intégrées et personnalisées filtrent désormais uniquement le mode global ; les règles individuelles restent évaluées indépendamment.
- La sortie bloque toute nouvelle analyse et ignore les callbacks WPF déjà en attente : le délégué revérifie le drapeau de sortie au moment de son exécution.

### Performance et stabilité
- L'inventaire des processus et la lecture de leurs métadonnées s'effectuent dans un runspace PowerShell dédié.
- Les handles des objets Process sont libérés dans le worker ; seules les métadonnées sont transmises à l'interface.
- Les scans sont sérialisés ; les mises à jour WPF restent sur le Dispatcher.
- Les nouveaux scans sont refusés dès la demande de fermeture ; les callbacks de notification déjà en file revalident l'état de sortie avant l'action et conservent leur délégué jusqu'à son invocation différée.
- Le clic gauche sur l'icône de notification peut restaurer la fenêtre via le Dispatcher WPF ; le réglage est persistant et le clic droit conserve le menu contextuel.
- Le keeper mémorisé associe désormais le PID à l'heure de démarrage ; un PID réutilisé n'est plus reconnu comme l'ancienne instance.
- Lorsque le mode global et une règle individuelle couvrent le même programme, les deux parcours partagent le même keeper pour éviter des décisions contradictoires.
- Un compteur d'état invalide tout résultat de scan automatique si une pause puis une reprise survient avant sa finalisation ; les scans manuels restent explicitement séparés.
- Une analyse manuelle depuis le menu de notification ne lève pas la pause de la surveillance automatique.
- La restauration d'une configuration synchronise l'intervalle réel du timer, les états du menu de notification et la tâche planifiée de démarrage Windows.
- L'état de la tâche de démarrage est inspecté via l'API du Planificateur ; la suppression par `Unregister-ScheduledTask` propage les erreurs et confirme l'absence avant d'enregistrer « désactivé ».
- En cas d'échec d'application, les paramètres et la case UI sont réconciliés avec l'état réel vérifié de la tâche, ou conservent la dernière valeur connue si l'inspection échoue.
- Le désinstallateur demande une confirmation explicite, valide les chemins du profil d'origine, limite l'UAC à la suppression de la tâche, confirme son absence et quitte son dossier courant avant d'effacer les fichiers ; toute erreur interrompt le retrait.
- Les hôtes `powershell.exe` et `pwsh.exe` sont protégés en mode script pour ne pas fermer une instance hébergeant MultiInstance Guard.

### Qualité et validation
- Ajout de 9 cas de comparaison d'identité, 19 cas de politique de fermeture, 7 cas de sélection du keeper et 4 cas de validation d'identité du keeper avant fermeture (39 cas non destructifs au total), dont les PID réutilisés, les identités incomplètes et le partage du keeper entre mode global et règle individuelle.
- Ajout de cas purs vérifiant l'invalidation après pause/reprise et le maintien du traitement explicite des scans manuels.
- Extension de la validation statique Windows PowerShell 5.1 pour vérifier les barrières de sécurité et le cycle de vie du worker.
- Ajout des contrats statiques d'installation/désinstallation : chemins de profil validés avant copie, raccourci de désinstallation, UAC limité au retrait de la tâche et préservation des données utilisateur.
- L'installateur sauvegarde les dossiers de programme et de raccourcis préexistants avant la copie ; en cas d'échec, il tente un rollback des deux destinations, conserve la sauvegarde si la restauration échoue et ne retire que les dossiers nouvellement créés lors d'une première installation.
- L'installation et la désinstallation partagent un mutex global dérivé du SID du profil ; un verrou abandonné provoque maintenant un arrêt fermé plutôt qu'une reprise automatique sur des dossiers potentiellement partiels.
- Le validateur d'installation vérifie statiquement l'ordre sauvegarde → mutation → restauration et le signalement du chemin de sauvegarde en cas de rollback incomplet.
- Ajout de quatre scénarios et 24 assertions transactionnelles sur dossiers temporaires, incluant la contention du mutex commun et la preuve qu'un `SystemRoot` falsifié ne détourne pas la cible PowerShell du raccourci de désinstallation.
- Ajout de 8 cas non destructifs simulant l'activation/désactivation de la tâche planifiée, les erreurs de lecture/suppression et la vérification d'état après création.
- Mise à jour du cahier des charges, du guide de tests et des métadonnées de génération EXE.

Les tests Windows, les scénarios réels WPF/zone de notification, l'installateur, le désinstallateur et la génération EXE doivent encore être confirmés sur une machine Windows ; aucun résultat n'est présumé par ce changelog.
