MULTIINSTANCE GUARD 2.0.3
=======================

Une application Windows pour surveiller les instances multiples d'un même fichier EXE.
Interface WPF sombre, icône dédiée, menu de zone de notification, configuration persistante, exclusions, journal, explorateur
de processus, sauvegarde/restauration de configuration et lancement avec Windows.

INSTALLATION RAPIDE
-------------------
1. Extrayez le dossier complet dans un emplacement permanent.
2. Double-cliquez sur Launch-MultiInstanceGuard.bat.
3. Acceptez la demande UAC : les privilèges administrateur sont nécessaires pour inspecter
   certains processus et agir sur des applications lancées avec des droits élevés.
4. L'application apparaît dans la zone de notification Windows. Fermez-la via le menu Quitter
   de l'interface ou le menu contextuel de l'icône (la croix réduit dans la zone si cette
   option est activée).

INSTALLATION DANS LE MENU DÉMARRER
---------------------------------
Double-cliquez sur Install-MultiInstanceGuard.bat, ou exécutez depuis PowerShell :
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
- Explorateur des processus visibles : nom, PID, nombre d'instances, chemin, ajout direct
  aux règles, ouverture de l'emplacement et copie du chemin.
- Mode aperçu : les doublons sont journalisés, mais aucun processus n'est fermé.
- Fermeture automatique disponible uniquement après activation explicite et confirmation.
- Conservation de préférence de l'instance la plus ancienne.
- Protection permanente et non désactivable d'une liste de processus Windows critiques ; les anciennes configurations ne peuvent pas l'assouplir.
- Notifications, sons, réduction dans la zone de notification et menu contextuel. Les actions du menu sont remises au dispatcher WPF pour éviter de bloquer le callback natif de l’icône.
- Lancement avec Windows via le Planificateur de tâches (privilèges élevés).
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
- Une liste de refus des processus système connus est toujours appliquée, indépendamment des paramètres utilisateur.
- L’interface principale utilise une fenêtre WPF non modale et sa propre boucle Dispatcher ; cela évite qu’une fenêtre ShowDialog masquée perturbe les menus de l’icône de notification.
- L’énumération des processus reste synchrone sur le thread UI ; un très grand nombre de processus ou des accès bloqués peuvent encore retarder brièvement l’interface.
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
Double-cliquez sur Uninstall-MultiInstanceGuard.bat, ou exécutez depuis PowerShell :
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-MultiInstanceGuard.ps1

Le script supprime l'application installée, son raccourci et sa tâche de démarrage, mais
conserve volontairement %APPDATA%\MultiInstanceGuard pour ne pas effacer vos règles/journaux.

CORRECTIF 2.0.2 — MENU DE LA ZONE DE NOTIFICATION
-------------------------------------------------
- Remplacement de la fenêtre principale modale ShowDialog() par Show() + Dispatcher.Run().
- Les événements de menu de l’icône sont désormais mis en file sur le dispatcher WPF,
  afin que le callback natif de Windows retourne immédiatement.
- Destruction propre du NotifyIcon et du ContextMenuStrip à la fermeture.
- Pour mettre à jour une installation existante, fermez l’ancienne version puis relancez
  Install-MultiInstanceGuard.bat depuis cette archive.
CORRECTIF 2.0.3 — IDENTITÉ ET PROTECTION DES PROCESSUS
-----------------------------------------------------
- Le chemin et l'heure de démarrage capturés pendant le scan doivent correspondre
  aux informations relues juste avant la fermeture ; toute donnée manquante ou
  incohérente entraîne un refus de fermeture.
- Le PID de l'application et le chemin de son EXE compilé sont protégés.
- La liste de refus des processus Windows critiques est permanente et ne peut
  pas être désactivée par l'interface ni par une ancienne configuration.
- Les tests de décision sont non destructifs : aucun processus réel n'est fermé.
- Cette version n'est pas déclarée stable avant la validation WPF / tray / processus
  sur un poste Windows 10/11 interactif.
