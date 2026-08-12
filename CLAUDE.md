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
| `MCP-FMP.md` | Guide du connecteur MCP Financial Modeling Prep |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/configure-mcp-fmp.ps1` | Configuration et vérification du connecteur MCP FMP |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/lib/Get-FmpMcpUrl.ps1` | URL du serveur MCP FMP, isolée pour être testable |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe, encodage, logique de choix, garde-fous |
| `.mcp.json` | Déclaration du serveur FMP pour Claude Code, clé lue dans `${FMP_API_KEY}` |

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

**Aucune clé API dans un fichier versionné.** `.mcp.json` ne contient que la
substitution `${FMP_API_KEY}` ; la clé vit dans la variable d'environnement
utilisateur. Un test échoue si une clé littérale apparaît dans `.mcp.json` ou
dans `scripts/configure-mcp-fmp.ps1`. Toute URL affichée passe par
`Get-FmpMcpUrl -Masked`.

**Ne jamais dupliquer l'adresse du serveur MCP.** Elle vit dans
`scripts/lib/Get-FmpMcpUrl.ps1`. Le script de configuration la charge par
`dot-sourcing` ; un test vérifie que `.mcp.json` pointe sur la même adresse et
qu'aucune URL n'est écrite en dur ailleurs.

**Vérifier une connexion MCP suppose un appel réel.** Le serveur FMP répond à
`initialize` et publie ses 28 outils **même avec une clé invalide** : seul un
`tools/call` distingue une clé valide d'une clé refusée. C'est le pendant exact
de `ollama ps` — dans les deux cas, l'échec est silencieux jusqu'à l'usage.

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
