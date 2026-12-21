# Tests et validation

## Vérifications automatisées

Le workflow **Windows PowerShell validation** exécute
`tests/Invoke-StaticValidation.ps1` sur un runner Windows avec Windows PowerShell 5.1.

Le script vérifie :

- le parsing PowerShell de tous les fichiers `.ps1` du dépôt ;
- la validité XML du XAML WPF embarqué dans `MultiInstanceGuard.ps1` ;
- l'unicité des noms `x:Name` et la résolution de toutes les références littérales `Get-Control` ;
- le caractère obligatoire de la protection des processus critiques ;
- le refus de fermeture lorsque le PID, le chemin ou l'heure de démarrage ne permettent pas de confirmer l'identité du processus ;
- le refus de fermer le processus de l'application, les noms de processus critiques recensés et les exécutables situés sous le dossier Windows.

Exécution locale, depuis la racine du dépôt :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-StaticValidation.ps1
```

Ces contrôles de source et les tests isolés de la fonction de décision ne lancent pas l'interface WPF et ne terminent aucun processus. Ils ne constituent donc pas une validation fonctionnelle de l'application.

## Essais manuels indispensables sur Windows 10/11

Les essais suivants restent à réaliser sur une machine Windows de test, en utilisant uniquement des exécutables de test contrôlés :

1. Démarrer l'application depuis le lanceur BAT et vérifier la demande UAC.
2. Réduire puis restaurer la fenêtre plusieurs fois ; tester le clic gauche et le menu contextuel de l'icône.
3. Depuis le menu de notification, tester Ouvrir, Analyser maintenant, Pause, Reprendre et Quitter.
4. Vérifier la réactivité du menu pendant une analyse et après plusieurs cycles réduire/restaurer.
5. Créer une règle de surveillance pour un exécutable de test et confirmer le mode aperçu.
6. Tester la pause, la reprise, les exclusions, la sauvegarde/restauration et l'export du journal.
7. Vérifier qu'une fermeture automatique de test ne se produit que lorsque le chemin et l'heure de démarrage du PID sont lisibles et correspondent toujours à la détection initiale.
8. Confirmer que l'application, les exécutables sous le dossier Windows et les processus critiques recensés ne sont jamais fermés.
9. Vérifier la libération de l'icône de notification après une fermeture propre.
10. Tester l'installateur, le désinstallateur et le script de génération EXE dans un environnement Windows propre.

Ne pas tester la fermeture automatique sur des processus Windows réels, des applications critiques ou des programmes contenant des données non sauvegardées. Une réussite de la CI statique ne prouve ni le fonctionnement du shell Windows, ni la réactivité réelle de WPF, ni la réussite de la compilation EXE.
