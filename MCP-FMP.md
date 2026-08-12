# Connecteur MCP : Financial Modeling Prep

Brancher les données financières de **Financial Modeling Prep** (FMP) sur
Claude — et sur l'IA locale — via le **serveur MCP officiel** de FMP.

Rien à installer, rien à coder : le serveur est hébergé par FMP. Tout se joue
sur une URL et une clé API.

## En une ligne

```text
https://financialmodelingprep.com/mcp?apikey=VOTRE_CLE
```

C'est l'unique point d'entrée. Il expose **28 outils** couvrant environ
**250 points de données** : cotations temps réel, historiques OHLCV, états
financiers, ratios, calendriers de résultats, actualité, forex, crypto et
matières premières.

## Sommaire

- [Prérequis](#prérequis)
- [Le script automatisé](#le-script-automatisé)
- [Branchement manuel, client par client](#branchement-manuel-client-par-client)
- [Les 28 outils](#les-28-outils)
- [Vérifier la connexion à la main](#vérifier-la-connexion-à-la-main)
- [Sécurité de la clé](#sécurité-de-la-clé)
- [Dépannage](#dépannage)

## Prérequis

Une clé API FMP, y compris sur l'offre gratuite :
[tableau de bord FMP](https://site.financialmodelingprep.com/developer/docs/dashboard).

Chaque appel de l'IA consomme votre quota d'appels API habituel. Il n'y a ni
compte séparé, ni facturation supplémentaire.

Certains outils sont réservés à des offres payantes — la colonne « Offre » du
[tableau des outils](#les-28-outils) le précise. Ils apparaissent quand même
dans la liste : c'est l'appel qui échoue, pas la connexion.

## Le script automatisé

Sur le PC Windows, dans PowerShell :

```powershell
# 1. Simulation : vérifie la clé, n'enregistre rien
.\scripts\configure-mcp-fmp.ps1 -DryRun

# 2. Configuration réelle
.\scripts\configure-mcp-fmp.ps1 -ApiKey "votre_cle_fmp"

# 3. Diagnostic seul, plus tard
.\scripts\configure-mcp-fmp.ps1 -VerifyOnly
```

Sans `-ApiKey`, le script cherche la clé dans `FMP_API_KEY` puis la demande en
saisie masquée.

Ce qu'il fait, dans l'ordre :

1. récupère la clé API ;
2. **la vérifie contre le vrai serveur** : poignée de main MCP, liste des
   outils, puis un appel réel `quote AAPL` ;
3. enregistre la clé dans la variable utilisateur `FMP_API_KEY` ;
4. déclare le serveur auprès de Claude Code ;
5. rappelle la marche à suivre pour Claude Desktop et claude.ai ;
6. relit la configuration pour prouver qu'elle est prise en compte.

L'étape 2 est le cœur de l'outil, pour la même raison que `ollama ps` dans le
script d'installation : **une clé invalide ne casse pas la connexion**. Le
serveur accepte la poignée de main et publie ses 28 outils quelle que soit la
clé ; l'erreur n'apparaît qu'au premier appel réel, en pleine conversation.
Le script provoque donc cet appel tout de suite.

Options utiles :

| Option | Effet |
| --- | --- |
| `-DryRun` | Vérifie la clé, n'écrit rien |
| `-VerifyOnly` | S'arrête après la vérification |
| `-SkipClaudeCode` | Ne touche pas à la configuration de Claude Code |
| `-CopyUrl` | Copie l'URL complète dans le presse-papiers |
| `-ServerName` | Nom du serveur côté client (défaut : `fmp`) |
| `-Scope` | Portée Claude Code : `user` (défaut), `local`, `project` |

Le script ne supprime rien. S'il trouve un serveur MCP portant déjà le nom
demandé, il le signale et n'y touche pas — à vous de le retirer si vous voulez
le remplacer.

## Branchement manuel, client par client

### claude.ai et Claude Desktop

Ces deux clients ne lisent pas de fichier de configuration pour les serveurs
distants : tout passe par l'interface.

1. **Réglages** → **Connecteurs**
2. **Ajouter un connecteur personnalisé**
3. Nom : `FMP` — URL : `https://financialmodelingprep.com/mcp?apikey=VOTRE_CLE`
4. **Ajouter**, puis ouvrir une nouvelle conversation

### Claude Code

Le dépôt contient déjà un fichier [`.mcp.json`](.mcp.json) :

```json
{
  "mcpServers": {
    "fmp": {
      "type": "http",
      "url": "https://financialmodelingprep.com/mcp?apikey=${FMP_API_KEY}"
    }
  }
}
```

Claude Code remplace `${FMP_API_KEY}` par la variable d'environnement au
démarrage. **La clé n'est donc écrite dans aucun fichier suivi par Git.** Il
suffit que la variable existe :

```powershell
[Environment]::SetEnvironmentVariable('FMP_API_KEY', 'votre_cle_fmp', 'User')
```

Ce fichier ne vaut que pour ce dépôt. Pour disposer de FMP dans tous vos
projets, déclarez le serveur une fois pour toutes :

```powershell
claude mcp add -s user -t http fmp "https://financialmodelingprep.com/mcp?apikey=$env:FMP_API_KEY"
```

Puis vérifiez :

```powershell
claude mcp list
```

Attention : `claude mcp add` écrit l'URL **résolue**, clé comprise, dans
`~/.claude.json`. Le fichier reste local, mais la clé y est en clair. Le
`.mcp.json` du dépôt, lui, n'en contient jamais.

### LM Studio, pour l'IA locale

Ollama ne parle pas MCP : c'est un moteur d'inférence, pas un client. En
revanche **LM Studio** — installé par
[`scripts/install-ia-locale.ps1`](scripts/install-ia-locale.ps1) — est client
MCP depuis la version 0.3.17, serveurs distants compris.

Éditez `%USERPROFILE%\.lmstudio\mcp.json` (onglet **Program** →
**Install** → **Edit mcp.json**) :

```json
{
  "mcpServers": {
    "fmp": {
      "url": "https://financialmodelingprep.com/mcp?apikey=VOTRE_CLE"
    }
  }
}
```

Ici la clé est écrite en clair : LM Studio ne substitue pas les variables
d'environnement. Le fichier vit hors du dépôt, ce qui limite le risque, mais
il n'est pas chiffré.

Un modèle Qwen3-4B ou 8B reste modeste pour orchestrer 28 outils : commencez
par des questions simples (« quel est le cours de AAPL ? ») avant d'attendre
une analyse croisée.

### Cursor et les autres clients

Même URL, même format `mcpServers`. Pour Cursor : **Settings** → **MCP** →
**Add new global MCP server**.

## Les 28 outils

Chaque outil regroupe plusieurs points de terminaison sélectionnés par un
paramètre `endpoint` — d'où le petit nombre d'outils pour beaucoup de données.

| Outil | Contenu | Points | Offre |
| --- | --- | --- | --- |
| `quote` | Cotations temps réel, lots, hors séance, actions/ETF/crypto/forex/indices | 16 | Gratuite |
| `chart` | Historiques EOD et intraday (1 min à 4 h), ajustés ou non | 10 | Gratuite |
| `statements` | Bilan, compte de résultat, flux de trésorerie, ratios, métriques clés | 27 | Gratuite |
| `company` | Profils, dirigeants, effectifs, capitalisation, flottant, fusions-acquisitions | 17 | Gratuite |
| `search` | Recherche par symbole, nom, CIK, ISIN, CUSIP, et screener | 7 | Gratuite |
| `directory` | Listes de référence : symboles actifs, ETF, CIK, bourses | 11 | Gratuite |
| `calendar` | Calendriers : résultats, dividendes, introductions en bourse, splits | 9 | Gratuite |
| `news` | Actualité générale, par titre, crypto, forex, communiqués | 10 | Gratuite |
| `analyst` | Notations, objectifs de cours, estimations, consensus | 8 | Gratuite |
| `marketPerformance` | Plus fortes hausses et baisses, volumes, PER sectoriels | 11 | Gratuite |
| `indexes` | Indices : composition actuelle et historique du S&P 500, Nasdaq, Dow | 15 | Gratuite |
| `forex` | Paires de devises : cotations, historiques, intraday | 9 | Gratuite |
| `crypto` | Cryptomonnaies : cotations, historiques, intraday | 9 | Gratuite |
| `commodity` | Matières premières : cotations, historiques, intraday | 9 | Gratuite |
| `economics` | Macroéconomie : calendrier, indicateurs (PIB, IPC), taux souverains | 4 | Gratuite |
| `marketHours` | Horaires d'ouverture et jours fériés par place boursière | 3 | Gratuite |
| `secFilings` | Dépôts SEC : 8-K, états financiers, recherche par formulaire | 12 | Gratuite |
| `insiderTrades` | Transactions d'initiés et statistiques associées | 6 | Gratuite |
| `senate` | Déclarations de transactions du Congrès américain | 6 | Gratuite |
| `etfAndMutualFunds` | ETF et fonds : composition, pondérations, expositions | 9 | Gratuite |
| `discountedCashFlow` | Valorisations DCF standard, endettée, ou à hypothèses libres | 4 | Gratuite |
| `Fundraisers` | Levées de fonds et offres au capital issues des dépôts SEC | 6 | Gratuite |
| `technicalIndicators` | SMA, EMA, DEMA, RSI, ADX, écart-type, Williams %R… | 9 | Starter et + |
| `commitmentOfTraders` | Rapports COT de la CFTC | 3 | Premium et + |
| `earningsTranscript` | Transcriptions des conférences de résultats | 4 | Ultimate et + |
| `form13F` | Détentions institutionnelles (formulaire 13F) | 8 | Ultimate et + |
| `ESG` | Notations et références ESG | 3 | Ultimate et + |
| `tipranks` | Données analystes TipRanks | 7 | Option payante |

Pour la couverture qui vous intéresse :

- **cotations et historiques** → `quote`, `chart`, `technicalIndicators` ;
- **fondamentaux** → `statements`, `company`, `discountedCashFlow`, `analyst` ;
- **calendriers et actualité** → `calendar`, `news`, `economics` ;
- **forex, crypto, matières premières** → `forex`, `crypto`, `commodity`.

## Vérifier la connexion à la main

Le protocole est du JSON-RPC sur HTTP. Trois requêtes suffisent : ouvrir une
session, la confirmer, puis appeler un outil.

```powershell
$url = "https://financialmodelingprep.com/mcp?apikey=$env:FMP_API_KEY"

$init = Invoke-WebRequest -Uri $url -Method Post -UseBasicParsing `
  -ContentType 'application/json' `
  -Headers @{ Accept = 'application/json, text/event-stream' } `
  -Body '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}'

$sid = $init.Headers['Mcp-Session-Id']
$init.Content
```

Une réponse saine ressemble à ceci :

```json
{"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{"listChanged":true}},"serverInfo":{"name":"FMP MCP Server","version":"1.0.0"}},"jsonrpc":"2.0","id":1}
```

Puis l'appel qui valide vraiment la clé :

```powershell
Invoke-WebRequest -Uri $url -Method Post -UseBasicParsing `
  -ContentType 'application/json' `
  -Headers @{ Accept = 'application/json, text/event-stream'; 'Mcp-Session-Id' = $sid } `
  -Body '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"quote","arguments":{"endpoint":"quote","symbol":"AAPL"}}}' |
  Select-Object -ExpandProperty Content
```

Ou, plus court, `.\scripts\configure-mcp-fmp.ps1 -VerifyOnly`, qui enchaîne
ces trois requêtes et traduit le résultat.

## Sécurité de la clé

**La clé voyage dans l'URL, et nulle part ailleurs.** Le serveur refuse un
en-tête `apikey:` comme un `Authorization: Bearer` — la réponse est
`Unauthorized: Authentication required` dès la poignée de main. Cette
contrainte vient de FMP, elle n'est pas contournable côté client.

Conséquences pratiques :

- ne collez jamais l'URL complète dans une conversation, une capture d'écran
  ou un ticket : la clé y est lisible ;
- l'URL apparaît en clair dans l'historique de votre console si vous la tapez
  à la main — d'où la saisie masquée du script ;
- `.mcp.json` n'utilise que `${FMP_API_KEY}` : ce fichier est fait pour être
  versionné, contrairement à `~/.claude.json` et
  `%USERPROFILE%\.lmstudio\mcp.json` qui contiennent la clé résolue ;
- une clé compromise se révoque et se régénère depuis le tableau de bord FMP.

## Dépannage

| Symptôme | Cause | Correctif |
| --- | --- | --- |
| `Unauthorized: Authentication required` | Aucune clé dans la chaîne de requête | Vérifiez que l'URL se termine bien par `?apikey=...`, et que `FMP_API_KEY` est définie |
| `Invalid API KEY` au premier appel | Clé erronée, expirée ou révoquée | `.\scripts\configure-mcp-fmp.ps1 -VerifyOnly`, puis régénérez la clé |
| Les outils apparaissent mais tout échoue | Clé invalide : la liste des outils ne l'authentifie pas | Idem : seul un appel réel tranche |
| `Available on the Ultimate plan` | Outil réservé à une offre supérieure | Voir la colonne « Offre » du tableau |
| Le connecteur n'apparaît pas dans Claude | Connecteur ajouté après l'ouverture de la conversation | Ouvrez une **nouvelle** conversation |
| `${FMP_API_KEY}` non remplacé | Variable absente de l'environnement de Claude Code | Redémarrez le terminal après l'avoir définie |
| `claude : commande introuvable` | Claude Code absent | `npm install -g @anthropic-ai/claude-code` |
| Quota dépassé | Les appels de l'IA consomment le quota FMP habituel | Espacez les questions ou changez d'offre |

## Sources

- [AI Agent (MCP Server) — documentation officielle FMP](https://site.financialmodelingprep.com/developer/docs/mcp-server)
- [Tableau de bord et clé API FMP](https://site.financialmodelingprep.com/developer/docs/dashboard)
- [Use MCP Servers — documentation LM Studio](https://lmstudio.ai/docs/app/mcp)
- [Spécification du Model Context Protocol](https://modelcontextprotocol.io)
