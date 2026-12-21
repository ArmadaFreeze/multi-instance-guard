# Validation et tests

## Validation statique automatisée

Le workflow **Windows PowerShell validation** s'exécute sur les Pull Requests ciblant `main`, sur les pushes vers `main` et manuellement depuis l'onglet Actions.

Il s'exécute sur un runner Windows avec **Windows PowerShell 5.1** et, sans installer de module tiers :

1. Parse tous les fichiers `.ps1` du dépôt à l'aide de `System.Management.Automation.Language.Parser`.
2. Extrait le XAML embarqué dans `MultiInstanceGuard.ps1` et vérifie qu'il est XML valide.
3. Vérifie l'unicité des attributs `x:Name`.
4. Vérifie que chaque référence littérale `Get-Control 'Nom'` correspond à un contrôle nommé dans le XAML.

Pour exécuter les mêmes contrôles localement depuis la racine du dépôt, dans Windows PowerShell 5.1 :

```powershell
.\tests\Validate-Project.ps1
```

Le script retourne un code de sortie non nul en cas d'erreur afin que la CI échoue réellement.

## Ce que la CI ne valide pas

Ces contrôles sont statiques. Un résultat vert ne signifie pas que l'application a été lancée ni que ses interactions Windows fonctionnent. En particulier, le workflow ne teste pas :

- le chargement effectif de WPF ou le comportement du dispatcher ;
- l'icône `NotifyIcon`, ses clics, son menu et les cycles réduire/restaurer/quitter ;
- les demandes UAC ou le lancement depuis le fichier BAT et l'EXE ;
- la détection réelle des processus, les accès refusés ou les transitions d'état ;
- la fermeture d'un processus de test, l'installation ou la désinstallation ;
- les performances, les fuites de ressources ou la stabilité sur longue durée.

Ne présentez jamais la validation statique comme un test fonctionnel.

## Tests fonctionnels requis sur Windows 10/11

Utiliser une machine de test et des exécutables contrôlés. Ne pas effectuer de tests destructifs sur des processus Windows ou des applications importantes.

| Domaine | Scénarios à vérifier |
|---|---|
| Démarrage | Lancement portable, UAC, démarrage avec Windows et lancement minimisé. |
| Interface | Ouverture de chaque onglet, redimensionnement, recherche, ajout/suppression de règles et exclusions. |
| Zone de notification | Réduire, clic gauche/droit, ouvrir, analyser, pause, reprise, restaurer, quitter et répéter ces cycles. Vérifier la réactivité du menu pendant une analyse. |
| Surveillance | Plusieurs instances d'un EXE de test, règles individuelles, mode global, exclusions et pause/reprise. |
| Sécurité | Mode aperçu sans fermeture, confirmation explicite, identité du processus revalidée, processus qui disparaît et accès refusé. |
| Données | Persistance, sauvegarde, restauration, configuration invalide et conservation des données après désinstallation. |
| Journal | Détections, erreurs, export TXT/CSV, limite mémoire et rotation du fichier. |
| Distribution | Build PS2EXE, lancement du binaire généré, installation, mise à jour et désinstallation. |

Consigner pour chaque essai : système et version Windows, version PowerShell, étapes, résultat attendu, résultat observé, statut (réussi/échoué/non exécuté/bloqué) et les limites de l'environnement. Les scénarios WPF, WinForms, shell et UAC doivent être exécutés sur un vrai poste Windows interactif.
