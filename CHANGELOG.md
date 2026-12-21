# Changelog

## [2.0.3] - 2026-12-21

### Sécurité
- La fermeture automatique exige maintenant une identité vérifiable : PID ciblé, chemin complet de l'exécutable et heure de démarrage capturée au scan.
- Toute donnée d'identité inaccessible ou incohérente bloque la fermeture.

### Qualité et validation
- Ajout de tests non destructifs pour la fonction de comparaison d'identité.
- Adaptation de la validation statique Windows PowerShell 5.1 à la nouvelle vérification d'identité.
- Exécution du test ciblé d'identité dans le workflow GitHub Actions.
- Documentation et métadonnées de génération EXE alignées sur la version 2.0.3.
