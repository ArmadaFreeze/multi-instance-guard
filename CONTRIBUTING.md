# Contribuer à MultiInstance Guard

Merci de contribuer à MultiInstance Guard. Les contributions doivent améliorer la fiabilité, la sécurité, la compatibilité ou l'ergonomie réelle du logiciel. Une interface ou une documentation qui annonce un comportement ne suffit pas : le comportement doit être vérifié.

## Avant de commencer

Consultez les documents suivants :

- [README](README.md) pour la présentation, les prérequis et les procédures utilisateur.
- [Cahier des charges](docs/CAHIER_DES_CHARGES.md) pour les exigences fonctionnelles et de sécurité.
- [Architecture](docs/ARCHITECTURE.md) pour l'organisation actuelle du code.
- [Installation](docs/INSTALLATION.md) pour les scripts d'installation et de désinstallation.
- [Tests](docs/TESTS.md) pour les contrôles automatisés et les essais Windows requis.
- [Politique de sécurité](SECURITY.md) pour signaler une vulnérabilité.

## Environnement de développement

La cible de compatibilité est Windows 10/11 avec Windows PowerShell 5.1 et les composants WPF/.NET Framework fournis par Windows. Les modifications touchant l'interface ou les intégrations Windows doivent être vérifiées sur un poste Windows.

N'introduisez pas de syntaxe ou d'API propre à PowerShell 7 sans décision explicite de faire évoluer les prérequis du projet. Les scripts doivent continuer à fonctionner en Windows PowerShell 5.1.

## Workflow Git

1. Mettez à jour votre copie locale depuis la dernière version de `main`.
2. Créez une branche dédiée à un changement cohérent. Préfixes recommandés : `feature/`, `fix/`, `docs/` ou `ci/`.
3. Limitez la branche à un objectif principal et évitez les changements sans rapport.
4. Ajoutez ou adaptez les tests et la documentation associés.
5. Exécutez les validations applicables avant d'ouvrir la Pull Request.
6. Ouvrez une Pull Request vers `main` avec une description du problème, de la solution, des risques et des tests.
7. Traitez les échecs de CI et les remarques de revue avant de demander la fusion.

Ne développez pas directement sur `main`. Ne fusionnez pas une branche dont les changements ne sont pas compris ou dont les vérifications critiques sont en échec.

## Exigences de code

### PowerShell et ressources

- Préservez la compatibilité Windows PowerShell 5.1.
- Utilisez des fonctions spécialisées et des responsabilités claires.
- Préférez une gestion d'erreurs explicite ; ne transformez pas une erreur d'accès en résultat positif.
- Libérez les objets `System.Diagnostics.Process`, les runspaces, les objets PowerShell, les icônes et les menus lorsqu'ils ne sont plus nécessaires.
- Évitez les événements enregistrés plusieurs fois ou les callbacks qui continuent après la fermeture de l'application.
- Ne laissez pas une analyse se chevaucher avec une autre.

### WPF, Windows Forms et zone de notification

- N'exécutez pas d'opération longue sur le thread du Dispatcher WPF.
- Effectuez les mises à jour de contrôles WPF depuis le Dispatcher.
- Les callbacks de `NotifyIcon` et du menu doivent rester courts et transmettre les actions au Dispatcher.
- Vérifiez la réduction, la restauration, les clics gauche/droit, les commandes du menu et la fermeture propre.
- Préservez la libération de `NotifyIcon` et `ContextMenuStrip` à la sortie.

### Gestion des processus

- Identifiez un processus par une identité suffisamment forte : PID, chemin complet et heure de démarrage lorsque disponible.
- Revalidez l'identité juste avant une action destructive.
- Tenez compte de la réutilisation des PID et des processus qui disparaissent pendant une analyse.
- Conservez le mode aperçu par défaut.
- N'affaiblissez jamais les protections des processus Windows, du processus MultiInstance Guard ou des hôtes qui exécutent l'application.
- Utilisez uniquement des exécutables de test contrôlés pour les essais de fermeture.
- Une erreur d'accès ou une identité incomplète doit empêcher la fermeture.

## Tests attendus

Depuis la racine du dépôt, exécutez les validateurs présents dans `tests/`, notamment :

```powershell
.\tests\Validate-Project.ps1
.\tests\Validate-Installer.ps1
```

Ces scripts couvrent des vérifications statiques et des contrats d'installation. Ils ne valident pas à eux seuls l'interface réelle ou les intégrations Windows.

Pour toute modification concernée, complétez les essais de [docs/TESTS.md](docs/TESTS.md) : démarrage, pause/reprise, zone de notification, règles, exclusions, processus de test, configuration, installation/désinstallation et génération EXE. N'affirmez pas qu'un essai a réussi s'il n'a pas été exécuté.

Dans la Pull Request, indiquez séparément :

- les tests exécutés et leurs résultats ;
- les tests non exécutés ;
- les tests bloqués par l'environnement ;
- les vérifications nécessitant un poste Windows réel.

## Pull Request

Une Pull Request de qualité doit :

- expliquer le besoin utilisateur ou le défaut corrigé ;
- décrire les changements fonctionnels et techniques ;
- signaler les impacts sur la configuration, les données et la compatibilité ;
- inclure les tests ajoutés ou adaptés ;
- documenter les tests réellement exécutés ;
- mettre à jour le README, le cahier des charges ou les guides concernés ;
- rester à jour avec `main` et ne pas introduire de conflits ;
- ne pas inclure de secrets, de journaux contenant des données personnelles ou de fichiers générés sans raison.

La fusion doit attendre que les vérifications requises soient concluantes. La CI statique ne remplace jamais les essais WPF, WinForms, shell Windows, UAC ou EXE sur une machine Windows.

## Licence

Le projet est distribué sous licence MIT. En soumettant une contribution, vous acceptez qu'elle soit intégrée et distribuée selon les conditions de la licence du dépôt.
