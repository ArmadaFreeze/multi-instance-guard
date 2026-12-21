# Changelog

## [2.0.3] - 2026-12-21

### Sécurité
- La fermeture automatique exige une identité complète et revalidée : PID, chemin complet et heure de démarrage capturée pendant l'inventaire.
- Toute donnée d'identité manquante, inaccessible ou incohérente bloque la fermeture.
- La protection des processus Windows critiques est obligatoire et ne peut pas être désactivée par l'interface ou une ancienne configuration.
- Les exécutables situés sous le dossier Windows, le PID courant de l'application et les instances utilisant le même EXE compilé sont protégés.
- En mode compilé, si le chemin de l'EXE applicatif ne peut pas être déterminé, toute fermeture automatique est refusée.
- Le mode aperçu reste le comportement par défaut ; la fermeture automatique demeure opt-in.

### Performance et stabilité
- L'inventaire des processus et la lecture de leurs métadonnées s'effectuent dans un runspace PowerShell dédié.
- Les handles des objets Process sont libérés dans le worker ; seules les métadonnées sont transmises à l'interface.
- Les scans sont sérialisés ; les mises à jour WPF restent sur le Dispatcher.
- Un compteur d'état invalide tout résultat de scan automatique si une pause puis une reprise survient avant sa finalisation ; les scans manuels restent explicitement séparés.
- Les hôtes `powershell.exe` et `pwsh.exe` sont protégés en mode script pour ne pas fermer une instance hébergeant MultiInstance Guard.

### Qualité et validation
- Ajout de 9 cas de comparaison d'identité et de 19 cas de politique de fermeture non destructifs (28 cas au total), dont la distinction entre `C:\Windows\` et `C:\Windows.old\`.
- Ajout de cas purs vérifiant l'invalidation après pause/reprise et le maintien du traitement explicite des scans manuels.
- Extension de la validation statique Windows PowerShell 5.1 pour vérifier les barrières de sécurité et le cycle de vie du worker.
- Mise à jour du cahier des charges, du guide de tests et des métadonnées de génération EXE.

Les tests Windows, les scénarios réels WPF/zone de notification, l'installateur, le désinstallateur et la génération EXE doivent encore être confirmés sur une machine Windows ; aucun résultat n'est présumé par ce changelog.
