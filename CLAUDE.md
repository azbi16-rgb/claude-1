# Consignes pour Claude Code

Dépôt de documentation et d'outillage pour installer une **IA locale** (Ollama +
Qwen3) sur un PC Windows — un Dell G5 5590 : i7-9750H, 16 Go de RAM, GPU NVIDIA
de 4 ou 6 Go de VRAM — et d'une **station de trading manuelle** (`trading/`)
qui s'appuie sur cette IA.

La langue du dépôt est le **français**, y compris les messages de commit.

## Structure

| Chemin | Rôle |
| --- | --- |
| `README.md` | Point d'entrée, démarrage rapide |
| `INSTALL-IA-LOCALE.md` | Guide détaillé |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe des scripts + logique de choix |
| `trading/` | Station de trading : serveur FastAPI + interface web, voir `trading/README.md` |
| `trading/lancer.ps1` | Lanceur Windows de la station (venv, dépendances, serveur local) |
| `trading/tests/` | Tests pytest de la station, sans réseau |

## Commandes

```bash
npm run lint    # linter Markdown (markdownlint-cli2)
npm test        # tests PowerShell
npm run test:trading   # tests pytest de la station de trading
```

`npm run test:trading` utilise l'environnement virtuel `trading/.venv`, créé
par le hook `SessionStart` (chemin Linux : sous Windows, suivre
`trading/README.md`).

Les tests PowerShell tournent sous **PowerShell 7 pour Linux**, installé par le hook
`SessionStart`. Ils ne dépendent d'aucun module externe : ni Pester, ni
PSScriptAnalyzer, car PSGallery est bloqué par la politique réseau. Le parseur
intégré à PowerShell suffit à valider la syntaxe.

## Règles à respecter

**Ne jamais dupliquer la règle VRAM → modèle.** Elle vit dans
`scripts/lib/Select-LocalModel.ps1` et nulle part ailleurs. Le script
d'installation la charge par `dot-sourcing`, les tests la vérifient cas par cas.
Un test échoue explicitement si le script cesse d'appeler `Select-LocalModel`.

**Le script d'installation ne doit rien détruire.** Pas de `Remove-Item`, pas de
suppression de fichier, pas de modification de configuration système autre que
la variable `OLLAMA_CONTEXT_LENGTH`. Un test vérifie ce point.

**Toute étape doit être vérifiable.** Le script s'arrête à la première erreur
plutôt que de la contourner, et se termine par un `ollama ps` qui prouve que le
modèle tourne bien sur le GPU. C'est le cœur de l'outil : un modèle qui déborde
de la VRAM voit sa vitesse divisée par trois ou quatre **sans aucun message
d'erreur**.

**Les seuils de VRAM se justifient par le calcul.** Ils ne sont pas arbitraires :
poids du modèle + cache KV + ~500 Mo réservés par le système. Modifier un seuil
implique de mettre à jour le commentaire qui l'explique et les cas de test
correspondants.

**La station de trading reste manuelle : jamais de robot.** Aucun ordre ne
part sans un clic de l'utilisateur validé dans la boîte de confirmation ; les
ordres réels exigent en plus le mot `CONFIRMER`. Pas de tâche de fond côté
serveur, pas de stop exécuté automatiquement : un stop atteint est *signalé*,
pas exécuté. `trading/tests/test_garde_fous.py` vérifie ces points dans le code
source ; ne pas l'affaiblir pour faire passer une fonctionnalité.

**Le serveur de trading n'écoute que sur `127.0.0.1`.** Les clés d'API ne se
lisent que dans les variables d'environnement, jamais dans un fichier.

## Pièges connus

- **PSGallery et huggingface.co sont bloqués** par la politique réseau du
  conteneur. npm, PyPI et `packages.microsoft.com` passent. Inutile de tenter
  d'installer PSScriptAnalyzer ou de télécharger des poids de modèle ici.
- **Yahoo Finance, Binance et cdn.jsdelivr.net sont bloqués** aussi : tester la
  station avec le marché `demo`, qui génère des cours hors ligne. La
  bibliothèque de graphiques est embarquée dans `trading/app/static/vendor/`
  pour cette raison (et pour ne dépendre d'aucun CDN sur le PC).
- **Les scripts `.ps1` visent Windows** mais doivent rester analysables sous
  Linux : privilégier `Join-Path` aux séparateurs `\` en dur.
- **Pas d'accents dans les fichiers `.ps1`** : ils sont exécutés par
  `powershell.exe` 5.1 sous Windows, dont l'encodage par défaut n'est pas UTF-8.
  Les accents sont en revanche bienvenus dans les fichiers Markdown.
