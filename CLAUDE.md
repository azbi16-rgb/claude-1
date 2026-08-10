# Consignes pour Claude Code

Dépôt de documentation et d'outillage pour installer une **IA locale** (Ollama +
Qwen3) sur un PC Windows — un Dell G5 5590 : i7-9750H, 16 Go de RAM, GPU NVIDIA
de 4 ou 6 Go de VRAM.

Il héberge aussi un **serveur MCP pour l'API Deriv** (`mcp-deriv/`), en
TypeScript, qui donne à Claude Code l'accès aux prix et au compte Deriv.

La langue du dépôt est le **français**, y compris les messages de commit.

## Structure

| Chemin | Rôle |
| --- | --- |
| `README.md` | Point d'entrée, démarrage rapide |
| `INSTALL-IA-LOCALE.md` | Guide détaillé |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe des scripts + logique de choix |
| `.mcp.json` | Déclaration du serveur MCP Deriv pour Claude Code |
| `mcp-deriv/src/deriv-client.ts` | Client WebSocket Deriv : corrélation, autorisation, reconnexion |
| `mcp-deriv/src/tools/` | Outils MCP : `market.ts`, `account.ts`, `trading.ts` |
| `mcp-deriv/tests/` | Tests : catalogue d'outils + dialogue contre une API Deriv simulée |

## Commandes

```bash
npm run lint       # linter Markdown (markdownlint-cli2)
npm test           # tests PowerShell + tests du serveur MCP
npm run test:ps    # tests PowerShell seuls
npm run test:mcp   # compilation TypeScript + tests du serveur MCP seuls
```

Les tests PowerShell tournent sous **PowerShell 7 pour Linux**, installé par le
hook `SessionStart`. Ils ne dépendent d'aucun module externe : ni Pester, ni
PSScriptAnalyzer, car PSGallery est bloqué par la politique réseau. Le parseur
intégré à PowerShell suffit à valider la syntaxe.

Les tests du serveur MCP tournent sous Node et ne touchent jamais au réseau :
`deriv.com` est bloqué depuis le conteneur, donc `tests/protocol.mjs` fait
dialoguer le serveur avec une API Deriv simulée locale.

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

**Le serveur MCP Deriv reste en lecture seule par défaut.** Les outils qui
passent un ordre (`deriv_buy_contract`, `deriv_sell_contract`) ne sont
enregistrés que si `DERIV_ENABLE_TRADING` vaut `1` ou `true` : sans cette
variable, ils n'apparaissent pas dans le catalogue et un agent ne peut pas les
appeler, même par erreur. Un test vérifie ce verrou dans les deux sens. Tout
nouvel outil qui engage de l'argent passe par la même porte.

**Aucun secret ne ressort du serveur MCP.** Le jeton API vit dans une variable
d'environnement et nulle part ailleurs. Deriv renvoyant la requête d'origine
dans `echo_req`, le client masque les valeurs sensibles avant de rendre la
réponse : ne jamais retirer ce masquage, ni journaliser une requête brute.

## Pièges connus

- **PSGallery, huggingface.co et deriv.com sont bloqués** par la politique
  réseau du conteneur. npm, PyPI et `packages.microsoft.com` passent. Inutile
  de tenter d'installer PSScriptAnalyzer, de télécharger des poids de modèle,
  ou d'appeler l'API Deriv en direct depuis une session web : c'est la raison
  d'être de l'API simulée dans `mcp-deriv/tests/fake-deriv.mjs`.
- **L'API Deriv corrèle les réponses par `req_id`**, pas par ordre d'arrivée.
  Un flux (`subscribe`) réémet indéfiniment sur le même `req_id` : le client
  l'oublie dès le premier message, pour ne jamais laisser de souscription
  ouverte derrière lui.
- **Les scripts `.ps1` visent Windows** mais doivent rester analysables sous
  Linux : privilégier `Join-Path` aux séparateurs `\` en dur.
- **Pas d'accents dans les fichiers `.ps1`** : ils sont exécutés par
  `powershell.exe` 5.1 sous Windows, dont l'encodage par défaut n'est pas UTF-8.
  Les accents sont en revanche bienvenus dans les fichiers Markdown.
