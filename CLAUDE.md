# Consignes pour Claude Code

Dépôt de documentation et d'outillage pour installer une **IA locale** (Ollama +
Qwen3) sur un PC Windows — un Dell G5 5590 : i7-9750H, 16 Go de RAM, GPU NVIDIA
de 4 ou 6 Go de VRAM.

La langue du dépôt est le **français**, y compris les messages de commit.

## Structure

| Chemin | Rôle |
| --- | --- |
| `README.md` | Point d'entrée, démarrage rapide |
| `INSTALL-IA-LOCALE.md` | Guide détaillé |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe des scripts + logique de choix |
| `indicateurs/` | Indicateur MT5 Wyckoff — **indépendant du reste du dépôt** |

## Commandes

```bash
npm run lint    # linter Markdown (markdownlint-cli2)
npm test        # tests PowerShell
python3 indicateurs/validation/valider-detection.py   # banc Wyckoff
```

Les tests tournent sous **PowerShell 7 pour Linux**, installé par le hook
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

## Pièges connus

- **PSGallery et huggingface.co sont bloqués** par la politique réseau du
  conteneur. npm, PyPI et `packages.microsoft.com` passent. Inutile de tenter
  d'installer PSScriptAnalyzer ou de télécharger des poids de modèle ici.
- **Les scripts `.ps1` visent Windows** mais doivent rester analysables sous
  Linux : privilégier `Join-Path` aux séparateurs `\` en dur.
- **Pas d'accents dans les fichiers `.ps1`** : ils sont exécutés par
  `powershell.exe` 5.1 sous Windows, dont l'encodage par défaut n'est pas UTF-8.
  Les accents sont en revanche bienvenus dans les fichiers Markdown.

## Indicateur Wyckoff (`indicateurs/`)

Ce dossier n'a rien à voir avec l'IA locale : il héberge un indicateur MT5 qui
exporte une analyse Wyckoff multi-timeframe. Règles propres à ce dossier :

**Aucun événement Wyckoff hors d'un range validé.** Spring, upthrust, SOS et
SOW n'existent que dans un trading range. Le range est validé par trois
critères explicites (largeur bornée en ATR, touches distinctes de chaque borne,
déplacement net faible devant la largeur) — jamais déduit de l'absence de
mouvement. Hors range validé et hors tendance nette, l'état est `INDETERMINE`
et le score vaut 0.

**Les bornes du range sont robustes.** L'ice et le creek écartent les bougies
les plus extrêmes. Sinon le spring, qui perce l'ice par définition, déplace la
borne et invalide le range qu'il est censé confirmer.

**Un seuil se justifie par une mesure.** Les valeurs du fichier `.mq5` viennent
du banc `indicateurs/validation/valider-detection.py`. Modifier un seuil
implique de relancer le banc et de mettre à jour les chiffres cités dans les
commentaires du code. Le banc sort en code 1 si une assertion tombe.

**Pas d'accents dans les `.mq5`** : ils sont compilés par MetaEditor sous
Windows, même contrainte que les `.ps1`.
