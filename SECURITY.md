# Politique de sécurité

## Signaler une vulnérabilité

Merci de ne pas publier les détails d'une vulnérabilité non corrigée dans une issue, une discussion ou une Pull Request publique.

Utilisez de préférence le mécanisme de **signalement privé des vulnérabilités** de GitHub, lorsqu'il est activé pour ce dépôt :

https://github.com/ArmadaFreeze/multi-instance-guard/security/advisories/new

Si le formulaire privé n'est pas disponible, ouvrez uniquement une issue publique très succincte demandant un canal de signalement privé. N'y joignez ni preuve de concept, ni détail d'exploitation, ni journal sensible.

Les rapports sont examinés par les mainteneurs selon leur disponibilité. Cette politique ne garantit pas de délai de réponse ou de publication d'un correctif.

## Informations utiles dans un rapport

Dans la mesure où elles peuvent être communiquées sans exposer de données personnelles, fournissez :

- la version ou le commit concerné ;
- la version de Windows et celle de Windows PowerShell ;
- les préconditions nécessaires et les étapes minimales de reproduction ;
- le comportement observé, le comportement attendu et l'impact potentiel ;
- le fait que le mode aperçu ou la fermeture automatique était activé ;
- les éléments de diagnostic strictement nécessaires, expurgés des chemins personnels, noms de compte, arguments de ligne de commande et données privées.

Ne transmettez pas de mot de passe, jeton, clé, fichier de configuration personnel, dump mémoire ou liste complète de processus.

## Périmètre

Les signalements pertinents peuvent notamment concerner :

- une fermeture de processus non autorisée ou le contournement du mode aperçu ;
- une erreur d'identification d'un processus, notamment liée à un PID réutilisé ou à des métadonnées incomplètes ;
- l'exécution avec privilèges élevés, l'UAC ou la tâche de démarrage Windows ;
- l'installation, la mise à niveau, le rollback ou la désinstallation ;
- l'import/export de configuration, les journaux ou la divulgation de données locales ;
- une dépendance, un script de build ou un artefact de distribution compromis.

Les rapports sur des composants externes doivent préciser la dépendance et la version concernées.

## Tests responsables

- Ne testez que des machines, comptes et processus que vous êtes autorisé à utiliser.
- N'effectuez pas d'essais de fermeture automatique sur des processus Windows critiques ou des applications tierces réelles.
- Utilisez un exécutable de test contrôlé pour reproduire une fermeture de processus.
- Évitez toute interruption de service, destruction de données, accès non autorisé ou collecte de données qui ne sont pas nécessaires à la démonstration.

## Mesures de protection du projet

Le projet cible Windows PowerShell 5.1, WPF et Windows Forms. La fermeture automatique doit rester opt-in, le mode aperçu doit rester le comportement initial, et toute identité de processus insuffisante ou incohérente doit conduire à refuser l'action. Les signalements liés à ces garanties sont particulièrement importants.
