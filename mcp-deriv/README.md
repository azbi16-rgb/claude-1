# Serveur MCP Deriv

Expose l'API [Deriv](https://api.deriv.com) (WebSocket v3) à Claude Code sous
forme d'outils MCP : cotations, historique de prix, symboles, solde, positions,
historique de trades.

**Par défaut, le serveur est en lecture seule.** Aucun outil ne peut passer
d'ordre tant que `DERIV_ENABLE_TRADING` n'est pas activé explicitement.

## Installation

```bash
cd mcp-deriv
npm install
npm run build
```

Le point d'entrée compilé est `mcp-deriv/dist/index.js`.

## Configuration

Tout passe par des variables d'environnement. Le serveur ne lit aucun fichier
de configuration et n'écrit rien sur le disque.

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `DERIV_APP_ID` | `1089` | `app_id` Deriv. Celui par défaut est l'app_id public de la documentation : il fonctionne, mais son quota est partagé par tout le monde. |
| `DERIV_API_TOKEN` | *(vide)* | Jeton API. Sans lui, seuls les outils de marché fonctionnent. |
| `DERIV_WS_URL` | `wss://ws.derivws.com/websockets/v3` | Point d'entrée WebSocket. |
| `DERIV_LANG` | `FR` | Langue des messages d'erreur renvoyés par Deriv. |
| `DERIV_ENABLE_TRADING` | *(vide)* | `1` ou `true` pour exposer `deriv_buy_contract` et `deriv_sell_contract`. |

### Obtenir un app_id

L'app_id par défaut suffit pour essayer, mais il déclenche vite des erreurs
`RateLimit` puisque tout le monde s'en sert. En enregistrer un personnel sur
[api.deriv.com/dashboard](https://api.deriv.com/dashboard).

### Obtenir un jeton API

Sur [app.deriv.com/account/api-token](https://app.deriv.com/account/api-token).
Portées à cocher :

- `read` — solde, positions, historique. Suffit pour tout l'usage analyse.
- `trade` — uniquement si le passage d'ordres est voulu.

Commencer avec un jeton de **compte démo** : `deriv_account_info` renvoie
`"is_virtual": 1` sur un compte démo, `0` sur un compte réel.

### Branchement dans Claude Code

Le fichier `.mcp.json` à la racine du dépôt déclare déjà le serveur. Définir le
jeton dans l'environnement avant de lancer Claude Code :

```bash
export DERIV_API_TOKEN="votre-jeton"
export DERIV_APP_ID="votre-app-id"
claude
```

Sous Windows, en PowerShell :

```powershell
$env:DERIV_API_TOKEN = "votre-jeton"
$env:DERIV_APP_ID    = "votre-app-id"
claude
```

Le serveur est lancé avec le dépôt comme répertoire courant : démarrer Claude
Code depuis la racine du dépôt, sans quoi le chemin relatif de `.mcp.json` ne
résout pas.

## Outils

### Marché — aucun jeton nécessaire

| Outil | Rôle |
| --- | --- |
| `deriv_ping` | État de la connexion, heure serveur, latence. Le diagnostic à lancer en premier. |
| `deriv_active_symbols` | Symboles négociables, avec marché et état d'ouverture. Donne les codes exacts (`R_75`, `frxXAUUSD`, `BOOM1000`). |
| `deriv_ticks_history` | Historique OHLC ou ticks bruts. La source des données d'analyse. |
| `deriv_latest_tick` | Prix courant avec bid, ask et spread. Seul outil qui donne le spread. |
| `deriv_contracts_for` | Types de contrat, durées et barrières admises sur un symbole. |
| `deriv_trading_times` | Horaires d'ouverture des marchés pour une date. |
| `deriv_asset_index` | Croisement symboles × types de contrat × durées. |
| `deriv_exchange_rates` | Taux de change depuis une devise de base. |
| `deriv_website_status` | Maintenance, devises supportées, limites d'appel. |
| `deriv_proposal` | Cote un contrat **sans le passer** : prix, gain potentiel, spot. |

### Compte — `DERIV_API_TOKEN` requis, lecture seule

| Outil | Rôle |
| --- | --- |
| `deriv_account_info` | Identifiant du compte, devise, réel ou démo, portées du jeton. |
| `deriv_balance` | Solde du compte courant ou de tous les comptes. |
| `deriv_portfolio` | Positions ouvertes. |
| `deriv_contract_details` | Détail d'un contrat : valeur actuelle, profit courant, barrières. |
| `deriv_profit_table` | Historique des contrats clos. La base d'un débriefing. |
| `deriv_statement` | Relevé complet : achats, ventes, dépôts, retraits. |

### Exécution — `DERIV_ENABLE_TRADING` requis

Ces deux outils **ne sont enregistrés que si la variable est active**. Sans
elle, ils n'apparaissent pas dans le catalogue : un agent ne peut pas les
appeler, même par erreur.

| Outil | Rôle |
| --- | --- |
| `deriv_buy_contract` | Achète un contrat. Engage de l'argent réel sur un compte réel. |
| `deriv_sell_contract` | Revend un contrat ouvert avant échéance. |

## Format des réponses

Tous les outils renvoient du JSON, en texte et en `structuredContent`. Les
horodatages Deriv sont en epoch Unix, en secondes ; chaque outil ajoute la
version ISO 8601 UTC à côté (`epoch` et `time`, `purchase_time` et
`purchase_time_iso`).

Les réponses dépassant 25 000 caractères sont tronquées avec un message qui
indique quoi réduire. Les listes longues sont paginées : `limit`, `offset`,
`has_more`, `next_offset`.

Une erreur ne remonte jamais d'exception brute : l'outil renvoie un message
qui contient le code Deriv et la marche à suivre.

## Tests

```bash
npm test
```

Deux campagnes, aucune ne nécessite d'accès à Deriv :

- `tests/smoke.mjs` lance le serveur en stdio et vérifie le catalogue d'outils,
  le verrou de trading, les annotations et le chemin d'erreur ;
- `tests/protocol.mjs` fait dialoguer le serveur avec une **API Deriv simulée**
  locale, et vérifie la corrélation des `req_id`, la normalisation des bougies,
  le calcul du spread, l'autorisation faite une seule fois par connexion et la
  traduction des erreurs.

## Notes d'implémentation

- **Aucun flux permanent.** Le prix courant a besoin d'une souscription pour
  porter bid et ask ; le client la referme dès le premier message reçu.
- **Une seule autorisation par connexion.** L'appel `authorize` est mémoïsé,
  et rejoué automatiquement si Deriv coupe la session.
- **Le jeton ne ressort jamais.** Deriv renvoie la requête d'origine dans
  `echo_req` ; le client y masque les valeurs sensibles avant de rendre la
  réponse.
- **Un `ping` toutes les 30 secondes** maintient la session : Deriv ferme les
  connexions inactives au bout de deux minutes environ.
