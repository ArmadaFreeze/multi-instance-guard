# Architecture — MultiInstance Guard

**Périmètre décrit :** branche `main`, version documentée 2.0.2.  
**Plateforme cible :** Windows 10 et Windows 11.  
**Runtime :** Windows PowerShell 5.1, WPF et Windows Forms.

Ce document décrit le code effectivement présent sur `main`. Il ne décrit pas comme livré le travail encore proposé dans une Pull Request.

## 1. Vue d'ensemble

MultiInstance Guard est une application de bureau exécutée dans le processus Windows PowerShell. Le point d'entrée principal est `MultiInstanceGuard.ps1`. Le script regroupe actuellement le démarrage, l'état applicatif, les fonctions métier, la construction de l'interface et les branchements d'événements.

Les éléments principaux sont :

- **WPF** pour la fenêtre, les vues, le tableau de bord et les contrôles.
- **Windows Forms** pour `NotifyIcon`, son menu contextuel et les dialogues de fichiers.
- **Windows PowerShell 5.1** pour l'orchestration et l'accès aux processus.
- **System.Diagnostics.Process** pour inventorier les processus et obtenir leurs métadonnées.
- **Fichiers JSON et journaux texte** pour les données locales de l'utilisateur.
- **Scripts BAT et PowerShell dédiés** pour lancer, installer, désinstaller et éventuellement construire l'EXE.

Il n'existe pas, sur cette révision, de service Windows distinct ni de composant de surveillance distant.

## 2. Démarrage et cycle de vie

Le script vérifie qu'il s'exécute sous Windows et contrôle l'élévation ainsi que l'état STA du thread. Si nécessaire, il relance l'application avec Windows PowerShell en STA et demande l'élévation UAC. L'annulation de l'élévation interrompt le démarrage.

Les assemblages WPF et Windows Forms sont chargés au démarrage. Le XAML de la fenêtre est embarqué dans `MultiInstanceGuard.ps1`, puis les contrôles sont retrouvés par leur nom via `Get-Control`.

La fenêtre est non modale et le script exécute explicitement la boucle du Dispatcher WPF. Les mises à jour des contrôles doivent rester sur ce Dispatcher.

### Zone de notification

L'icône et son menu sont créés avec Windows Forms. Les notifications natives peuvent être délivrées hors du contexte du Dispatcher WPF. La fonction `Queue-UiAction` utilise donc `Dispatcher.BeginInvoke` pour remettre les actions de menu sur le thread de l'interface et ignore les notifications reçues pendant l'arrêt.

À la fermeture réelle, les timers sont arrêtés, l'icône est masquée puis libérée, le menu est détaché et libéré, et le Dispatcher est arrêté. Une fermeture de fenêtre qui doit seulement réduire l'application dans la zone de notification n'est pas une fermeture du processus applicatif.

## 3. Moteur de surveillance présent sur main

Sur `main` 2.0.2, `Invoke-GuardScan` effectue l'inventaire et le traitement des processus dans le flux d'exécution de l'interface. Il appelle `[Diagnostics.Process]::GetProcesses()`, tente de lire le chemin de chaque exécutable et son heure de démarrage, regroupe les résultats par chemin complet et applique les règles.

Le regroupement utilise un dictionnaire avec comparaison insensible à la casse (`StringComparer.OrdinalIgnoreCase`). Les processus dont les métadonnées ne sont pas accessibles peuvent être ignorés. Les objets `Process` acquis pendant le scan sont libérés dans le bloc `finally`.

Le booléen `Busy` empêche le lancement d'un second scan pendant que le précédent est actif. Le timer WPF déclenche les scans périodiques ; une action utilisateur peut demander un scan manuel.

**Limitation connue de cette révision :** l'inventaire et le traitement sont synchrones dans le flux de l'interface. Un grand nombre de processus, ou la lecture lente/inaccessible de métadonnées, peut donc retarder la réactivité de la fenêtre et du menu. Une exécution en runspace séparé est une évolution proposée dans la PR #4 ; elle n'est pas considérée ici comme intégrée à `main`.

## 4. Règles, exclusions et sélection de l'instance conservée

Deux modes sont disponibles :

- **Règles individuelles :** surveillance d'un chemin d'exécutable explicitement ajouté par l'utilisateur.
- **Mode global :** détection des groupes contenant plusieurs processus dont le chemin d'exécutable correspond, sous réserve des exclusions configurées.

Les chemins sont normalisés et comparés sans sensibilité à la casse. Les exclusions comprennent notamment des chemins et des catégories intégrées configurables. Les tables de conservation (`Keepers` et `GlobalKeepers`) mémorisent l'instance à conserver pendant l'exécution. L'option de conservation de l'instance la plus ancienne s'appuie sur l'heure de démarrage lorsqu'elle est accessible.

Un ensemble d'identifiants déjà traités évite qu'un même PID soit traité deux fois lorsque les modes global et individuel se recouvrent.

## 5. Fermeture des processus et limites de sécurité

La fermeture automatique est désactivée par défaut (`EnforcementEnabled = $false`). Le mode global est également désactivé par défaut. Le mode aperçu journalise les détections sans fermer les processus.

Lorsque la fermeture automatique est activée, `Stop-GuardDuplicate` relit le processus par PID et compare son chemin à celui capturé pendant l'inventaire. La version actuelle vérifie aussi l'heure de démarrage lorsque les deux lectures sont disponibles et applique une liste de noms de processus critiques lorsque la protection correspondante est activée.

**Point de sécurité à corriger sur main 2.0.2 :** lorsque l'heure de démarrage attendue ou relue n'est pas accessible, la comparaison actuelle ne bloque pas systématiquement la fermeture. L'identité du processus n'est alors pas complètement confirmée. Par prudence, conserver le mode aperçu et ne pas activer la fermeture automatique sur cette révision tant que le contrôle d'identité à refus par défaut n'est pas intégré et validé.

La présence d'une protection par nom ou chemin ne constitue pas une garantie absolue. Les changements du moteur de fermeture doivent être accompagnés de tests non destructifs et de scénarios d'essai utilisant uniquement un exécutable de test contrôlé.

## 6. Configuration et journalisation

Les données de l'utilisateur sont conservées sous :

```text
%APPDATA%\MultiInstanceGuard
```

Les chemins utilisés par le script comprennent :

- `config.json` : configuration persistante.
- `config.backup.json` : sauvegarde de configuration.
- `activity.log` : journal d'activité lorsque la journalisation fichier est activée.

La configuration contient notamment les règles, les exclusions, les modes de surveillance, les préférences d'interface et les options de notification. Le chargement d'une configuration illisible tente d'en conserver une copie avec un suffixe `.corrupt-<horodatage>` avant d'afficher une erreur.

Le journal maintient aussi une collection en mémoire limitée à 500 entrées par défaut. L'écriture fichier est facultative ; lorsque le fichier dépasse 5 Mio, le code conserve un historique récent limité. Les exports utilisateur sont disponibles en TXT et CSV.

## 7. Installation, désinstallation et EXE

L'installation est limitée au profil Windows courant. Le programme est copié dans `%LOCALAPPDATA%\Programs\MultiInstanceGuard` et les raccourcis sont placés dans le groupe MultiInstance Guard du menu Démarrer. Les données utilisateur dans `%APPDATA%\MultiInstanceGuard` sont séparées des fichiers du programme.

Les scripts d'installation et de désinstallation partagent un verrou par SID utilisateur afin de sérialiser les opérations concurrentes. L'installateur sauvegarde les destinations existantes avant remplacement et tente un rollback en cas d'échec. Le désinstalleur demande une confirmation et préserve les données utilisateur.

`Build-EXE.ps1` utilise le module PS2EXE lorsqu'il est disponible. La génération de l'EXE est une étape de construction distincte ; le fonctionnement du script source ne prouve pas à lui seul le comportement du binaire généré.

## 8. Validation et CI

Les workflows GitHub Actions utilisent des runners Windows. La validation statique appelle le parseur PowerShell 5.1, contrôle le XAML embarqué et quelques invariants de l'application. La validation de l'installateur contrôle ses contrats.

Ces contrôles ne créent pas une véritable fenêtre WPF et ne valident pas l'interaction réelle du shell, les clics NotifyIcon, la réactivité du Dispatcher, l'UAC, ni l'installation/désinstallation sur une machine Windows propre. Voir [TESTS.md](TESTS.md) pour les scénarios fonctionnels requis.

## 9. Principes pour les évolutions

1. Ne pas développer directement sur `main`.
2. Garder les tâches de longue durée hors du Dispatcher et renvoyer les mises à jour UI sur celui-ci.
3. Ne pas autoriser des scans qui se chevauchent ni traiter un résultat devenu obsolète après pause ou arrêt.
4. Refuser toute fermeture si l'identité de la cible n'est pas vérifiable.
5. Conserver le mode aperçu comme valeur par défaut et exiger une activation explicite de la fermeture.
6. Libérer explicitement les objets `Process`, timers, objets COM, ressources WinForms et runspaces.
7. Distinguer les validations statiques des essais fonctionnels exécutés sous Windows.
