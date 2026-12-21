# Politique de sécurité

## Signaler une vulnérabilité

Ne publiez pas les détails d'une vulnérabilité non corrigée dans une issue publique ni dans une Pull Request publique.

Privilégiez la fonction **Private vulnerability reporting / Report a vulnerability** de GitHub, si elle est activée pour ce dépôt : ouvrez l'onglet **Security** du dépôt puis la section **Advisories**. Le dépôt ne documente pas d'adresse électronique de sécurité distincte ; n'inventez pas ou ne déduisez pas d'adresse à contacter.

Si le signalement privé GitHub n'est pas disponible, contactez le mainteneur par un canal privé déjà établi et demandez un moyen de transmission confidentiel. N'envoyez pas de secret, jeton, mot de passe, données personnelles ou journal complet non expurgé.

## Informations utiles

Dans la mesure du possible, incluez :

- la version de MultiInstance Guard et le SHA du commit concerné ;
- la version et le numéro de build de Windows ;
- la version exacte de Windows PowerShell (`$PSVersionTable.PSVersion`) ;
- les étapes minimales permettant de reproduire le problème ;
- l'impact observé et les conditions nécessaires ;
- des extraits de journal expurgés des chemins personnels, noms de compte, identifiants et autres données sensibles.

Pour les problèmes liés à l'arrêt d'un processus, précisez si le mode global, une règle individuelle et la fermeture automatique étaient activés. Utilisez un exécutable de test contrôlé pour toute reproduction qui pourrait fermer un processus.

## Périmètre

Les signalements pertinents comprennent notamment :

- une fermeture d'un processus non ciblé ou une possibilité de contourner les protections de processus ;
- une erreur de validation de l'identité PID / chemin / heure de démarrage ou un risque lié à la réutilisation des PID ;
- une élévation de privilèges inattendue, un démarrage automatique non autorisé ou une action d'installation/désinstallation destructive ;
- une corruption, une divulgation ou une modification non autorisée de la configuration et des journaux ;
- une vulnérabilité dans une dépendance ou dans le processus de génération de l'EXE.

Les problèmes d'ergonomie ou les bugs ordinaires sans impact de sécurité peuvent être signalés dans les issues publiques, en retirant les données personnelles des journaux et captures d'écran.

## Modèle de sécurité et limites connues

MultiInstance Guard demande des privilèges administrateur pour inspecter certains processus et agir sur des processus de niveau de privilège élevé. La fermeture automatique peut interrompre un travail et provoquer une perte de données. Le mode aperçu est donc le réglage initial recommandé ; l'activation de la fermeture automatique doit être explicite.

Les protections intégrées réduisent le risque d'une fermeture incorrecte, mais ne rendent pas le logiciel infaillible et ne prouvent pas qu'une application ne doit accepter qu'une seule instance. Le mode global peut détecter comme doublons des instances lancées volontairement. Les informations de processus peuvent également être inaccessibles ou changer entre l'inventaire et l'action.

Les builds PS2EXE et le module communautaire utilisé pour les générer constituent une chaîne de distribution distincte du lancement du script PowerShell ; ils doivent être vérifiés séparément.

## Traitement des signalements

Le mainteneur doit examiner le signalement, confirmer autant que possible l'impact et déterminer si une correction, une mesure d'atténuation ou une clarification documentaire est nécessaire. Le calendrier de réponse dépend de la disponibilité du mainteneur ; aucun délai de prise en charge n'est garanti par ce dépôt.

Ne divulguez publiquement les détails techniques qu'après coordination avec le mainteneur et disponibilité d'une correction ou d'une mesure d'atténuation appropriée.
