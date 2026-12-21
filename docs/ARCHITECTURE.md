# Architecture technique — MultiInstance Guard

## Périmètre et état de référence

Ce document décrit l'architecture présente sur `main` à la version documentée **2.0.2**. Il complète le [cahier des charges](CAHIER_DES_CHARGES.md), le [guide d'installation](INSTALLATION.md) et le [plan de validation](TESTS.md).

Le dépôt contient une application Windows principalement implémentée dans `MultiInstanceGuard.ps1`. L'interface WPF est construite à partir de XAML embarqué dans ce script ; le projet n'est pas encore réparti en assemblies ou modules PowerShell indépendants.

Une évolution séparée, la [PR #4 — Move process inventory off the WPF dispatcher](https://github.com/ArmadaFreeze/multi-instance-guard/pull/4), propose de déplacer l'inventaire des processus dans un runspace dédié. Tant que cette PR n'est pas fusionnée, cette architecture décrit le comportement réel de `main`, et non le comportement proposé dans cette branche.

## Vue d'ensemble

```mermaid
flowchart TD
    BAT["Launch-MultiInstanceGuard.bat"] --> PS["Windows PowerShell 5.1<br/>STA"]
    PS --> APP["MultiInstanceGuard.ps1"]
    APP --> WPF["Fenêtre WPF<br/>XAML embarqué"]
    APP --> TRAY["NotifyIcon + ContextMenuStrip<br/>Windows Forms"]
    APP --> CORE["État et logique applicative"]
    CORE --> TIMER["DispatcherTimer"]
    TIMER --> SCAN["Inventaire et regroupement<br/>des processus"]
    SCAN --> RULES["Règles individuelles,<br/>mode global et exclusions"]
    RULES --> UI["Tableau de bord,<br/>explorateur et journal"]
    CORE --> DATA["Configuration JSON<br/>et journal local"]
    APP --> TASK["Planificateur de tâches Windows"]
    APP --> INSTALL["Scripts d'installation<br/>et de désinstallation"]
```

## Démarrage et environnement d'exécution

- `Launch-MultiInstanceGuard.bat` vérifie la présence du script, puis lance `powershell.exe` avec `-NoProfile`, `-STA` et une fenêtre de console masquée.
- `MultiInstanceGuard.ps1` vérifie le contexte administrateur et demande l'élévation UAC lorsque nécessaire.
- Le script charge WPF, Windows Forms et les composants .NET utilisés par l'application.
- Le XAML de la fenêtre est chargé depuis le script principal. Les contrôles sont ensuite résolus par leur nom au moyen de `Get-Control`.
- La fenêtre est affichée sans `ShowDialog()`. La boucle de messages WPF est entretenue explicitement par `[System.Windows.Threading.Dispatcher]::Run()`.

Le mode d'exécution cible est Windows PowerShell 5.1 en mode STA sur Windows 10 et Windows 11. Le lancement du script et le lancement de l'EXE PS2EXE sont deux chemins distincts qui doivent être validés séparément.

## Interface graphique et zone de notification

La fenêtre principale et ses contrôles utilisent WPF. Les mises à jour de la fenêtre, du tableau de bord, des listes et du journal sont effectuées sur le Dispatcher WPF.

La zone de notification est gérée par `System.Windows.Forms.NotifyIcon` et un `ContextMenuStrip`. Les événements natifs du menu sont acheminés vers le Dispatcher au moyen de `Queue-UiAction`, afin d'éviter d'exécuter directement la logique de l'application dans le callback de la zone de notification.

Le comportement de fermeture distingue deux situations :

- lorsque la réduction dans la zone de notification est activée, la fermeture ordinaire masque la fenêtre et laisse l'application active ;
- lorsque l'utilisateur demande explicitement de quitter, les timers sont arrêtés, l'icône et le menu sont libérés, puis la fenêtre et le Dispatcher sont fermés.

Ces chemins doivent rester couverts par les essais manuels Windows décrits dans [TESTS.md](TESTS.md). Une validation statique ne prouve pas l'interactivité réelle du shell Windows.

## État applicatif et persistance

L'état de l'application est principalement conservé dans des variables de portée script (`$script:`). Il comprend notamment les règles, les exclusions, les options, les instances conservées, les statistiques, l'état de pause et les références aux objets WPF/WinForms.

Les données utilisateur sont stockées séparément des fichiers du programme :

| Donnée | Emplacement |
|---|---|
| Configuration principale | `%APPDATA%\\MultiInstanceGuard\\config.json` |
| Sauvegarde précédente | `%APPDATA%\\MultiInstanceGuard\\config.backup.json` |
| Journal d'activité | `%APPDATA%\\MultiInstanceGuard\\activity.log` |
| Programme installé | `%LOCALAPPDATA%\\Programs\\MultiInstanceGuard` |

La configuration est sérialisée en JSON. Le journal d'activité est conservé localement, avec un historique borné et une rotation du fichier lorsqu'il devient volumineux. La désinstallation est conçue pour préserver le dossier de données utilisateur.

## Moteur de surveillance des processus sur `main`

Le moteur s'appuie sur `System.Diagnostics.Process`.

1. Un `DispatcherTimer` déclenche périodiquement `Invoke-GuardScan` selon l'intervalle configuré.
2. `Invoke-GuardScan` évite de lancer une seconde analyse lorsqu'une analyse est déjà active ou lorsque la surveillance est en pause.
3. Le script énumère les processus accessibles, puis lit leur PID, leur nom, le chemin de l'exécutable et, lorsque disponible, l'heure de démarrage.
4. Les processus sont regroupés par chemin complet avec une comparaison insensible à la casse.
5. Le mode global applique les exclusions prévues ; les règles individuelles restent indépendantes du mode global.
6. La sélection du keeper conserve l'instance mémorisée lorsqu'elle est toujours présente, ou choisit une instance selon les préférences configurées.
7. Le résultat alimente l'explorateur de processus, les statistiques et le journal.

Sur la version présente sur `main`, l'énumération et une partie du traitement sont synchrones sur le thread du Dispatcher. Des accès lents ou de nombreux processus peuvent donc réduire temporairement la réactivité de l'interface. Cette limite est également signalée dans le README.

Les objets `System.Diagnostics.Process` ouverts pendant l'analyse sont libérés dans le bloc de nettoyage du scan. Les mises à jour visuelles restent attachées au thread WPF.

Le scan exclut le PID du processus courant (`$PID`), mais cette version de `main` ne filtre pas systématiquement les autres processus dont l'image exécutable est celle de MultiInstance Guard. En mode global avec fermeture automatique, plusieurs instances du même EXE peuvent donc être traitées comme un groupe de doublons. Les évolutions du moteur doivent protéger l'image applicative complète, pas uniquement le PID de l'instance courante.

## Règles de sécurité des actions sur les processus

Le mode aperçu est le comportement initial : les détections sont présentées sans fermeture automatique. La fermeture est une option séparée qui doit être activée explicitement.

Avant une fermeture, le code actuel relit le processus par PID et compare son chemin à celui observé pendant l'inventaire. Il compare également l'heure de démarrage lorsque les deux lectures sont disponibles. Les noms de certains processus Windows critiques sont protégés par une liste intégrée.

Ces mécanismes réduisent les risques de faux ciblage, mais ne constituent pas une garantie absolue. En particulier, la version de référence 2.0.2 ne bloque pas systématiquement l'action lorsque l'heure de démarrage est inaccessible. Il faut donc conserver le mode aperçu tant que les règles et exclusions n'ont pas été vérifiées sur les programmes concernés.

La PR #4 propose une identité plus stricte, une revalidation indépendante du keeper et un refus de fermeture si les informations d'identité nécessaires sont incomplètes. Ces changements ne doivent être considérés comme faisant partie de `main` qu'après fusion.

## Intégration Windows, installation et génération EXE

- `Install-MultiInstanceGuard.bat` et `Install-MultiInstanceGuard.ps1` installent les fichiers pour l'utilisateur courant et créent les raccourcis nécessaires.
- `Uninstall-MultiInstanceGuard.bat` et `Uninstall-MultiInstanceGuard.ps1` retirent l'application installée et ses intégrations sans supprimer automatiquement les données utilisateur.
- Le démarrage avec Windows s'appuie sur le Planificateur de tâches Windows.
- `Build-EXE.ps1` utilise le module communautaire PS2EXE pour générer un exécutable sans console, en mode STA et avec demande d'élévation.

PS2EXE est une dépendance de génération facultative : le fonctionnement en script ne nécessite pas de compiler un EXE. La génération et l'exécution de l'EXE doivent être testées sur Windows ; un succès du script source ne prouve pas le comportement du binaire généré.

## CI et stratégie de validation

Les workflows sous `.github/workflows/` utilisent des runners Windows. Le validateur de projet contrôle notamment le parsing PowerShell, le XAML embarqué, les noms et références des contrôles, ainsi que certains invariants de sécurité et de cycle de vie.

Les tests statiques et les tests simulés ne remplacent pas les essais fonctionnels sur Windows : zone de notification, Dispatcher, UAC, Task Scheduler réel, installation, désinstallation et exécution de l'EXE. Le statut de chaque essai doit être consigné comme réussi, échoué, non exécuté ou bloqué par l'environnement, conformément à [TESTS.md](TESTS.md).

## Principes à préserver lors des évolutions

- Conserver la compatibilité Windows PowerShell 5.1 et le mode STA.
- Ne pas effectuer d'opérations longues sur le Dispatcher WPF.
- Acheminer les mises à jour graphiques vers le Dispatcher.
- Sérialiser les analyses et libérer toutes les ressources natives/.NET.
- Garder le mode aperçu par défaut et échouer en sécurité en cas d'identité de processus incomplète.
- Ne jamais traiter un refus d'accès comme une autorisation de fermeture.
- Préserver les données de l'utilisateur lors des mises à jour et désinstallations.
- Décrire explicitement les tests réellement exécutés et les limites de validation.
