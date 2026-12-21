# Cahier des charges — MultiInstance Guard

**Version du document :** 1.0  
**Version de l'application décrite :** 2.0.4  
**Date :** 21 décembre 2026  
**Statut :** application implémentée ; validation d'exécution Windows à compléter.

## 1. Présentation du projet

MultiInstance Guard est une application de bureau Windows destinée à détecter les instances multiples d'un même fichier exécutable. Elle permet de surveiller des programmes désignés par l'utilisateur ou, de façon facultative, un ensemble plus large de processus. L'application peut fonctionner en mode aperçu ou, après activation explicite, fermer les instances considérées comme supplémentaires.

Le produit est réalisé en Windows PowerShell 5.1, avec une interface WPF et une icône de notification basée sur Windows Forms.

## 2. Objectifs

- Détecter les lancements multiples d'un même exécutable en s'appuyant sur son chemin complet.
- Permettre une surveillance ciblée par règles et une surveillance globale facultative.
- Réduire les risques de fermeture incorrecte grâce au mode aperçu, aux confirmations, aux exclusions et aux vérifications avant fermeture.
- Fournir une interface centralisée pour consulter les processus, les règles, les détections et les paramètres.
- Permettre un fonctionnement discret depuis la zone de notification Windows.
- Conserver localement la configuration et l'historique d'activité.

## 3. Périmètre fonctionnel

### Inclus

- Interface WPF en français organisée autour du tableau de bord, des règles/processus, du journal et des paramètres.
- Analyse périodique et analyse manuelle des processus accessibles.
- Règles de surveillance par chemin EXE.
- Mode global avec exclusions intégrées et personnalisées.
- Mode aperçu et fermeture automatique facultative.
- Sélection d'une instance à conserver.
- Notifications, journalisation, export et sauvegarde/restauration.
- Réduction dans la zone de notification et menu contextuel.
- Installation utilisateur, désinstallation et option de démarrage avec Windows.
- Génération facultative d'un EXE via PS2EXE.

### Hors périmètre actuel

- Surveillance à distance d'autres ordinateurs.
- Tableau de bord web, service Windows dédié ou agent en arrière-plan séparé.
- Gestion centralisée multi-utilisateur ou synchronisation cloud.
- Détection de doublons par arguments de ligne de commande, session utilisateur ou contenu mémoire : la logique actuelle regroupe selon le chemin de l'exécutable.
- Garantie qu'une application donnée ne doit fonctionner qu'en une seule instance.
- Signature numérique de l'EXE, système de mise à jour automatique et installateur MSI.

## 4. Utilisateurs et scénarios

**Utilisateur principal :** utilisateur Windows avancé souhaitant éviter des lancements multiples involontaires de certains logiciels.

Scénarios typiques :

1. L'utilisateur ajoute un exécutable précis à la liste de protection.
2. Il observe les détections en mode aperçu.
3. Il utilise l'explorateur de processus pour repérer et protéger un programme déjà lancé.
4. Il active le mode global uniquement après avoir configuré les exclusions nécessaires.
5. Il consulte ou exporte le journal pour comprendre les événements.
6. Il réduit l'application dans la zone de notification et accède aux actions depuis son menu contextuel.
7. Il sauvegarde sa configuration ou la restaure sur la même installation.

## 5. Exigences fonctionnelles

| ID | Exigence | Priorité | État dans la version 2.0.4 |
|---|---|---:|---|
| EF-01 | Lancer l'application en STA et demander l'élévation administrateur lorsque nécessaire. | Haute | Implémenté |
| EF-02 | Afficher un tableau de bord avec règles actives, processus, doublons détectés et nombre d'analyses. | Haute | Implémenté |
| EF-03 | Analyser périodiquement les processus accessibles. | Haute | Implémenté ; intervalle 2–30 s |
| EF-04 | Permettre une analyse manuelle et la mise en pause/reprise. | Haute | Implémenté ; l'invalidation pause/reprise empêche l'application d'un résultat automatique devenu obsolète ; analyse manuelle distincte |
| EF-05 | Gérer des règles individuelles par chemin complet d'exécutable, activables/désactivables/supprimables. | Haute | Implémenté |
| EF-06 | Proposer un mode global facultatif indépendant des règles individuelles. | Haute | Implémenté |
| EF-07 | Regrouper les instances par chemin complet, avec comparaison insensible à la casse. | Haute | Implémenté |
| EF-08 | Choisir l'instance conservée, par défaut la plus ancienne lorsque l'option correspondante est active. | Haute | Implémenté |
| EF-09 | Fournir un mode aperçu sans fermeture automatique par défaut. | Critique | Implémenté ; valeur initiale prudente |
| EF-10 | N'autoriser la fermeture automatique qu'après activation explicite et confirmation configurable. | Critique | Implémenté |
| EF-11 | Vérifier à nouveau le PID, le chemin du processus et l'heure de démarrage avant fermeture ; refuser la fermeture si une donnée d'identité est inaccessible ou incohérente. | Critique | Implémenté en 2.0.3 ; tests automatisés ajoutés |
| EF-12 | Protéger obligatoirement les processus Windows critiques, le PID et l'EXE de l'application, ainsi que tout exécutable situé sous le dossier Windows. | Critique | Protections permanentes ; racine Windows calculée à partir du parent de `[System.Environment]::SystemDirectory` validé, sans dépendance à `WINDIR` ; contrôle du drapeau critique natif Windows via IsProcessCritical et refus en cas d'échec de la requête ; image EXE compilée obligatoire quand nécessaire |
| EF-13 | Gérer les exclusions du dossier Windows, de WindowsApps, une liste intégrée et les exclusions personnalisées pour le mode global. | Haute | Implémenté |
| EF-14 | Afficher un explorateur avec nom, PID, chemin et nombre d'instances ; filtrer les résultats. | Haute | Implémenté |
| EF-15 | Permettre d'ajouter un processus sélectionné aux règles, d'ouvrir son emplacement et de copier son chemin. | Moyenne | Implémenté |
| EF-16 | Afficher une icône de notification et un menu contextuel avec actions principales. | Haute | Implémenté ; validation Windows à compléter |
| EF-17 | Ne jamais fermer un processus dont l'exécutable est sous le dossier Windows, le PID de l'application ou une autre instance de son EXE compilé. | Critique | Implémenté en 2.0.4 ; drapeau critique Windows interrogé avant Kill() ; tests de décision ajoutés |
| EF-18 | Envoyer les actions du menu natif vers le dispatcher WPF sans bloquer le callback de l'icône. | Haute | Implémenté dans le correctif 2.0.2 ; test terrain requis |
| EF-19 | Afficher des notifications et sons configurables avec limitation des répétitions. | Moyenne | Implémenté |
| EF-20 | Journaliser les événements et conserver un historique borné. | Haute | Implémenté ; 500 entrées par défaut |
| EF-21 | Écrire le journal sur disque et limiter sa taille par rotation. | Moyenne | Implémenté ; rotation au-delà de 5 Mo |
| EF-22 | Filtrer et exporter le journal en TXT ou CSV. | Moyenne | Implémenté |
| EF-23 | Enregistrer la configuration localement au format JSON. | Haute | Implémenté |
| EF-24 | Sauvegarder et restaurer la configuration avec confirmation avant remplacement. | Haute | Implémenté |
| EF-25 | Proposer un démarrage avec Windows via une tâche planifiée. | Moyenne | Implémenté ; droits élevés |
| EF-26 | Installer l'application dans le profil utilisateur et créer un raccourci du menu Démarrer. | Moyenne | Implémenté |
| EF-27 | Désinstaller l'application sans supprimer les données utilisateur. | Moyenne | Implémenté |
| EF-28 | Fournir un script facultatif de génération EXE via PS2EXE. | Basse | Implémenté ; build à valider sur Windows |
| EF-29 | Permettre de configurer séparément la restauration de la fenêtre au clic gauche simple et au double-clic gauche de l'icône, avec persistance des deux préférences ; différer le clic simple pendant le délai système pour reconnaître un double-clic et ignorer la restauration sur clic droit. | Moyenne | Implémenté en 2.0.4 ; validation Windows à compléter |

## 6. Règles de gestion

1. L'identité logique d'un programme surveillé est son chemin complet d'exécutable, et non son seul nom de processus.
2. Une règle individuelle est appliquée indépendamment du mode global.
3. Les exclusions configurées dans la section globale filtrent le mode global ; elles ne remplacent pas la gestion des règles individuelles.
4. En mode aperçu, les instances supplémentaires sont journalisées et peuvent déclencher une notification, mais ne sont pas fermées.
5. En mode fermeture automatique, l'application conserve un processus et traite les autres comme instances supplémentaires.
6. Lorsque l'option est active, l'instance la plus ancienne est privilégiée.
7. Avant de fermer un processus, l'application vérifie le PID, le chemin complet et l'heure de démarrage capturée par l'inventaire. Toute donnée absente, modifiée ou inaccessible entraîne un refus.
8. Les processus que Windows marque comme critiques (via IsProcessCritical), les noms de processus critiques connus, le PID de MultiInstance Guard, son EXE compilé et tous les exécutables situés sous le dossier Windows sont protégés indépendamment de la configuration utilisateur. Toute erreur d'interrogation du drapeau critique entraîne un refus de fermeture. Si le binaire de l'application ne peut pas être identifié en mode compilé, aucune fermeture automatique n'est autorisée.
9. Le démarrage Windows est enregistré dans le Planificateur de tâches avec le niveau d'exécution le plus élevé.
10. La désinstallation préserve `%APPDATA%\MultiInstanceGuard`.

## 7. Paramètres initiaux

| Paramètre | Valeur initiale |
|---|---|
| Mode global | Désactivé |
| Fermeture automatique | Désactivée |
| Surveillance en pause | Non |
| Intervalle d'analyse | 3 secondes |
| Délai anti-notification | 60 secondes |
| Nombre maximal d'entrées en mémoire | 500 |
| Réduction dans la zone de notification | Activée |
| Notifications | Activées |
| Sons | Activés |
| Protection des processus critiques | Permanente et non désactivable |
| Exclusion du dossier Windows en mode global | Activée |
| Exclusion de WindowsApps en mode global | Activée |
| Exclusions intégrées | Activées |
| Conservation de l'instance la plus ancienne | Activée |
| Journal sur disque | Activé |

Les paramètres utilisateur peuvent être modifiés dans l'interface et sont persistés dans le fichier de configuration. Les barrières de protection obligatoires (processus critiques, hôtes PowerShell, dossier Windows et image de l'application) ne peuvent être désactivées ni par l'interface ni par une ancienne configuration.

## 8. Exigences non fonctionnelles

### Compatibilité

- Systèmes cibles : Windows 10 et Windows 11.
- Environnement d'exécution : Windows PowerShell 5.1 en mode STA.
- Interface : WPF / .NET Framework Windows.
- Privilèges administrateur nécessaires pour certains accès aux processus et pour agir sur des processus élevés.

### Ergonomie

- Interface en français, organisée en espaces distincts.
- Recherche dans les règles, processus et journaux.
- Dans l'explorateur de processus, conserver la sélection après actualisation uniquement si le PID, le chemin complet et l'heure de démarrage vérifiable correspondent encore ; une identité incomplète efface la sélection.
- Désactiver les actions contextuelles qui dépendent d'une sélection tant qu'aucune ligne valide n'est choisie ; indiquer lorsqu'un processus est déjà protégé.
- Virtualiser les tableaux/listes et recycler les conteneurs afin de limiter le travail de rendu.
- Fournir des noms accessibles, des états de focus clavier visibles et des messages explicites lorsque les listes sont vides ou qu'une recherche ne trouve aucun résultat.
- Afficher un retour de progression pendant l'inventaire asynchrone des processus.
- Actions importantes disponibles depuis le menu de notification.
- Les actions susceptibles d'arrêter un processus doivent rester visibles et compréhensibles.

### Sécurité

- Mode aperçu initial.
- Fermeture automatique opt-in.
- Confirmation d'activation configurable.
- Vérification du processus juste avant fermeture.
- Exclusions configurables et protections obligatoires, non désactivables, du PID applicatif, de son EXE compilé, des noms de processus critiques (dont `powershell.exe` et `pwsh.exe`) et des chemins sous Windows.
- Toute identité incomplète ou divergente (PID, chemin ou heure de démarrage) entraîne un refus de fermeture ; en mode compilé, un chemin d'image applicative inconnu bloque également la fermeture.
- Données conservées localement.

### Performance et robustesse

- Analyse initiale au démarrage si l'option est active, puis selon l'intervalle configuré.
- Historique mémoire limité.
- Journal sur disque soumis à rotation.
- Configuration écrite via un fichier temporaire avant remplacement et sauvegarde précédente.
- L'inventaire des processus (énumération, lecture du chemin et de l'heure de démarrage) est déplacé dans un runspace PowerShell distinct ; le worker retourne uniquement des métadonnées et libère ses objets `Process`.
- Le regroupement, l'évaluation des règles, les décisions de protection, les vérifications d'identité avant fermeture et les mises à jour WPF restent sur le thread UI / dispatcher.
- Le chemin asynchrone capture une génération de surveillance au démarrage ; toute transition pause/reprise invalide un résultat automatique en cours, même si la surveillance a repris avant sa finalisation. L'analyse manuelle reste explicite. La validation fonctionnelle Windows PowerShell 5.1 reste requise pour la réactivité UI, l'absence de chevauchement, les processus qui disparaissent et la fermeture pendant un scan.

## 9. Données locales et fichiers

| Donnée | Emplacement |
|---|---|
| Configuration principale | `%APPDATA%\MultiInstanceGuard\config.json` |
| Sauvegarde précédente | `%APPDATA%\MultiInstanceGuard\config.backup.json` |
| Journal d'activité | `%APPDATA%\MultiInstanceGuard\activity.log` |
| Application installée | `%LOCALAPPDATA%\Programs\MultiInstanceGuard` |
| Raccourci | Menu Démarrer de l'utilisateur, dossier `MultiInstance Guard` |
| Démarrage automatique | Tâche planifiée `MultiInstanceGuard` |

## 10. Architecture technique

- **Script principal :** `MultiInstanceGuard.ps1`.
- **UI :** fenêtre WPF construite depuis du XAML embarqué dans le script.
- **Zone de notification :** `System.Windows.Forms.NotifyIcon` et menu `ContextMenuStrip`.
- **Surveillance :** API .NET `System.Diagnostics.Process`.
- **Persistance :** JSON pour la configuration, fichier texte pour le journal.
- **Installation :** scripts PowerShell ; aucun lanceur BAT n'est fourni, et les raccourcis installés pointent vers l'interpréteur système absolu.
- **Compilation facultative :** module communautaire PS2EXE.

Le menu natif de la zone de notification reçoit des callbacks WinForms ; le correctif 2.0.2 route les actions vers le dispatcher WPF à l'aide d'une file d'actions. La fenêtre principale est non modale et la boucle de messages WPF est gérée explicitement.

## 11. Installation, mise à jour et désinstallation

- **Lancement portable :** `MultiInstanceGuard.ps1` depuis une console Windows PowerShell 5.1 ouverte depuis le menu Démarrer ; aucun wrapper BAT n'est distribué.
- **Installation utilisateur :** `Install-MultiInstanceGuard.ps1` depuis une console Windows PowerShell 5.1 non élevée.
- **Désinstallation :** raccourci Start Menu ou `Uninstall-MultiInstanceGuard.ps1` depuis une console Windows PowerShell 5.1.
- **Build EXE :** `Build-EXE.ps1` (nécessite l'accès à PowerShell Gallery si PS2EXE n'est pas déjà installé).
- Une mise à jour manuelle doit fermer l'application avant de remplacer les fichiers.
- La désinstallation doit préserver le dossier de données utilisateur.

## 12. Plan de tests et critères d'acceptation

Les essais ci-dessous sont requis sur un poste Windows 10/11 de test. Pour les essais destructifs, utiliser uniquement un petit exécutable de test sans données importantes, jamais un processus système ou une application critique.

| ID | Essai | Critère d'acceptation | État actuel |
|---|---|---|---|
| T-01 | Depuis Windows PowerShell 5.1 ouvert depuis le menu Démarrer, exécuter `MultiInstanceGuard.ps1`. | L'application démarre en STA et affiche elle-même la demande UAC. | À exécuter sur Windows |
| T-02 | Ouvrir les quatre espaces de l'interface. | Chaque espace et chaque contrôle répond correctement. | Vérification statique partielle |
| T-03 | Ajouter une règle EXE. | La règle apparaît, peut être activée/désactivée et supprimée. | À exécuter sur Windows |
| T-04 | Lancer deux copies d'un EXE de test en mode aperçu. | Une détection apparaît ; aucun processus n'est fermé. | À exécuter sur Windows |
| T-05 | Configurer une exclusion du mode global. | L'exécutable exclu n'est pas traité par le mode global. | À exécuter sur Windows |
| T-06 | Tester l'explorateur de processus et sa recherche. | Nom, PID, nombre d'instances et chemin sont cohérents ; la sélection n'est conservée que si PID + chemin + heure de démarrage correspondent et elle est effacée si l'identité est incomplète, si le processus a quitté la liste ou si le filtre l'exclut. Les actions contextuelles restent désactivées sans sélection valide et signalent un processus déjà protégé. | Contrôles statiques ajoutés ; comportement réel à exécuter sur Windows |
| T-07 | Réduire puis utiliser l'icône avec un clic gauche simple, un double-clic gauche et un clic droit. | Le clic simple attend le délai système ; un double-clic reconnu annule l'action simple en attente et applique uniquement sa préférence ; le clic droit affiche le menu sans restaurer. Le timer en attente est arrêté sur les trois chemins de sortie réels. | Décision pure et garde statique d'arrêt couvertes ; validation NotifyIcon réelle à exécuter sur Windows |
| T-08 | Mettre en pause puis reprendre. | Aucune analyse périodique durant la pause ; reprise normale ensuite. | À exécuter sur Windows |
| T-16 | Mettre en pause puis reprendre avant la fin d'un scan automatique déjà lancé ; demander aussi une analyse manuelle pendant la pause depuis l'interface et le menu de notification. | Le résultat automatique antérieur est invalidé ; un scan manuel reste autorisé sans lever la pause ni réactiver les scans périodiques. | Tests de décision et garde statique ajoutés ; scénario WPF réel à exécuter sur Windows |
| T-09 | Exporter le journal TXT et CSV. | Les fichiers exportés sont lisibles et contiennent les événements affichés. | À exécuter sur Windows |
| T-10 | Sauvegarder puis restaurer la configuration. | Les règles et paramètres sont restaurés après confirmation ; l'intervalle de surveillance, les cases du menu natif et la tâche de démarrage Windows reflètent la configuration importée. | Garde statique ajouté ; scénario fonctionnel complet à exécuter sur Windows |
| T-11 | Activer puis désactiver le démarrage Windows. | La tâche planifiée est créée puis supprimée. | À exécuter sur Windows |
| T-12 | Fermer depuis le menu de notification. | Le processus applicatif et l'icône sont correctement libérés. | À exécuter sur Windows |
| T-13 | Générer l'EXE avec PS2EXE. | L'EXE se lance, conserve l'icône et demande l'UAC comme prévu. | À exécuter sur Windows |
| T-14 | Tester l'identité de processus avec chemin ou heure de démarrage indisponible, ou une heure différente, ainsi que la limite du préfixe du dossier Windows. | La vérification refuse l'identité ; `Windows.old` n'est pas assimilé à `Windows`. | 28 cas unitaires (9 identité, 19 politique) ajoutés ; CI Windows à confirmer sur cette PR |
| T-15 | Vérifier les barrières de fermeture sur processus critiques, chemins sous Windows, PID et EXE de l'application. | La décision de sécurité refuse toutes les cibles protégées. | Cas unitaires ajoutés ; essais réels contrôlés à exécuter sur Windows |
| T-17 | Simuler un build EXE lorsque le chemin de l'image applicative ne peut pas être lu. | Toute fermeture automatique est refusée ; le mode aperçu reste sans effet destructif. | Décision pure testée ; scénario PS2EXE réel à exécuter sur Windows |
| T-18 | Vérifier la sélection et la persistance du keeper entre deux scans et entre les parcours global et individuel, puis revalider le keeper vivant avant fermeture. | Le keeper n'est conservé que si PID et heure de démarrage concordent. Un handle natif distinct, ouvert avec les droits de lecture d'identité et `SYNCHRONIZE`, vérifie PID, chemin et heure de création ; `WaitForSingleObject` contrôle le même handle avant chaque fermeture. Si ce handle signale la sortie du keeper ou si son état est incertain, aucun doublon du groupe n'est fermé, même si le PID est ensuite réutilisé. Les deux parcours partagent le même keeper lorsqu'ils couvrent le même exécutable. | 7 cas synthétiques de sélection, 4 cas d'identité du keeper et garde statique des deux chemins de fermeture ; l'essai réel du cycle de vie du processus reste à exécuter sur Windows |

### Contrôles statiques déjà réalisés

Le rapport de validation associé à la version 2.0.2 indique : XML WPF valide ; 66 noms `x:Name` uniques ; 64 références distinctes `Get-Control` présentes ; délimiteurs PowerShell équilibrés ; actions du menu de notification routées via `Queue-UiAction` ; absence des apostrophes/guillemets typographiques problématiques ; encodage UTF-8 avec BOM ; archive ZIP intègre.

Ces contrôles ne remplacent pas un parse du script par Windows PowerShell 5.1 ni les essais d'exécution sur Windows. Aucun test runtime WPF / shell ni build EXE n'est déclaré comme exécuté dans l'environnement de préparation.

## 13. Risques et mesures de maîtrise

| Risque | Impact potentiel | Mesure prévue ou existante |
|---|---|---|
| Faux positif en mode global | Fermeture d'une instance légitime si la fermeture automatique est activée. | Mode aperçu par défaut, exclusions et confirmation d'activation. |
| Processus non accessible | Processus absent du relevé ou informations incomplètes. | Élévation administrateur ; gestion des erreurs d'accès. |
| PID réutilisé ou identité inaccessible | Mauvais processus ciblé lors d'une fermeture. | Revalidation du PID, du chemin et de l'heure de démarrage ; échec fermé si une donnée manque. |
| Processus Windows ou image de l'application | Fermeture d'un composant système ou de MultiInstance Guard. | Liste critique non désactivable, blocage du dossier Windows et protection du PID et de l'image EXE de l'application. |
| Blocage ou retard de l'interface | Réactivité réduite pendant une analyse. | Inventaire exécuté dans un runspace séparé ; validation fonctionnelle Windows de la réactivité et de l'arrêt du worker encore requise. |
| Interaction tray WPF/WinForms | Menu qui ne répond plus après réduction. | Dispatcher dédié et fenêtre WPF non modale en 2.0.2 ; test Windows indispensable. |
| Configuration invalide | Paramètres non chargés. | Copie de la configuration corrompue pour diagnostic et sauvegarde précédente. |

## 14. Évolutions recommandées

Ces pistes ne sont pas annoncées comme déjà implémentées :

1. Valider et mesurer l'inventaire asynchrone sur Windows ; exécuter le cycle pause→reprise pendant scan, la charge, l'annulation à la fermeture et les cas de processus qui disparaissent pendant l'inventaire.
2. Ajouter un mode simulation détaillé montrant explicitement quel processus serait conservé ou fermé.
3. Ajouter une page de diagnostic et un bouton de collecte d'un rapport anonymisable.
4. Étendre les tests automatisés PowerShell et la CI Windows avec des scénarios de régression supplémentaires, notamment les événements de la zone de notification et les cycles de pause/arrêt.
5. Ajouter des scénarios de tests dédiés pour l'icône de notification et les transitions réduire/restaurer/quitter.
6. Ajouter une signature de code et un processus de publication versionné pour l'EXE.
7. Étudier une installation MSIX/MSI et un mécanisme de mise à jour avec consentement.

## 15. Livrables du projet

- `MultiInstanceGuard.ps1` : application principale.
- `Install-MultiInstanceGuard.ps1` : installation utilisateur.
- `Uninstall-MultiInstanceGuard.ps1` : désinstallation.
- `Build-EXE.ps1` : génération facultative d'un EXE.
- `MultiInstanceGuard.ico` : icône de l'application.
- `README.md` : documentation GitHub et guide utilisateur.
- `VALIDATION.txt` : relevé des contrôles statiques de la version packagée.

## 16. Décisions restant à prendre avant publication publique

- Vérifier que les droits nécessaires sont détenus pour tous les éléments distribués (notamment l'icône et les ressources) sous la licence MIT déjà présente dans `LICENSE`.
- Définir les versions exactes de Windows prises en charge après essais.
- Exécuter et consigner le plan de tests Windows, en particulier le menu de notification et les scénarios de fermeture.
- Décider si le dépôt accepte les contributions et définir les règles de revue.
- Ajouter des captures d'écran prises sur la version réellement publiée.
