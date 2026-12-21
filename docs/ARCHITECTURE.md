# Architecture technique — MultiInstance Guard

> **Périmètre de cette description :** code présent sur `main`, version applicative `2.0.2`.
> Ce document décrit l'implémentation effectivement intégrée, pas les évolutions proposées dans des branches ou Pull Requests non fusionnées.

## 1. Vue d'ensemble

MultiInstance Guard est une application de bureau Windows, et non un service Windows. Son point d'entrée est `MultiInstanceGuard.ps1`. Elle cible Windows 10/11 et Windows PowerShell 5.1, utilise WPF pour la fenêtre principale et Windows Forms pour l'icône et le menu de la zone de notification.

Les composants principaux sont :

| Élément | Responsabilité |
|---|---|
| `MultiInstanceGuard.ps1` | Démarrage, configuration en mémoire, surveillance des processus, interface WPF, événements et cycle de vie. |
| XAML embarqué dans le script | Structure et présentation de la fenêtre WPF. |
| `System.Windows.Forms.NotifyIcon` | Icône de notification et menu contextuel natif. |
| `Install-MultiInstanceGuard.ps1` | Installation utilisateur et raccourcis du menu Démarrer. |
| `Uninstall-MultiInstanceGuard.ps1` | Retrait des éléments installés sans supprimer les données utilisateur. |
| `Build-EXE.ps1` | Génération facultative d'un exécutable avec le module communautaire PS2EXE. |
| `tests/Validate-Project.ps1` | Validation statique sous Windows PowerShell 5.1 et contrôles de contrat de l'installateur. |

Il n'y a pas de serveur, de base de données distante ni de synchronisation cloud dans le fonctionnement normal décrit par le code.

## 2. Démarrage et cycle de vie de l'interface

1. Le script vérifie qu'il s'exécute sous Windows.
2. Il vérifie le contexte administrateur et l'appartement STA du thread. Lorsque nécessaire, il relance l'application dans un processus adapté et demande l'élévation UAC.
3. Il charge les assemblies WPF, Windows Forms et les ressources nécessaires.
4. Il initialise l'état applicatif, charge la configuration et l'historique disponibles, puis construit les éléments WPF.
5. Il crée le `NotifyIcon` et son menu contextuel.
6. Il affiche la fenêtre avec `Show()`, démarre le timer de surveillance et entre dans la boucle `Dispatcher.Run()`.

La fenêtre principale est non modale. Les événements WinForms de l'icône de notification ne doivent pas exécuter directement des opérations WPF : les callbacks concernés passent par `Queue-UiAction`, qui programme leur traitement avec `Dispatcher.BeginInvoke`.

À la fermeture réelle, le timer est arrêté, l'icône est masquée puis libérée, le menu est détaché et libéré, et le Dispatcher est arrêté. Une fermeture ordinaire de la fenêtre peut être transformée en réduction dans la zone de notification selon le paramètre utilisateur.

## 3. Moteur de surveillance présent sur main

### Inventaire et regroupement

Dans la version décrite ici, `Invoke-GuardScan` est appelé par le timer WPF et exécute l'inventaire dans le contexte du Dispatcher. La fonction utilise `System.Diagnostics.Process.GetProcesses()`, lit le chemin et l'heure de démarrage lorsque ces informations sont accessibles, puis regroupe les processus par chemin complet avec un comparateur `OrdinalIgnoreCase`.

Le drapeau `$script:Busy` empêche le lancement d'une seconde analyse pendant qu'une première est en cours. Les handles `System.Diagnostics.Process` récupérés pour le scan sont libérés dans le bloc `finally`.

Le scan ignore le PID du processus courant, mais le code présent sur `main` ne filtre pas systématiquement les autres processus dont l'image exécutable est celle de MultiInstance Guard. Cette protection de toutes les instances de l'image applicative doit être traitée comme un invariant lors de l'évolution du moteur.


**Limite importante de cette version :** le drapeau anti-chevauchement ne déplace pas le travail hors du thread UI. L'énumération, la lecture des métadonnées et le traitement des groupes peuvent donc retarder la réponse de WPF lorsque le système est chargé ou qu'un accès processus prend du temps.

### Règles individuelles et mode global

- Les règles individuelles sont associées au chemin complet de l'exécutable et sont évaluées indépendamment du mode global.
- Le mode global examine les groupes de plusieurs processus partageant le même chemin, sous réserve des exclusions configurées.
- Les chemins sont comparés sans sensibilité à la casse.
- Les exclusions globales comprennent les protections configurables du dossier Windows et de `WindowsApps`, les exclusions personnalisées et une liste intégrée de noms de processus.
- Les listes de keepers mémorisent l'identifiant de processus retenu pour un chemin. Le choix initial privilégie l'instance la plus ancienne lorsque l'option correspondante est active.

## 4. Politique de fermeture et limites de sécurité

Les valeurs initiales du code sont prudentes : mode global désactivé et fermeture automatique désactivée. En mode aperçu, les détections sont journalisées/notifiées sans fermeture. L'activation de la fermeture automatique est accompagnée d'une confirmation lorsque le paramètre de confirmation est actif.

Avant une fermeture automatique, le code de cette version :

1. vérifie la liste de noms de processus critiques si l'option de protection est activée ;
2. récupère de nouveau le processus par PID ;
3. vérifie que le chemin obtenu correspond au chemin détecté ;
4. compare les heures de démarrage lorsque les deux valeurs sont disponibles ;
5. appelle `Kill()` et journalise le résultat ou l'erreur.

Ces contrôles réduisent certains risques, mais ne constituent pas une garantie absolue. La liste de noms critiques est finie et sa protection est configurable. En outre, si l'heure de démarrage est inaccessible pour l'un des deux objets, la comparaison temporelle n'est pas concluante dans cette version. Le mode aperçu doit donc rester le comportement de validation par défaut ; utiliser exclusivement un exécutable de test contrôlé pour les essais de fermeture.

## 5. Configuration et données locales

Les données sont conservées dans le profil utilisateur :

```text
%APPDATA%\MultiInstanceGuard\
├── config.json
├── config.backup.json
└── activity.log
```

- `config.json` contient les préférences, options, règles, exclusions et géométrie de fenêtre.
- Avant le remplacement d'une configuration existante, le code tente d'en conserver une copie dans `config.backup.json`.
- L'écriture s'effectue d'abord dans un fichier temporaire, puis le fichier temporaire remplace la configuration courante.
- Si le JSON est illisible, une copie horodatée portant le suffixe `.corrupt-YYYYMMDD-HHMMSS` est conservée lorsque la copie est possible.
- Le journal conserve un nombre borné d'entrées en mémoire. L'écriture disque est désactivable ; au-delà de 5 Mo, le fichier est réduit aux 10 000 dernières lignes.

La désinstallation préserve volontairement `%APPDATA%\MultiInstanceGuard`.

## 6. Intégration Windows et distribution

L'installation est destinée au profil utilisateur et copie l'application sous `%LOCALAPPDATA%\Programs\MultiInstanceGuard`. Le raccourci de menu Démarrer est créé séparément. L'option de démarrage Windows configure une tâche du Planificateur de tâches à l'ouverture de session avec le niveau d'exécution le plus élevé.

Le désinstallateur retire les fichiers installés, le raccourci et la tâche de démarrage, tout en conservant les paramètres et journaux utilisateur. Les scripts d'installation et de désinstallation sont distincts du script principal.

La génération EXE est facultative et passe par PS2EXE. La réussite d'une validation du script PowerShell ne prouve pas l'équivalence du binaire généré : compilation et lancement de l'EXE doivent être testés séparément sur Windows.

## 7. Validation et limites des tests automatisés

Le workflow `Windows static validation` utilise un runner Windows et Windows PowerShell 5.1. Le validateur contrôle notamment le parsing PowerShell, le XAML embarqué, les noms et références des contrôles, ainsi que plusieurs invariants de sécurité et de cycle de vie. Il appelle également les vérifications de contrat de l'installateur.

Ces contrôles statiques ne créent pas de fenêtre WPF et ne valident pas l'interaction réelle avec le shell Windows, l'icône de notification, l'UAC, le Planificateur des tâches ni le comportement de fermeture d'un processus réel.

Les scénarios de bureau doivent être exécutés sur Windows 10/11 et consignés séparément. Voir [docs/TESTS.md](TESTS.md).

## 8. Principes à conserver lors des évolutions

- Préserver la compatibilité Windows PowerShell 5.1 ; ne pas supposer que PowerShell 7 est disponible.
- Garder les opérations WPF sur le Dispatcher et isoler les tâches longues du thread UI.
- Éviter les scans chevauchants et invalider les résultats devenus obsolètes après une transition d'état.
- Faire échouer toute décision de fermeture lorsque l'identité du processus est absente, incohérente ou impossible à revalider.
- Ne jamais traiter une erreur d'accès comme une autorisation de fermer un processus.
- Conserver le mode aperçu par défaut et demander une activation explicite de la fermeture automatique.
- Libérer les handles, timers, événements et objets WinForms/WPF lors de l'arrêt.
- Documenter exactement les tests exécutés ; une validation statique ne remplace jamais un essai fonctionnel Windows.
