# claude-1

Notes et outils d'installation d'une **IA locale** sur PC Windows
(Dell G5 5590 — i7-9750H, 16 Go de RAM, GPU NVIDIA).

## Contenu

| Fichier | Rôle |
| --- | --- |
| [`INSTALL-IA-LOCALE.md`](INSTALL-IA-LOCALE.md) | Guide complet : choix du modèle selon la VRAM, installation d'Ollama, interfaces graphiques, Git/GitHub, dépannage |
| [`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1) | Script PowerShell qui fait tout automatiquement |
| [`mcp-deriv/`](mcp-deriv/README.md) | Serveur MCP donnant accès à l'API Deriv : cotations, historique, compte |

## Démarrage rapide

Sur le PC Windows, dans PowerShell 64 bits :

```powershell
git clone https://github.com/azbi16-rgb/claude-1.git
cd claude-1

# 1. Simulation : montre ce qui serait fait, n'installe rien
.\scripts\install-ia-locale.ps1 -DryRun

# 2. Installation réelle
.\scripts\install-ia-locale.ps1
```

Si PowerShell refuse d'exécuter le script :

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
```

## Ce que fait le script

1. Vérifie que `winget` est disponible
2. Détecte le GPU et sa VRAM via `nvidia-smi`
3. **Choisit le modèle et la taille de contexte en fonction de la VRAM**
4. Configure `OLLAMA_CONTEXT_LENGTH`
5. Installe Ollama
6. Télécharge le modèle retenu
7. Le teste, puis **vérifie avec `ollama ps` qu'il tourne bien sur le GPU**
8. Installe LM Studio

Le script s'arrête à la première erreur au lieu de la contourner. Il ne supprime
aucun fichier et ne modifie qu'une seule variable d'environnement.

## Le point clé

La VRAM décide de tout. Un modèle qui déborde d'un gigaoctet voit sa vitesse
divisée par trois ou quatre — sans aucun message d'erreur. D'où l'étape 7 :
`ollama ps` est le seul moyen de savoir si le calcul se fait sur la carte
graphique ou sur le processeur.

| VRAM | Modèle | Contexte |
| --- | --- | --- |
| 8 Go et + | `qwen3:8b` | 8192 |
| 6 Go | `qwen3:8b` | 4096 |
| 4 Go | `qwen3:4b` | 8192 |
| Pas de GPU | `qwen3:4b` | 4096 |

Détails et justification des seuils dans [`INSTALL-IA-LOCALE.md`](INSTALL-IA-LOCALE.md).

## Connexion à l'API Deriv

Le dossier [`mcp-deriv/`](mcp-deriv/README.md) contient un serveur MCP qui
branche Claude Code sur l'API Deriv : prix courant avec spread, historique OHLC,
symboles, solde, positions, historique de trades.

```bash
cd mcp-deriv && npm install && npm run build
export DERIV_API_TOKEN="votre-jeton"   # https://app.deriv.com/account/api-token
```

Le serveur est **en lecture seule par défaut** : les outils d'achat et de vente
ne sont même pas exposés tant que `DERIV_ENABLE_TRADING` n'est pas activé.
Configuration et liste complète des outils dans
[`mcp-deriv/README.md`](mcp-deriv/README.md).
