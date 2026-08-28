# claude-1

Notes et outils d'installation d'une **IA locale** sur PC Windows
(Dell G5 5590 — i7-9750H, 16 Go de RAM, GPU NVIDIA), puis mise en réseau privé
de ce PC avec une autre machine.

## Contenu

| Fichier | Rôle |
| --- | --- |
| [`INSTALL-IA-LOCALE.md`](INSTALL-IA-LOCALE.md) | Guide complet : choix du modèle selon la VRAM, installation d'Ollama, interfaces graphiques, Git/GitHub, dépannage |
| [`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1) | Script PowerShell qui fait tout automatiquement |
| [`TAILSCALE.md`](TAILSCALE.md) | Guide : relier ce PC à un autre par un réseau privé chiffré, et y partager l'IA locale |
| [`scripts/connect-tailscale.ps1`](scripts/connect-tailscale.ps1) | Script PowerShell qui installe Tailscale, connecte la machine et vérifie la liaison |

## Démarrage rapide : l'IA locale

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

## Ce que fait le script d'installation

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

## Démarrage rapide : relier ce PC à un autre PC

Les deux machines doivent utiliser **le même compte Tailscale** — c'est ce qui
les place dans le même réseau privé. Dans PowerShell **en administrateur** :

```powershell
# 1. Simulation
.\scripts\connect-tailscale.ps1 -DryRun

# 2. Installation et connexion (un navigateur s'ouvre pour l'authentification)
.\scripts\connect-tailscale.ps1

# 3. Vérifier la liaison avec l'autre PC, une fois celui-ci connecté
.\scripts\connect-tailscale.ps1 -Machine pc-bureau

# 4. Facultatif : rendre l'IA locale utilisable depuis l'autre PC
.\scripts\connect-tailscale.ps1 -Machine pc-bureau -ShareOllama
```

Aucun port à ouvrir sur la box, y compris derrière un CGNAT. Le script termine
par un `tailscale ping` qui **prouve** que le tunnel chiffré fonctionne, et
indique si la liaison est directe ou relayée.

Détails, cas d'usage et dépannage dans [`TAILSCALE.md`](TAILSCALE.md).

## Le point clé de l'IA locale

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
