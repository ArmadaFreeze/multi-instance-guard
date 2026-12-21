# Validation et tests — MultiInstance Guard

## Validation automatisée

Le workflow **Windows static validation** (fichier .github/workflows/windows-static-validation.yml) s'exécute à chaque push sur **main** et sur la branche de finition UI, à chaque Pull Request visant **main** et sur déclenchement manuel.

Il utilise un runner Windows 2022 et Windows PowerShell 5.1. Le script tests/Validate-Project.ps1 effectue des contrôles statiques sans lancer l'application :

- parsing de tous les fichiers PowerShell avec le parseur officiel ;
- extraction et validation XML du XAML embarqué ;
- vérification des états de focus clavier et des noms accessibles des principaux contrôles ;
- vérification de la virtualisation/recyclage des tableaux et listes ;
- vérification du comportement des actions dépendantes d'une sélection (règles, exclusions, processus) ;
- présence et mise à jour des états vides des listes, tableaux et du journal filtré ;
- unicité des noms x:Name ;
- résolution des références littérales Get-Control ;
- vérification de quelques invariants de sécurité : mode aperçu initial, mode global désactivé, exclusion du PID applicatif et revalidation de l'identité du processus avant Kill() ;
- vérification de l'acheminement des actions de la zone de notification vers le Dispatcher WPF et de la libération des ressources.

Le validateur `tests/Validate-Project.ps1` appelle également `tests/Validate-Installer.ps1` dans le même job Windows PowerShell 5.1. Cette suite vérifie statiquement les points d'entrée et raccourcis d'installation/désinstallation, la confirmation explicite, la découverte de la tâche planifiée en échec fermé, la vérification de son absence après suppression, l'élévation UAC limitée à la suppression de cette tâche, la validation préalable des chemins du profil d'origine, la conservation de `%APPDATA%\\MultiInstanceGuard` et les empreintes SHA-256 des scripts d'installation et de désinstallation. Elle ne lance pas ces scripts et ne remplace donc pas un essai d'installation ou de désinstallation sur Windows.

Cette CI ne prétend pas simuler le shell Windows, créer une fenêtre WPF, vérifier l'interactivité du menu de notification ou tester une fermeture de processus réelle.

La collecte des métadonnées de processus s'exécute dans un runspace PowerShell dédié. Le worker ne retourne que le PID, le nom, le chemin et la date de démarrage ; il libère les objets `Process` qu'il a ouverts. Le traitement des règles, les décisions de keeper, les journaux, les notifications et toute fermeture éventuelle restent sur le Dispatcher WPF. Lorsqu'une pause est activée pendant la collecte, les résultats du scan sont ignorés avant l'application des règles. À la fermeture, le pipeline de collecte est arrêté et son runspace est libéré.

## Essais fonctionnels Windows requis

À exécuter sur une machine Windows 10/11 de test, après chaque changement qui touche l'interface, le moteur de surveillance, le démarrage ou l'arrêt. Pour les essais de fermeture, utiliser exclusivement un petit exécutable de test contrôlé.

| Domaine | Vérification | Critère attendu |
|---|---|---|
| Démarrage | Lancement BAT et EXE, mode STA, demande UAC et annulation UAC. | L'application s'ouvre en mode élevé et STA ; une annulation UAC interrompt le lancement proprement. |
| Interface | Ouverture des quatre espaces, redimensionnement, réduction et restauration répétées. | Tous les onglets restent accessibles ; les contrôles essentiels ne sont pas coupés. |
| Actions rapides | Examiner les trois actions rapides du tableau de bord à la taille minimale et à la taille standard. | Les libellés restent alignés à gauche, lisibles et accessibles au clavier. |
| Zone de notification | Clic gauche/droit, menu contextuel, Ouvrir, Analyser, Pause, Reprendre et Quitter. | Chaque commande déclenche l'action correspondante sans bloquer le shell ni laisser d'icône résiduelle. |
| Libellé de pause | Mettre en pause, puis reprendre depuis le bouton de la fenêtre et depuis le menu de notification. | Le libellé et l'info-bulle indiquent toujours l'action suivante (Pause ou Reprendre). |
| Surveillance | Analyse manuelle et périodique, absence de chevauchement, pause/reprise et processus qui disparaissent pendant le scan. | Aucun scan ne se chevauche ; un processus terminé pendant la collecte n'interrompt pas l'analyse. |
| Réactivité asynchrone | Lancer une analyse pendant la navigation entre les onglets et la saisie dans les recherches. | La fenêtre reste interactive ; aucun contrôle WPF n'est modifié depuis le runspace de collecte. |
| Pause pendant une collecte | Démarrer une analyse automatique ou manuelle, activer Pause avant sa fin, puis éventuellement reprendre avant le retour du worker. | Le résultat en attente reste ignoré, même après Reprendre ; aucune règle ni fermeture n'est appliquée avec ce résultat. Les boutons de scan restent désactivés tant que la surveillance est en pause. |
| Arrêt pendant une collecte | Quitter l'application pendant une énumération en cours. | Le runspace et le pipeline sont arrêtés et libérés sans rappel UI tardif. |
| Règles | Ajout, activation, désactivation, suppression et détection de plusieurs instances de test. | Les règles individuelles détectent uniquement les chemins exacts configurés ; l'instance conservée suit l'option choisie. |
| Sécurité | Mode aperçu, exclusions, confirmation de fermeture et vérification qu'aucun processus non ciblé n'est fermé. | En mode aperçu aucun processus n'est fermé ; en mode protection, seuls les doublons ciblés sont candidats et leur identité est revalidée. |
| Identité inconnue | Simuler une lecture StartTime impossible pendant la collecte ou juste avant la fermeture. | L'application journalise un avertissement et ne ferme pas le processus si l'heure de démarrage ne peut pas être vérifiée. |
| Réutilisation de PID | Relancer plusieurs fois un même exécutable de test entre les analyses afin de provoquer la réutilisation d'un PID lorsque possible. | Une instance nouvellement créée n'hérite pas du statut keeper de l'ancien processus ; l'identité est comparée par PID, chemin et heure de démarrage. |
| Données | Sauvegarde/restauration de configuration, configuration corrompue, export TXT/CSV et rotation du journal. | Les données restent lisibles et cohérentes ; une configuration corrompue est préservée pour diagnostic. |
| Recherche du journal | Filtrer sur une heure, un niveau (INFO/WARN/ERROR) et un fragment de message ; laisser le journal atteindre sa limite. | Les nouveaux événements suivent le même filtre et les anciennes entrées supprimées ne restent pas visibles. |
| Installation | Installation propre, prévalidation de l'environnement, sauvegarde préalable des dossiers existants, mise à niveau avec échec forcé pendant la copie, restauration du programme et du menu Démarrer, rollback des seuls dossiers créés lors d'une première installation, conservation des données et réinstallation. | L'échec restaure l'état préexistant ; les dossiers utilisateur et données locales restent intacts. |
| Distribution | Génération PS2EXE et exécution de l'EXE sur une installation Windows propre. | L'EXE démarre sur une machine de test sans dépendance de développement manquante. |

## Règle de compte rendu

Pour chaque essai, consigner séparément :

- **Réussi** : le scénario a été réellement exécuté et son critère satisfait.
- **Échoué** : le scénario a été exécuté et son critère non satisfait.
- **Non exécuté** : le test n'a pas été lancé.
- **Bloqué par l'environnement** : une dépendance ou une permission a empêché son exécution.

Une réussite du workflow statique ne vaut jamais validation fonctionnelle de WPF, de Windows Forms, du shell, de l'UAC ou de la génération EXE.

## Vérifications UI ciblées — finition WPF

Ces essais complètent la validation statique pour les changements d'interface de la branche UI :

| Domaine | Vérification | Critère attendu |
|---|---|---|
| Fenêtre minimale | Redimensionner à 980 × 650 px (dimensions minimales déclarées). | Aucun contrôle essentiel coupé ; navigation et boutons utilisables. |
| Fenêtre standard | Vérifier 1320 × 820 px puis 1440 × 900 px. | Hiérarchie visuelle stable et panneaux correctement espacés. |
| Mise à l'échelle | Tester l'échelle Windows à 100 %, 125 %, 150 % et 200 %. | Texte net, aucune superposition ni commande inaccessible. |
| Clavier | Parcourir les onglets, champs, tableaux et actions avec Tab, Maj+Tab, flèches et Entrée/Espace. | Le focus reste visible et les actions suivent le contrôle sélectionné. |
| États vides | Vider chaque liste, puis filtrer avec une recherche sans résultat. | Le message explique l'état et disparaît dès qu'un résultat revient. |
| Recherche du journal | Filtrer sur une heure, un niveau (INFO/WARN/ERROR) et un fragment de message ; laisser le journal atteindre sa limite. | Les nouveaux événements suivent le même filtre et les anciennes entrées supprimées ne restent pas visibles. |
| Actions contextuelles | Ouvrir les actions avant et après sélection d'une ligne, puis après actualisation automatique. | La sélection reste sur la même instance (PID, chemin et date de démarrage connus) tant qu'elle est présente et visible ; si l'heure de démarrage est inconnue, la sélection est abandonnée au prochain rafraîchissement. |
| Tableau de processus | Parcourir un grand nombre de lignes et faire défiler rapidement pendant plusieurs analyses. | Les lignes restent lisibles ; le scroll et la sélection restent stables tant que les données ne changent pas. |

La fenêtre WPF est une application de bureau ; les tailles mobiles d'une application web ne constituent pas une cible de compatibilité pour cette interface. La taille minimale déclarée reste 980 × 650 px.
