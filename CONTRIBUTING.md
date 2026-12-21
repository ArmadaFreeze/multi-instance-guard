# Contribuer à MultiInstance Guard

Merci de contribuer à MultiInstance Guard. Les contributions doivent préserver la stabilité de l'application Windows, la compatibilité Windows PowerShell 5.1 et la sécurité des opérations sur les processus.

## Avant de commencer

- Consultez le [README](README.md), le [cahier des charges](docs/CAHIER_DES_CHARGES.md), le [guide d'installation](docs/INSTALLATION.md) et le [plan de tests](docs/TESTS.md).
- Recherchez les issues et Pull Requests existantes avant d'ouvrir un nouveau sujet.
- Pour un bug, indiquez les étapes de reproduction, le résultat attendu, le résultat observé, la version de Windows et la version de PowerShell. Retirez les chemins personnels, noms de compte et autres informations sensibles des journaux partagés.
- Pour une modification importante, proposez d'abord le périmètre dans une issue afin d'éviter les changements redondants.

## Environnement et compatibilité

Le projet cible Windows 10/11 avec **Windows PowerShell 5.1**, WPF et Windows Forms. Les vérifications nécessitant ces composants doivent être réalisées sur Windows.

- Conservez la compatibilité PowerShell 5.1. N'introduisez pas de syntaxe ni d'API qui ne sont disponibles que dans PowerShell 7.
- N'ajoutez pas de dépendance externe sans nécessité et sans documenter son installation.
- Respectez l'architecture existante et limitez chaque PR à un ensemble cohérent de changements.
- Les opérations longues ne doivent pas bloquer le Dispatcher WPF. Les mises à jour des contrôles WPF doivent être exécutées sur le Dispatcher.
- Les callbacks de la zone de notification proviennent de Windows Forms : gardez leur traitement court et routez les actions UI vers le Dispatcher WPF.
- Libérez les ressources déterministes, notamment les objets `System.Diagnostics.Process`, les objets COM, les timers, les événements et les ressources Windows Forms.

## Règles de sécurité non négociables

MultiInstance Guard peut surveiller et, lorsque l'utilisateur l'active explicitement, fermer des processus. Toute modification du moteur de détection ou d'action doit préserver les garde-fous suivants :

- Le mode aperçu reste le comportement par défaut ; la fermeture automatique doit être activée explicitement.
- Ne ciblez jamais un processus uniquement à partir de son nom ou d'un PID.
- Revalidez l'identité du processus immédiatement avant toute action, notamment le PID, le chemin réel et l'heure de démarrage lorsque ces données sont disponibles.
- Toute identité absente, inaccessible ou incohérente doit entraîner un refus de fermeture. Une erreur d'accès n'est jamais une autorisation.
- Protégez le processus MultiInstance Guard et les processus Windows critiques. Ne contournez pas les exclusions.
- Évitez les conditions de concurrence entre l'inventaire, la pause/reprise et une action sur un processus.
- N'effectuez pas de test destructif sur un processus Windows réel ou sur une application qui n'a pas été créée pour le test.

Une amélioration de performance ou d'ergonomie ne justifie jamais l'affaiblissement de ces protections.

## Préparer une modification

1. Partez de la dernière version de `main`.
2. Créez une branche dédiée, par exemple `feature/nom-court`, `fix/nom-court`, `docs/nom-court` ou `test/nom-court`.
3. Implémentez une modification limitée et documentez tout nouveau comportement ou toute nouvelle limitation.
4. Ajoutez ou adaptez les tests pertinents.
5. Exécutez les validations disponibles et examinez le diff avant d'ouvrir la PR.

Ne développez jamais directement sur `main`. Ne regroupez pas dans une même PR des changements sans rapport.

## Tests et validation

Depuis une console Windows PowerShell 5.1 ouverte à la racine du dépôt, exécutez au minimum :

```powershell
.\tests\Validate-Project.ps1
.\tests\Validate-Installer.ps1
```

Le validateur du projet lance déjà les contrats de validation de l'installateur ; la seconde commande permet de les exécuter isolément lors du diagnostic.

Selon la portée du changement, ajoutez des vérifications ciblées :

- **PowerShell** : parsing de tous les scripts avec le parseur Windows PowerShell 5.1.
- **WPF/XAML** : validation XML, cohérence des noms de contrôles et vérification des interactions sur un poste Windows.
- **Zone de notification** : clic gauche/droit, ouverture du menu, Ouvrir, Analyser, Pause, Reprendre, restauration et Quitter, y compris après plusieurs cycles réduire/restaurer.
- **Processus** : utilisez exclusivement des exécutables de test contrôlés ; vérifiez le mode aperçu, les exclusions, les processus qui disparaissent, les identités incomplètes et l'absence de traitement en double.
- **Installation** : utilisez un environnement de test et vérifiez installation propre, mise à niveau, rollback, désinstallation et conservation des données utilisateur.
- **EXE** : testez séparément le lancement PowerShell et la version compilée PS2EXE.

Les validations statiques ne remplacent pas les essais fonctionnels WPF, Windows Forms, du shell Windows, de l'UAC, du Planificateur de tâches ou de PS2EXE. N'annoncez jamais un essai comme réussi s'il n'a pas réellement été exécuté. Distinguez les résultats réussis, échoués, non exécutés et bloqués par l'environnement.

## Ouvrir une Pull Request

Ouvrez une PR vers `main` et fournissez :

- un résumé du problème et de la solution ;
- les chemins/fonctions concernés et les compromis éventuels ;
- les commandes et scénarios réellement exécutés, avec leurs résultats ;
- les vérifications non exécutées et la raison ;
- les impacts sur la compatibilité, la sécurité, l'installation, la configuration ou la documentation.

Mettez à jour le cahier des charges, le guide utilisateur, le guide de tests ou le changelog lorsqu'un changement modifie les comportements ou les procédures. Ne désactivez pas une étape CI pour obtenir artificiellement un résultat vert. N'intégrez pas de secrets, de journaux personnels ou de fichiers de configuration utilisateur.

## Licence

Les contributions sont proposées sous la licence MIT du dépôt. En soumettant une contribution, vous confirmez être autorisé à la fournir sous cette licence.
