# claude-1

Notes et outils d'installation d'une **IA locale** sur PC Windows
(Dell G5 5590 — i7-9750H, 16 Go de RAM, GPU NVIDIA), et une **station de
trading manuelle** qui s'appuie sur elle.

## Contenu

| Fichier | Rôle |
| --- | --- |
| [`INSTALL-IA-LOCALE.md`](INSTALL-IA-LOCALE.md) | Guide complet : choix du modèle selon la VRAM, installation d'Ollama, interfaces graphiques, Git/GitHub, dépannage |
| [`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1) | Script PowerShell qui fait tout automatiquement |
| [`trading/`](trading/README.md) | Station de trading manuelle : graphiques, risque, paper trading, IA locale |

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

## Station de trading

Logiciel de trading **manuel**, pas un robot : il analyse, calcule et
journalise, mais chaque ordre est décidé et confirmé par vous.

```powershell
.\trading\lancer.ps1
```

Actions, ETF, forex, matières premières et crypto ; indicateurs techniques,
calculateur de taille de position, paper trading, alertes, journal exportable
et analyse par Qwen3 en local. Documentation complète :
[`trading/README.md`](trading/README.md).
