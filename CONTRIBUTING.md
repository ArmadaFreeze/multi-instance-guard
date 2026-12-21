# Contribuer à MultiInstance Guard

Merci de contribuer à MultiInstance Guard. Le projet contrôle des processus Windows : les changements qui touchent à l'identité des processus, à la fermeture automatique, au Dispatcher, à la zone de notification et à l'installation doivent privilégier la sûreté et la stabilité plutôt que la quantité de fonctionnalités.

## Environnement de développement

L'environnement de référence est :

- Windows 10 ou Windows 11.
- Windows PowerShell 5.1 (`powershell.exe`), exécuté en STA pour les scénarios WPF.
- WPF et Windows Forms fournis par Windows.
- Git et un compte GitHub ayant accès au dépôt.

Ne supposez pas qu'un script compatible avec PowerShell 7 est également compatible avec Windows PowerShell 5.1. PS2EXE est une dépendance facultative pour la construction du binaire, pas une condition d'exécution du script source.

## Branches et Pull Requests

- Créez une branche dédiée à chaque changement cohérent, depuis la dernière version de `main`.
- Utilisez un préfixe explicite, par exemple `fix/`, `feature/`, `docs/` ou `ci/`.
- Ne poussez jamais de développement directement sur `main`.
- Gardez la Pull Request limitée à un objectif clairement décrit.
- Ne fusionnez pas une PR sur la seule base de son état « mergeable » : examinez le diff, les contrôles requis et les risques de régression.
- Ne supprimez une branche distante qu'après avoir confirmé que sa PR est fusionnée et que le commit de fusion est présent sur `main`.

## Règles de qualité

Pour les changements PowerShell :

- Respectez Windows PowerShell 5.1 et utilisez des constructions .NET compatibles avec la version réellement ciblée.
- Utilisez des fonctions spécialisées et une gestion d'erreurs explicite.
- Libérez les objets `System.Diagnostics.Process`, objets COM, timers, ressources WinForms et runspaces lorsqu'ils ne sont plus nécessaires.
- Évitez les variables globales supplémentaires et les événements qui restent abonnés après fermeture.
- Ne bloquez pas le Dispatcher WPF avec une opération disque ou un inventaire de processus potentiellement long.
- Effectuez toutes les mises à jour graphiques sur le Dispatcher WPF.

Pour les changements de sécurité des processus :

- Ne prenez jamais une décision de fermeture à partir du seul nom du processus.
- Revérifiez le PID, le chemin et l'heure de démarrage immédiatement avant toute action.
- Traitez une métadonnée manquante ou une erreur d'accès comme une impossibilité de confirmer l'identité, jamais comme une autorisation.
- Protégez le processus applicatif et les processus Windows critiques avec des garde-fous non contournables par une préférence ordinaire.
- Gardez le mode aperçu comme comportement par défaut ; toute fermeture automatique doit demander une activation explicite.
- N'utilisez que des processus de test dédiés pour les essais de fermeture. Ne réalisez pas de test destructif sur un processus Windows réel.

## Commandes de validation

Depuis la racine du dépôt, sur Windows PowerShell 5.1 :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Project.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Installer.ps1
```

La première commande effectue les contrôles statiques du projet et appelle les contrôles d'installateur présents dans le validateur. La seconde permet de relancer directement ces derniers. Vérifiez les scripts et workflows réellement présents sur la branche testée avant de rapporter les résultats.

Une validation statique réussie ne signifie pas que WPF, Windows Forms, NotifyIcon, le shell, l'UAC ou l'EXE ont été testés. Pour ces aspects, suivez les scénarios de [docs/TESTS.md](docs/TESTS.md) sur une machine Windows de test. Consignez chaque contrôle comme réussi, échoué, non exécuté ou bloqué par l'environnement.

## Contenu attendu d'une Pull Request

La description de la PR doit préciser :

1. Le problème ou besoin traité.
2. La solution choisie et les fichiers impactés.
3. Les risques et les comportements existants à préserver.
4. Les commandes de validation réellement exécutées, avec leurs résultats.
5. Les tests fonctionnels Windows réalisés et ceux qui restent à faire.
6. Les éventuels changements de configuration, compatibilité, version ou documentation.

Ne déclarez jamais un test réussi s'il n'a pas été exécuté. N'affirmez pas avoir compilé un EXE ou validé l'interface WPF si cela n'a pas été réalisé sur un environnement Windows approprié.

## Documentation et manifeste

Mettez à jour la documentation concernée lorsque le comportement ou les procédures changent. Si un fichier modifié est répertorié dans `SHA256SUMS.txt`, recalculez son empreinte selon la convention utilisée par le dépôt et vérifiez le manifeste avant d'ouvrir la PR.

## Rapports de bugs

Un rapport utile décrit la version de Windows, la version de PowerShell, les étapes de reproduction, le résultat attendu, le résultat observé et les extraits pertinents du journal. Retirez les chemins personnels, noms de compte, identifiants, jetons et autres données sensibles avant publication. Pour une vulnérabilité, utilisez plutôt la procédure privée décrite dans [SECURITY.md](SECURITY.md).
