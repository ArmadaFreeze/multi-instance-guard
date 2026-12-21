# Validation et tests — MultiInstance Guard

## Validation automatisée

Le workflow **Windows static validation** (`.github/workflows/windows-static-validation.yml`) s'exécute sur les mises à jour de `main`, les Pull Requests vers `main` et sur déclenchement manuel. Il utilise un runner Windows 2022 avec Windows PowerShell 5.1.

Il exécute deux scripts complémentaires :

- `tests/Validate-Project.ps1` : parsing PowerShell, validation XML du XAML embarqué, unicité des noms `x:Name`, résolution des références `Get-Control`, contrôle des valeurs par défaut de sécurité, vérification de l'identité du processus avant `Kill()`, acheminement des actions du menu de notification vers le Dispatcher WPF et libération des ressources du tray.
- `tests/Test-ProcessIdentity.ps1` : tests unitaires non destructifs de la fonction pure `Test-ProcessIdentity`, notamment identité concordante, comparaison des chemins sans sensibilité à la casse, chemin modifié et horodatages absents ou différents.

Exécuter localement depuis la racine du dépôt sous Windows PowerShell 5.1 :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Project.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ProcessIdentity.ps1
```

Le test d'identité extrait uniquement la fonction de comparaison depuis l'AST PowerShell. Il ne démarre pas WPF, ne demande pas l'UAC, n'énumère pas les processus de la machine et ne termine aucun processus réel. Le contrôle statique vérifie en complément que les deux modes de surveillance transmettent l'heure de démarrage capturée au scan à la fonction de fermeture et que la comparaison a lieu avant l'appel à `Kill()`.

## Limites de la CI

Un workflow vert ne prouve pas que l'interface WPF ou le shell Windows fonctionne réellement. La CI ne lance pas l'application, ne vérifie pas l'élévation UAC, ne simule pas les clics gauche/droit réels du NotifyIcon, ne ferme pas de processus en direct, ne teste pas l'installation ou la désinstallation, et ne compile pas la sortie PS2EXE.

Ces contrôles exigent une machine Windows 10/11 de test et doivent rester déclarés **non exécutés** tant qu'ils ne l'ont pas été réellement.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 dédiée ou une VM jetable. Pour les essais de fermeture, utiliser exclusivement un exécutable de test inoffensif, jamais un processus système ni une application critique.

| Domaine | Scénario | Critère attendu |
|---|---|---|
| Démarrage | Lancement BAT et EXE, mode STA, acceptation/refus UAC | Démarrage unique ; annulation UAC propre |
| Interface | Ouverture des quatre espaces, redimensionnement | Aucun contrôle manquant ; interface réactive |
| Zone de notification | Réduire, clic droit, ouvrir le menu, Ouvrir | Le menu répond et la fenêtre se restaure |
| Zone de notification | Analyser, Pause, Reprendre | Une seule action par clic ; menu toujours réactif |
| Arrêt | Quitter via le menu tray | Timer, NotifyIcon et menu libérés ; processus terminé |
| Surveillance | Analyse manuelle/périodique, pause/reprise | Pas de chevauchement ; aucun scan périodique en pause |
| Règles | Ajouter, activer, désactiver et supprimer une règle | Liste et configuration persistée cohérentes |
| Détection | Deux copies du programme de test en mode aperçu | Détection journalisée ; aucune fermeture |
| Sécurité | Chemin inaccessible, heure inaccessible, PID réutilisé | Fermeture refusée |
| Données | Sauvegarder/restaurer, configuration corrompue, export TXT/CSV | Données validées et erreurs expliquées |
| Installation | Installation propre, mise à jour, désinstallation/réinstallation | Raccourcis/fichiers gérés ; données utilisateur conservées |
| Distribution | Générer et lancer l'EXE sur Windows propre | Démarrage, UAC, tray et arrêt fonctionnels |

## Règle de compte rendu

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC, de l'installation ou de la génération EXE.
