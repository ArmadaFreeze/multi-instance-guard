# Contribuer à MultiInstance Guard

Merci de contribuer à MultiInstance Guard. Les changements doivent préserver la sécurité de la gestion des processus, la compatibilité Windows PowerShell 5.1 et la réactivité de l'interface WPF.

## Environnement de développement

Le projet cible :

- Windows 10 ou Windows 11 ;
- Windows PowerShell 5.1 (et non PowerShell 7 comme substitut de validation) ;
- les composants WPF et Windows Forms disponibles sur Windows ;
- un environnement Windows de test pour les scénarios d'interface, d'installation et de distribution.

Les contrôles locaux ne nécessitant pas Windows peuvent aider à la revue, mais ils ne remplacent pas le parseur et le runtime Windows PowerShell 5.1.

## Workflow Git

1. Actualiser son état de référence depuis `main`.
2. Créer une branche dédiée à un seul sujet cohérent, par exemple `fix/...`, `feature/...` ou `docs/...`.
3. Implémenter le changement sans développer directement sur `main`.
4. Ajouter ou adapter les tests et la documentation correspondants.
5. Examiner les différences et vérifier qu'aucun fichier ou changement sans rapport n'est inclus.
6. Ouvrir une Pull Request vers `main`, avec le problème, la solution, les risques et les résultats de validation.
7. Attendre les contrôles requis et résoudre les commentaires avant fusion.

Ne pas empiler des modifications sans rapport dans une même Pull Request. Ne pas supprimer une branche contenant du travail non fusionné.

## Compatibilité et style PowerShell

- Utiliser uniquement la syntaxe et les API compatibles avec Windows PowerShell 5.1.
- Garder les responsabilités isolées dans des fonctions spécialisées.
- Préférer des noms explicites et une gestion d'erreurs cohérente.
- Ne pas masquer les erreurs de parsing avec des `catch` trop larges ou des validations qui ignorent les échecs.
- Ne pas ajouter de dépendance sans expliquer son utilité, son installation, sa version et son impact sur la distribution.
- Respecter l'affinité de thread WPF : les contrôles graphiques sont mis à jour sur leur Dispatcher.
- Détacher les gestionnaires d'événements et libérer les ressources lorsque leur cycle de vie se termine.
- Éviter les accès disque et les opérations longues sur le thread UI.

## Exigences de sécurité pour le moteur de processus

Toute modification touchant la détection ou la fermeture des processus doit conserver les garanties suivantes :

- le mode aperçu reste activé par défaut ;
- la fermeture automatique est inactive tant que l'utilisateur ne l'a pas explicitement activée ;
- l'identité du processus est vérifiée à partir du PID, du chemin réel et de l'heure de démarrage lorsqu'elle est disponible ;
- une donnée d'identité inconnue, inaccessible ou contradictoire provoque un refus de fermeture ;
- le code tient compte de la réutilisation des PID et des conditions de concurrence entre détection et action ;
- les processus Windows critiques, l'image de l'application et les processus de test ne doivent pas être ciblés par erreur ;
- les erreurs d'accès ne sont jamais interprétées comme une permission de fermer ;
- les essais de fermeture utilisent uniquement un exécutable de test contrôlé.

Une modification qui affaiblit un de ces invariants doit être refusée, même si elle améliore les performances ou simplifie le code.

## Validation requise

### Contrôles automatisés

Sur Windows, depuis la racine du dépôt, utiliser Windows PowerShell 5.1 :

```powershell
$PSVersionTable.PSVersion
.\\tests\\Validate-Project.ps1
```

Le validateur vérifie le parsing des scripts, le XAML intégré, les noms/références de contrôles WPF et des invariants de fonctionnement et de sécurité. Il appelle aussi les contrôles de contrat de l'installateur présents dans `tests/Validate-Installer.ps1`.

La CI Windows du dépôt exécute ces validations sur les événements configurés. Vérifier le résultat associé au SHA exact de la tête de la Pull Request ; un résultat ancien ou provenant d'une autre branche ne valide pas le changement courant.

### Essais fonctionnels Windows

Les changements touchant le moteur de surveillance, le Dispatcher, la zone de notification, le démarrage ou l'arrêt doivent être vérifiés sur une session Windows interactive. Utiliser la matrice de [docs/TESTS.md](docs/TESTS.md), notamment :

- démarrage, réduction, restauration et fermeture ;
- clic gauche/droit et commandes du menu NotifyIcon ;
- analyse pendant l'activité de l'interface, pause/reprise et arrêt pendant un scan ;
- règles, exclusions, mode aperçu et processus de test contrôlés ;
- installation, mise à niveau, désinstallation et conservation des données ;
- génération et exécution de l'EXE si le changement affecte le packaging.

Ne pas déclarer un essai réussi s'il n'a pas été réellement exécuté. Marquer chaque point comme réussi, échoué, non exécuté ou bloqué par l'environnement.

## Documentation et versionnement

Mettre à jour la documentation de l'utilisateur et les documents techniques lorsque le comportement change. Tenir à jour les notes de version et appliquer le versionnement sémantique :

- PATCH : correction compatible ;
- MINOR : nouvelle fonctionnalité compatible ;
- MAJOR : changement incompatible important.

Les instructions d'installation doivent mentionner les dépendances externes et distinguer le lancement du script PowerShell de l'exécution de l'EXE PS2EXE.

## Description attendue d'une Pull Request

Inclure au minimum :

- **Contexte :** problème observé et scénario concerné.
- **Changement :** fichiers et comportement modifiés.
- **Sécurité :** impact sur les décisions de fermeture et les protections de processus.
- **Tests exécutés :** commandes, environnement et résultat exact.
- **Tests non exécutés :** essais Windows réels ou dépendances indisponibles.
- **Documentation :** pages mises à jour et limitations connues.

Avant de demander une revue, relire le diff complet, vérifier les références de fichiers et confirmer que la branche est à jour avec `main`.
