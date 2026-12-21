# Politique de sécurité

## Versions et périmètre

MultiInstance Guard est une application Windows qui observe les processus locaux et peut, lorsque l'utilisateur l'active, fermer des instances considérées comme supplémentaires. Les zones sensibles comprennent notamment :

- l'identification d'un processus avant une fermeture ;
- le traitement des processus Windows critiques et du processus applicatif ;
- le mode global, les règles et les exclusions ;
- l'élévation UAC et les tâches de démarrage Windows ;
- l'installation, la mise à niveau, le rollback et la désinstallation ;
- l'import/export de configuration et la journalisation locale.

La branche `main` est la branche de référence. Consultez le dépôt et ses notes de version pour connaître l'état exact des changements et des correctifs.

## Signaler une vulnérabilité

**N'ouvrez pas d'issue publique et ne publiez pas de détails exploitables dans une Pull Request pour signaler une vulnérabilité.**

Lorsque la fonctionnalité est disponible pour ce dépôt, utilisez le mécanisme de signalement privé de GitHub : onglet **Security**, puis **Advisories** et **Report a vulnerability**. Si ce mécanisme n'est pas activé, contactez le propriétaire du dépôt en privé via son profil GitHub et demandez un canal de divulgation confidentiel. N'incluez aucun secret ou donnée personnelle dans le premier message.

Fournissez, dans la mesure du possible :

- la version ou le commit concerné ;
- la version de Windows et de Windows PowerShell ;
- les prérequis et les étapes minimales de reproduction ;
- le comportement attendu et le comportement observé ;
- l'impact potentiel et les composants concernés ;
- une preuve de concept non destructive, si elle est nécessaire ;
- les mesures d'atténuation déjà identifiées.

Pour limiter l'exposition, retirez les noms de compte, chemins personnels, informations d'entreprise, identifiants, jetons et données de configuration privées des captures, journaux et exemples.

## Principes de sécurité du projet

Les modifications de gestion des processus doivent respecter les règles suivantes :

1. Le mode aperçu reste le comportement par défaut.
2. La fermeture automatique exige une activation explicite de l'utilisateur.
3. Une fermeture ne peut pas être autorisée par le seul nom d'un processus.
4. Le PID, le chemin et l'heure de démarrage doivent être revérifiés immédiatement avant l'action.
5. Une erreur d'accès ou une identité incomplète doit entraîner un refus de fermeture.
6. Le processus de MultiInstance Guard et les processus Windows critiques doivent être protégés par des garde-fous permanents.
7. Une course entre la détection et la fermeture, y compris la réutilisation d'un PID, doit être prise en compte.
8. Les tests destructifs sur des processus Windows réels sont interdits ; utilisez un exécutable de test contrôlé.

## Note de transparence sur main 2.0.2

Dans le code de `main` version 2.0.2, le contrôle d'heure de démarrage de la fermeture automatique ne refuse pas systématiquement l'action lorsque cette métadonnée est inaccessible. Cela ne satisfait pas le principe de refus par défaut énoncé ci-dessus. Tant qu'un correctif dédié n'est pas intégré et validé sur Windows, conservez la fermeture automatique désactivée et utilisez le mode aperçu.

Cette note décrit une limitation connue de la révision indiquée ; elle ne prétend pas que les branches ou Pull Requests non fusionnées ont corrigé le comportement livré dans `main`.

## Réponse et divulgation

Le mainteneur doit confirmer la réception du signalement, reproduire le problème dans un environnement contrôlé, évaluer son impact et préparer un correctif accompagné de tests adaptés. La publication des détails doit être coordonnée avec la disponibilité d'un correctif ou de mesures d'atténuation. Ne publiez pas de secret, jeton d'accès ou donnée personnelle dans les commits, les logs de CI ou les pièces jointes publiques.
