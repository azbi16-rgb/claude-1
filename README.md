# claude-1

Deux outils personnels indépendants :

- **IA locale** — installer Ollama + Qwen3 sur un PC Windows
  (Dell G5 5590 — i7-9750H, 16 Go de RAM, GPU NVIDIA).
- **[Backtest SMC](backtest-smc/README.md)** — tester une stratégie Smart Money
  Concepts sur XAUUSD en M5, avec un objectif à 1:1.

## Contenu

| Fichier | Rôle |
| --- | --- |
| [`INSTALL-IA-LOCALE.md`](INSTALL-IA-LOCALE.md) | Guide complet : choix du modèle selon la VRAM, installation d'Ollama, interfaces graphiques, Git/GitHub, dépannage |
| [`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1) | Script PowerShell qui fait tout automatiquement |
| [`backtest-smc/`](backtest-smc/README.md) | Backtest SMC en Python : moteur, statistiques, contrôles de robustesse |

## IA locale — démarrage rapide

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

## Backtest SMC

Système Python pour tester un modèle **Smart Money Concepts** sur XAUUSD en M5,
avec un objectif placé à exactement un pour un.

```bash
pip install -r backtest-smc/requirements.txt
cd backtest-smc
python -m smc.cli backtest --donnees XAUUSD_M5.csv --sortie resultats/
```

Séquence testée, sans aucun indicateur : **balayage de liquidité → changement
de caractère → order block ou fair value gap → ordre limite**, stop derrière
l'extremum balayé, objectif à 1 R.

Ce qui distingue cet outil d'un backtest ordinaire :

- **Aucune information future.** Chaque décision est rejouée sur une série
  tronquée juste après la barre qui l'a produite, et doit ressortir identique.
- **La mécanique réelle du courtier.** Prix bid, `ask = bid + spread`, ordres
  limites déclenchés du bon côté, commissions, slippage, portage, gaps.
- **Le chiffre que personne n'affiche.** Avec un stop de 2 $ et un spread de
  0,40 $, une entrée sans information ne gagne que 40 % du temps, pas 50 %. Un
  ratio 1:1 n'est pas un pari à pile ou face.
- **Un verdict qui refuse de conclure** quand l'effectif est trop faible, que
  la p-value dépasse 5 %, ou que le modèle ne se distingue pas d'entrées tirées
  au sort.

Documentation complète : [`backtest-smc/README.md`](backtest-smc/README.md).
