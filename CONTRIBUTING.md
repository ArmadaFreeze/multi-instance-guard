# Contribuer à MultiInstance Guard

Merci de contribuer à MultiInstance Guard. Ce guide décrit le processus attendu pour proposer des corrections, des évolutions et des changements de documentation sans compromettre la stabilité de l'application Windows.

## Environnement pris en charge

Le projet cible Windows 10 et Windows 11 avec **Windows PowerShell 5.1**, une interface WPF et des composants Windows Forms. Les lanceurs de l'application démarrent PowerShell en mode STA.

Avant de modifier le code :

- utilisez Windows PowerShell 5.1 pour les validations qui dépendent du runtime cible ;
- consultez le [cahier des charges](docs/CAHIER_DES_CHARGES.md), le [README](README.md), le [guide d'installation](docs/INSTALLATION.md) et le [plan de tests](docs/TESTS.md) ;
- vérifiez l'architecture et les conventions déjà présentes dans le script principal avant d'introduire une nouvelle abstraction.

PowerShell 7 ne remplace pas Windows PowerShell 5.1 pour valider ce projet. N'introduisez pas de syntaxe ou d'API qui ne fonctionne que sous PowerShell 7, notamment l'opérateur de coalescence nulle, l'opérateur ternaire ou `ForEach-Object -Parallel`.

## Préparer une modification

1. Partez de la dernière version de `main`.
2. Créez une branche dédiée au sujet, par exemple `fix/notifyicon-menu`, `feature/process-filter`, `ci/windows-validation` ou `docs/contributing-guide`.
3. Limitez la branche à un ensemble cohérent de changements.
4. N'effectuez jamais de développement directement sur `main`.
5. Si `main` évolue pendant le travail, actualisez la branche et relancez les validations concernées.

Évitez les dépendances externes lorsqu'une API Windows ou .NET déjà disponible dans l'environnement cible répond au besoin. Toute nouvelle dépendance doit être justifiée et documentée.

## Exigences de stabilité et de sécurité

### Interface WPF et zone de notification

- N'exécutez pas d'inventaire de processus, d'accès disque ou d'opération potentiellement longue sur le thread WPF.
- Renvoyez les mises à jour graphiques vers le Dispatcher WPF.
- Gardez les callbacks de `NotifyIcon` et de Windows Forms courts ; transmettez les actions à l'interface sans bloquer la boucle de messages native.
- Empêchez le chevauchement des analyses et les déclenchements multiples d'une même action.
- Arrêtez les timers et les workers proprement, puis libérez les ressources (icône, menus, handles, objets COM et runspaces) lorsqu'ils ne sont plus nécessaires.
- Traitez explicitement les erreurs pendant le démarrage, la fermeture, la réduction et la restauration.

### Gestion des processus

Toute modification touchant aux processus doit préserver les garde-fous existants :

- Le mode aperçu reste le comportement par défaut ; la fermeture automatique doit nécessiter une activation explicite.
- Ne prenez jamais une décision de fermeture à partir du seul nom d'un processus.
- Revalidez l'identité de la cible juste avant l'action, notamment le PID, le chemin exécutable et l'heure de démarrage lorsque ces informations sont disponibles.
- Un chemin ou une identité manquante, inaccessible ou incohérente doit entraîner un refus de l'action, jamais une autorisation implicite.
- Protégez les processus Windows critiques et le processus de MultiInstance Guard.
- Vérifiez les exclusions avant toute action et évitez les traitements en double.
- Préférez une fermeture propre lorsque le comportement de l'application le permet.

Les essais de fermeture doivent utiliser exclusivement des exécutables de test contrôlés. Ne réalisez aucun essai destructif sur un processus Windows réel ou une application contenant des données importantes.

### Configuration et installation

- Validez les données importées et les chemins avant de les utiliser.
- Préservez les données utilisateur lors d'une mise à niveau ou d'une désinstallation.
- Sauvegardez les fichiers préexistants avant de les remplacer.
- En cas d'échec, signalez clairement si la restauration a réussi ou si une récupération manuelle est nécessaire.
- Ne traitez jamais une erreur d'accès ou d'inspection comme la preuve qu'une ressource est absente.

## Vérifications avant une Pull Request

Exécutez les validations sur Windows avec Windows PowerShell 5.1 depuis la racine du dépôt :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Project.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Installer.ps1
```

Le validateur du projet inclut des contrôles statiques du script PowerShell, du XAML embarqué, des références aux contrôles WPF et de plusieurs invariants de sécurité. Le validateur d'installation contrôle les contrats des scripts d'installation et de désinstallation. Consultez leurs sorties et corrigez les erreurs plutôt que de désactiver ou d'affaiblir une vérification.

Selon les fichiers modifiés, complétez ces contrôles par les scénarios du [plan de tests](docs/TESTS.md), notamment :

- démarrage, fermeture, réduction et restauration de l'application ;
- clic gauche et droit sur l'icône de notification, ouverture du menu et exécution de chacune de ses commandes ;
- pause, reprise, analyse manuelle et analyses périodiques ;
- ajout, modification et suppression de règles et d'exclusions ;
- inventaire de plusieurs instances d'un exécutable de test ;
- sauvegarde, restauration et export des données ;
- installation, mise à niveau, désinstallation et préservation de la configuration.

Une validation statique ne démontre pas le bon fonctionnement de WPF, de Windows Forms, du shell Windows, de l'UAC ou d'un EXE compilé. Pour toute partie non testée, indiquez-le explicitement.

Le workflow GitHub Actions **Windows static validation** utilise un runner Windows et Windows PowerShell 5.1. Vérifiez le résultat du workflow associé à la tête exacte de votre Pull Request. L'absence de résultat n'est pas une réussite.

## Ouvrir une Pull Request

Une Pull Request doit :

- cibler `main` et décrire le problème ou le besoin traité ;
- expliquer la solution et les éventuels compromis ;
- identifier les comportements modifiés et les risques de régression ;
- lister les validations réellement exécutées et leurs résultats ;
- distinguer les tests réussis, échoués, non exécutés ou bloqués par l'environnement ;
- mettre à jour le README ou la documentation technique lorsque le comportement, l'installation ou les limitations changent.

N'annoncez pas une compilation, un test Windows, une validation de l'interface ou une exécution de l'installateur qui n'a pas réellement eu lieu. Ne fusionnez pas une modification dont les contrôles requis échouent ou dont les risques de sécurité restent inexpliqués.

Après fusion confirmée, la branche de développement peut être supprimée. Ne supprimez jamais une branche qui contient du travail non fusionné.

## Signaler un problème

Pour permettre la reproduction d'un défaut, indiquez autant que possible :

- la version de MultiInstance Guard et le commit concerné ;
- l'édition et la version de Windows ;
- la version de Windows PowerShell 5.1 ;
- le mode de lancement (script, installation ou EXE) ;
- les étapes précises de reproduction et le résultat attendu ;
- le message d'erreur pertinent et les extraits de journal nécessaires, après suppression de toute donnée personnelle ou sensible.

Ne publiez jamais de mot de passe, jeton, clé, chemin personnel confidentiel ou autre secret dans une issue ou une Pull Request. Pour un problème de sécurité, évitez de publier des détails exploitables dans un fil public et contactez le mainteneur par un canal privé GitHub disponible pour le dépôt.

## Licence

Toute contribution acceptée est distribuée sous la licence du dépôt, actuellement consultable dans [LICENSE](LICENSE).
