# Murmur — le projet expliqué

*Dernière mise à jour : 28 décembre 2026*

## En une phrase

Murmur est une application de dictée vocale pour Mac : on parle, et le texte propre s'écrit tout seul
là où se trouve le curseur, dans n'importe quelle application. Tout se passe **sur le Mac, sans internet
et sans abonnement**.

## Pourquoi ce projet

- **Gagner du temps** : on parle plus vite qu'on ne tape. Comptes rendus de réunion,
  mails aux locataires, notes, messages… on dicte au lieu d'écrire.
- **Un texte propre directement** : une dictée brute est pleine de « euh », de répétitions et de
  corrections (« mardi, non attends, mercredi »). Murmur nettoie tout ça avant de coller le texte.
- **Confidentialité** : la voix et les textes ne quittent jamais l'ordinateur. Rien n'est envoyé
  à un service en ligne, ce qui compte pour des informations sur des locataires ou des personnes.
- **Gratuit** : c'est l'équivalent d'applications payantes comme Superwhisper, sans abonnement.

## Comment ça marche

1. On **maintient ⌥ Option + Espace** (dans n'importe quelle app) et on parle.
2. On **relâche** : Murmur transcrit la voix avec **Whisper**, un modèle de reconnaissance vocale
   installé sur le Mac (téléchargé une seule fois, environ 1,6 Go).
3. Si le **nettoyage** est activé (il l'est d'office si le Mac a Apple Intelligence), le texte passe par une IA locale (Apple Intelligence, ou Ollama)
   qui enlève les hésitations, corrige la ponctuation et applique les auto-corrections.
4. Le texte final est **collé automatiquement** à l'endroit du curseur. Le presse-papiers est remis
   comme avant.

Une petite pastille noire en bas de l'écran montre l'onde de la voix et la durée, puis
« Transcription… » et « Nettoyage… ». Si l'onde reste plate, le micro n'entend rien. Une icône d'onde sonore dans la barre des menus donne accès aux réglages et à
l'historique.

## Ce que l'app sait faire

- Tout est **en français** : menu, réglages, messages.
- Un **guide au premier lancement** : micro, accessibilité, téléchargement du modèle avec sa
  progression, puis une zone pour essayer. On le retrouve dans le menu, « Guide de démarrage… ».
- Raccourci au choix (⌥ Espace par défaut), en mode « maintenir pour parler » ou « appuyer pour
  démarrer / appuyer pour arrêter ».
- Choix du modèle (rapide, équilibré ou meilleure qualité) et de la langue (français, anglais,
  détection automatique…).
- Styles de nettoyage : Propre, Soigné, E-mail, Notes à puces, ou consigne personnalisée.
- **Vocabulaire** : une liste de noms et de mots à bien orthographier (ex. Merhawi, Annecy).
- Historique des 100 dernières dictées (version brute et nettoyée), gardé sur le Mac.
- Si le nettoyage échoue, le texte brut est collé quand même : on ne perd jamais une dictée.

## Où se trouvent les choses

| Quoi | Où |
|---|---|
| Code de l'app | Dépôt GitHub `Sainlux/automatisation-colocation`, branche `claude/ecstatic-rubin-ryh81z`, dossier `mac-dictation/` |
| App prête à installer | GitHub › onglet **Actions** › dernière exécution « Build Murmur (Mac app) » › **Artifacts** › `Murmur-mac-app` (gardé 90 jours) |
| Aperçu interactif (maquette, voix simulée) | https://claude.ai/artifact/1aXVKhv1Zf2CiHk56nVbVH |
| Guide technique (en anglais) | `mac-dictation/README.md` |

À chaque modification du code, GitHub reconstruit automatiquement une nouvelle version de l'app.

## Installer l'app

1. Télécharger `Murmur-mac-app` (voir tableau ci-dessus), dézipper jusqu'à obtenir **Murmur.app**,
   la glisser dans **Applications**.
2. L'app n'est pas signée par Apple : la première fois, ouvrir **Terminal** et coller
   `xattr -cr /Applications/Murmur.app && open /Applications/Murmur.app`
3. Suivre la fenêtre de bienvenue : autoriser le **micro**, puis l'**Accessibilité** (pour que l'app
   puisse coller le texte), et attendre la fin du téléchargement du modèle.
4. Essayer dans cette même fenêtre avec ⌥ Espace, puis dicter dans n'importe quelle app.

## Où en est le projet

Vérifié automatiquement sur un Mac de GitHub, à chaque modification :

- ✅ L'app se construit, se lance et charge son modèle vocal.
- ✅ Une phrase en français (voix de synthèse) est transcrite correctement, même **sans internet**.
- ✅ Chaque écran est dessiné en image (fichier `Murmur-ecrans`, à côté de l'app).

Pas encore testé, seul un vrai Mac le permet :

- ⏳ Le micro, le raccourci, le collage dans les autres apps et le nettoyage.

## Prochaines étapes possibles

- Premier essai sur le Mac et correction de ce qui ne marche pas.
- Échap pour annuler une dictée en cours.
- Des « modes » par application (ex. style E-mail automatique dans Mail).
- Signature et notarisation Apple, pour éviter la commande Terminal à l'installation
  (nécessite un compte développeur Apple, 99 $/an).
