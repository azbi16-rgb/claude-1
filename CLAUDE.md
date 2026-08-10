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
| `DERIV-API.md` | Connexion à l'API Deriv : jeton, usage, dépannage |
| `scripts/deriv/Connect-DerivApi.ps1` | Client WebSocket Deriv, en lecture seule |
| `scripts/tests/Start-MockDerivApi.ps1` | Faux serveur Deriv local, pour tester le client sans réseau |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe des scripts + logique de choix + session Deriv |

## Commandes

```bash
npm run lint    # linter Markdown (markdownlint-cli2)
npm test        # tests PowerShell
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

**Aucun secret dans le dépôt.** Les jetons d'API se lisent dans des variables
d'environnement, jamais dans un fichier suivi par Git. Un test balaie les
sources à la recherche d'un jeton et échoue s'il en trouve un. Le client Deriv
reste en lecture seule : un test échoue si un mot-clé d'exécution d'ordre y
apparaît.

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
