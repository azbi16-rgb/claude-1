# Installer une IA locale sur Dell G5 5590 (Windows)

Guide complet pour faire tourner un modèle de langage **en local**, sans internet
et sans abonnement, sur un Dell G5 5590 (i7-9750H, 16 Go de RAM, GPU NVIDIA).

Deux façons de procéder :

- **Automatique** — lancer [`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1)
- **Manuelle / pilotée par Claude Code** — suivre les étapes ci-dessous

---

## 1. La règle qui décide de tout : la VRAM

C'est le seul chiffre qui compte. Un modèle qui tient **entièrement** dans la
mémoire de la carte graphique tourne vite ; s'il déborde d'un seul gigaoctet,
Ollama bascule silencieusement une partie du calcul sur le processeur et la
vitesse est divisée par trois ou quatre.

Le G5 5590 s'est vendu en trois versions de GPU — il faut donc **mesurer avant
de choisir** :

| GPU d'origine | VRAM |
| --- | --- |
| GTX 1650 | 4 Go |
| GTX 1660 Ti | 6 Go |
| RTX 2060 | 6 Go |

Pour connaître la vôtre :

```powershell
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader
```

### Le budget mémoire réel

Ce qui doit tenir dans la VRAM, ce n'est pas seulement le modèle :

```text
poids du modèle  +  cache KV (dépend du contexte)  +  ~0,5 Go pris par Windows
```

Pour Qwen3-8B en Q4_K_M : 5,2 Go de poids, plus environ 1,2 Go de cache KV à
8192 tokens de contexte. Soit **≈ 6,9 Go** — au-dessus des 6 Go d'une RTX 2060.
D'où le tableau suivant.

### Tableau de choix

| VRAM détectée | Modèle | `OLLAMA_CONTEXT_LENGTH` | Vitesse attendue |
| --- | --- | --- | --- |
| 8 Go et + | `qwen3:8b` | 8192 | ~30-40 tok/s |
| 6 Go (RTX 2060, 1660 Ti) | `qwen3:8b` | **4096** | ~25-30 tok/s |
| 4 Go (GTX 1650) | `qwen3:4b` | 8192 | ~35-45 tok/s |
| Pas de GPU | `qwen3:4b` | 4096 | ~5-8 tok/s |

> Ollama plafonne le contexte à 4096 tokens par défaut en dessous de 24 Gio de
> VRAM. La variable `OLLAMA_CONTEXT_LENGTH` sert à relever ce plafond — mais
> uniquement quand la VRAM le permet.

---

## 2. Installation manuelle

### 2.1 Régler le contexte **avant** d'installer

L'ordre compte : le serveur Ollama lit cette variable à son démarrage. Si vous
la définissez après l'installation, il faudra quitter puis relancer Ollama.

```powershell
[Environment]::SetEnvironmentVariable('OLLAMA_CONTEXT_LENGTH','4096','User')
```

### 2.2 Installer Ollama

```powershell
winget install --id Ollama.Ollama --accept-package-agreements --accept-source-agreements
```

Ouvrir ensuite un **nouveau** terminal (le PATH doit être rechargé), puis :

```powershell
ollama --version
```

Si la commande est introuvable, l'exécutable se trouve dans
`%LOCALAPPDATA%\Programs\Ollama\ollama.exe`.

### 2.3 Télécharger le modèle

```powershell
ollama pull qwen3:8b
```

Environ 5,2 Go. Prévoir du temps sur une connexion lente.

### 2.4 Tester

```powershell
ollama run qwen3:8b "Réponds en une seule phrase en français : qui es-tu ?"
```

### 2.5 L'étape que tout le monde oublie

```powershell
ollama ps
```

Cette commande affiche la répartition entre processeur et carte graphique.

- `100% GPU` → parfait, rien à faire.
- `62%/38% CPU/GPU` → le modèle déborde. Baissez `OLLAMA_CONTEXT_LENGTH`, ou
  passez au modèle inférieur du tableau.

**Sans cette vérification, vous n'avez aucun moyen de savoir si votre modèle
tourne sur le GPU ou rame sur le processeur.**

---

## 3. Interface graphique

### LM Studio

```powershell
winget install --id ElementLabs.LMStudio --accept-package-agreements --accept-source-agreements
```

Attention : LM Studio gère **sa propre bibliothèque** de modèles. Les fichiers
téléchargés par Ollama n'y apparaîtront pas — il faudra les retélécharger. Ce
n'est pas une interface pour Ollama, c'est un outil concurrent.

### Open WebUI (interface web, style ChatGPT, branchée sur Ollama)

Nécessite Docker Desktop. Contrairement à LM Studio, celle-ci réutilise bien les
modèles déjà téléchargés par Ollama :

```powershell
docker run -d -p 3000:8080 --add-host=host.docker.internal:host-gateway `
  -v open-webui:/app/backend/data --name open-webui --restart always `
  ghcr.io/open-webui/open-webui:main
```

Puis ouvrir <http://localhost:3000>.

### Continue (assistant de code dans VS Code)

Installer l'extension **Continue** depuis la marketplace VS Code, puis déclarer
le modèle local dans `~/.continue/config.yaml` :

```yaml
models:
  - name: Qwen3 8B local
    provider: ollama
    model: qwen3:8b
    roles:
      - chat
      - edit
```

---

## 4. Git et GitHub sur le PC

```powershell
winget install --id Git.Git --accept-package-agreements --accept-source-agreements
winget install --id GitHub.cli --accept-package-agreements --accept-source-agreements
```

Dans un **nouveau** terminal :

```powershell
gh auth login
gh auth setup-git
```

`gh auth setup-git` est la commande qu'on oublie : c'est elle qui fait que
`git push` n'exige plus jamais de mot de passe. Sans elle, premier push =
erreur d'authentification.

Interface graphique optionnelle : `winget install --id GitHub.GitHubDesktop`.

### Effet de bord sur Claude Code

Installer Git for Windows fait basculer Claude Code de PowerShell vers
**Git Bash** pour ses commandes shell, au prochain démarrage. C'est pourquoi il
faut préfixer les commandes Windows par `powershell -c` dans les prompts : ainsi
elles fonctionnent quel que soit le shell retenu.

---

## 5. Prompt prêt à coller dans Claude Code

Si vous préférez laisser Claude Code piloter l'installation plutôt que de lancer
le script :

```text
Installe une IA locale sur ce PC Windows. Matériel : Dell G5 5590, i7-9750H,
16 Go de RAM, GPU NVIDIA (4 ou 6 Go de VRAM selon la version, à déterminer),
Windows 64 bits, ~800 Go libres.

Exécute dans cet ordre en me montrant la sortie de chaque commande :

1. Affiche le GPU et sa VRAM :
   powershell -c "nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader"
   Si nvidia-smi est absent, dis-le clairement et continue.

2. D'après la VRAM détectée, applique cette règle et annonce-moi ton choix
   AVANT de télécharger quoi que ce soit :
   - 6 Go ou plus  -> modele = qwen3:8b  et OLLAMA_CONTEXT_LENGTH = 4096
   - 4 Go          -> modele = qwen3:4b  et OLLAMA_CONTEXT_LENGTH = 8192
   - pas de GPU    -> modele = qwen3:4b  et OLLAMA_CONTEXT_LENGTH = 4096

3. Applique la variable choisie :
   powershell -c "[Environment]::SetEnvironmentVariable('OLLAMA_CONTEXT_LENGTH','<valeur>','User')"

4. Installe Ollama :
   powershell -c "winget install --id Ollama.Ollama --accept-package-agreements --accept-source-agreements"

5. Rafraîchis le PATH puis vérifie : ollama --version
   Si introuvable, cherche ollama.exe dans %LOCALAPPDATA%\Programs\Ollama

6. Télécharge le modèle choisi : ollama pull <modele>

7. Teste-le et montre-moi sa réponse :
   ollama run <modele> "Réponds en une seule phrase en français : qui es-tu ?"

8. IMPORTANT : lance ensuite ollama ps et donne-moi la répartition CPU/GPU
   exacte. Si ce n'est pas 100% GPU, propose-moi une correction mais ne
   l'applique pas sans mon accord.

9. Installe LM Studio :
   powershell -c "winget install --id ElementLabs.LMStudio --accept-package-agreements --accept-source-agreements"

Règles : ne supprime aucun fichier, ne touche à aucune autre configuration
système. Si une étape échoue, montre-moi l'erreur complète et ARRÊTE-TOI au
lieu de contourner. À la fin, bilan honnête : ce qui a marché, ce qui n'a pas
marché, et la vitesse observée en tokens par seconde.
```

---

## 6. Dépannage

| Symptôme | Cause probable | Correction |
| --- | --- | --- |
| `ollama` : commande introuvable | PATH pas rechargé | Ouvrir un nouveau terminal |
| `winget` : commande introuvable | App Installer absent | L'installer depuis le Microsoft Store |
| `ollama ps` n'affiche pas 100% GPU | Modèle trop gros pour la VRAM | Baisser le contexte ou le modèle |
| Réponses très lentes (< 5 tok/s) | Tout tourne sur le processeur | Vérifier le pilote NVIDIA, puis `ollama ps` |
| `nvidia-smi` absent | Pilote NVIDIA non installé | Installer le pilote depuis le site NVIDIA |
| PowerShell bloque un script | Politique d'exécution | `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` |

### Sur la sécurité

Le bac à sable de Claude Code **n'est pas disponible sur Windows natif** —
uniquement sous WSL 2. Claude Code ne peut donc pas isoler les commandes qu'il
exécute sur votre machine. Lisez chaque commande proposée avant de la valider,
en particulier pendant les installations. Ne validez pas en rafale.

---

## 7. Repères de performance

Sur un i7-9750H avec 16 Go de RAM :

| Configuration | Vitesse |
| --- | --- |
| `qwen3:4b` entièrement sur GPU 6 Go | 35-45 tok/s |
| `qwen3:8b` entièrement sur GPU 6 Go, contexte 4096 | 25-30 tok/s |
| `qwen3:8b` débordant sur le processeur | 8-12 tok/s |
| `qwen3:8b` sur processeur seul | 4-6 tok/s |

À titre de comparaison, un lecteur humain confortable se situe autour de
10 tok/s. En dessous de 5 tok/s, l'usage interactif devient pénible.
