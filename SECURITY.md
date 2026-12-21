# Politique de sécurité

## Versions et périmètre

La cible documentée du projet est Windows 10/11 avec Windows PowerShell 5.1. Les signalements portant sur la version actuelle de `main` sont prioritaires. Les anciennes versions peuvent ne plus recevoir de corrections.

MultiInstance Guard inspecte les métadonnées des processus et peut, lorsque l'utilisateur active explicitement cette fonction, fermer des instances supplémentaires. Une erreur de détection ou de fermeture peut interrompre un travail utilisateur. Toute vulnérabilité pouvant conduire à cibler un mauvais processus, contourner les protections ou exécuter du code avec des privilèges inattendus doit être traitée comme sensible.

## Signaler une vulnérabilité

**N'ouvrez pas de ticket public contenant une preuve d'exploitation, un code d'exploitation ou des détails permettant à un tiers de reproduire une vulnérabilité non corrigée.**

Lorsque le signalement privé de vulnérabilités GitHub est activé pour ce dépôt, utilisez l'onglet **Security** puis **Advisories**, ou ouvrez directement [le formulaire de signalement privé](https://github.com/ArmadaFreeze/multi-instance-guard/security/advisories/new). Ce lien n'est utilisable que si la fonctionnalité est activée. Si elle n'est pas disponible, contactez le mainteneur par un canal GitHub direct et demandez un moyen de transmission privé avant toute divulgation publique.

Un signalement utile peut contenir :

- la version du logiciel et le commit ou tag concerné ;
- la version de Windows et de Windows PowerShell ;
- les conditions nécessaires pour reproduire le problème ;
- l'impact constaté et les privilèges requis ;
- une description des étapes de reproduction, transmise de manière privée ;
- des journaux expurgés des chemins personnels, noms de compte, identifiants et autres données sensibles.

Ne transmettez jamais de mots de passe, jetons d'accès, clés privées, fichiers de configuration contenant des secrets ou données personnelles inutiles.

N'envoyez pas de liste complète de processus, d'arguments de ligne de commande, de dump mémoire ni de fichier de configuration utilisateur. Même pour un diagnostic, ne joignez que les informations strictement nécessaires et expurgées ; les chemins, noms de compte, arguments et données de processus peuvent révéler des informations privées.

Le mainteneur pourra demander des précisions et coordonner une correction avant publication. Aucun délai de réponse ou de correction n'est garanti par cette politique.

## Mesures de sécurité et limites connues

- Le mode aperçu est le comportement par défaut ; il ne ferme pas les processus détectés.
- La fermeture automatique est une fonction destructive qui nécessite une activation explicite.
- Les exclusions et la protection des processus Windows réduisent le risque de faux positifs, mais ne garantissent pas qu'une détection sera toujours correcte.
- Les chemins et métadonnées de certains processus peuvent être inaccessibles. Une donnée inaccessible ne doit jamais être interprétée comme une autorisation de fermeture.
- Le README décrit le traitement normal comme local, sans télémétrie ni transmission réseau des données de processus par le code fourni.
- La génération facultative de l'EXE peut télécharger le module PS2EXE depuis PowerShell Gallery.

Avant d'activer la fermeture automatique, vérifiez les règles et exclusions en mode aperçu. Pour les essais destructifs, utilisez uniquement un exécutable de test contrôlé, jamais un processus Windows réel ou une application contenant des données importantes.

## Conseils pour les utilisateurs

En cas de comportement inattendu :

1. Désactivez la fermeture automatique.
2. Mettez la surveillance en pause ou quittez l'application si son comportement n'est pas maîtrisé.
3. Conservez une copie des journaux pertinents après avoir supprimé les informations personnelles.
4. Indiquez la version de Windows, la version de PowerShell, la version de MultiInstance Guard et les étapes qui ont conduit au problème.

La protection intégrée des processus critiques ne remplace ni les mécanismes de sécurité de Windows, ni une sauvegarde des données utilisateur.
