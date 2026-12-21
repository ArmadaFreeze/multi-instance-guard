# Changelog

## 2.0.3 — en préparation (21 décembre 2026)

Cette version de maintenance n'est pas déclarée stable ni publiée. Les scénarios WPF, zone de notification, fermeture de processus, installation et génération EXE restent à valider sur un poste Windows 10/11 interactif.

### Sécurité
- Vérifie l'identité d'un processus à partir du chemin et de l'heure de démarrage capturés, puis relus immédiatement avant toute fermeture.
- Refuse la fermeture lorsque le chemin ou l'heure de démarrage ne peuvent pas être vérifiés ou ne correspondent plus.
- Protège le PID courant et le chemin de l'exécutable MultiInstance Guard compilé.
- Rend permanente la deny-list des processus Windows critiques connus : aucune option utilisateur ni ancienne configuration ne peut la désactiver.
- Ignore l'ancien champ de configuration `ProtectCriticalProcesses`, y compris lorsqu'il est défini à `false`.

### Tests et validation
- Ajoute des tests PowerShell 5.1 non destructifs pour les décisions d'identité des processus et la deny-list critique.
- La CI statique et ces tests de décision ne remplacent pas les essais WPF / WinForms, NotifyIcon, UAC, surveillance réelle, installation et compilation PS2EXE sur Windows.
