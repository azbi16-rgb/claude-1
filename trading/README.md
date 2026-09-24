# Station de trading

Logiciel de trading **manuel** pour PC Windows : graphiques, indicateurs,
gestion du risque, paper trading, journal, alertes, analyse par l'IA locale et,
en option, ordres réels sur une plateforme crypto.

**Ce n'est pas un robot.** Le logiciel ne prend aucune décision et ne passe
aucun ordre de lui-même. Chaque ordre est saisi, relu et confirmé par vous. Des
tests automatiques vérifient que cela reste vrai (`tests/test_garde_fous.py`).

## Démarrage

Prérequis : Python 3.10 ou plus récent (`winget install --id Python.Python.3.12 -e`).

```powershell
cd claude-1
.\trading\lancer.ps1
```

Au premier lancement, le script crée un environnement Python isolé dans
`trading\.venv` et installe les dépendances (une minute environ). Le navigateur
s'ouvre ensuite sur <http://127.0.0.1:8765>. Pour arrêter : Ctrl+C dans la
fenêtre PowerShell.

Le serveur n'écoute que sur `127.0.0.1` : il est invisible depuis le réseau.

## Fonctions

| Zone | Contenu |
| --- | --- |
| Liste de surveillance | Instruments groupés par marché, filtre, ajout de n'importe quel symbole |
| Graphique | Bougies, volume, SMA 20/50/200, EMA 21, Bollinger, RSI 14, MACD 12/26/9, ATR 14 ; unités de 5 min à la semaine ; trois graphiques synchronisés |
| Ticket d'ordre | Achat/vente au marché, stop, objectif, justification ; estimation de la perte au stop et du poids dans le compte ; boîte de confirmation systématique |
| Calculateur de risque | Quantité déduite du capital, du pourcentage risqué et de la distance au stop ; ratio rendement/risque ; levier |
| Positions | Prix de revient, P&L latent, signal « stop atteint » / « objectif atteint », préparation d'un ticket de clôture |
| Journal | Tous les ordres avec leur justification ; export CSV (Excel) |
| Alertes | Seuils de prix vérifiés chaque minute ; notification à l'écran et du système |
| Analyse IA | Lecture technique par Qwen3 via Ollama, sur votre PC, à partir des indicateurs calculés |

Lignes tracées sur le graphique : prix de revient (PRU), stop et objectif de la
position, ainsi que le stop et l'objectif en cours de saisie dans le ticket.

## Marchés et symboles

| Marché | Source | Exemples de symboles |
| --- | --- | --- |
| Actions | Yahoo Finance | `AAPL`, `NVDA`, `MC.PA` (LVMH), `AIR.PA`, `SAP.DE` |
| ETF | Yahoo Finance | `SPY`, `QQQ`, `CW8.PA` |
| Forex | Yahoo Finance | `EUR/USD`, `GBP/JPY`, `USD/CHF` |
| Matières premières | Yahoo Finance (contrats à terme) | `GC=F` or, `SI=F` argent, `CL=F` WTI, `BZ=F` Brent, `NG=F` gaz, `HG=F` cuivre, `ZW=F` blé |
| Crypto | Plateforme via ccxt (Binance par défaut) | `BTC/USDT`, `ETH/USDT`, `SOL/USDT` |
| Démo hors ligne | Cours synthétiques | `DEMO-A`, `DEMO-B` (tout symbole fonctionne) |

Les places européennes prennent un suffixe Yahoo : `.PA` Paris, `.DE`
Francfort, `.AS` Amsterdam, `.MI` Milan, `.L` Londres.

**Limites des données gratuites.** Yahoo Finance diffuse certaines places avec
15 minutes de retard, et limite l'historique intrajournalier à 60 jours (5 et
15 min) ou 730 jours (1 h). C'est adapté à l'analyse et au swing trading, pas
au scalping.

## Les trois modes d'exécution

### Papier (par défaut)

Argent fictif : 10 000 au départ. Exécution au dernier cours connu, frais
simulés de 0,1 %. Achat, vente à découvert, renforcement, clôture partielle et
retournement de position sont comptabilisés correctement (prix moyen pondéré,
P&L réalisé sur la partie fermée).

Un ordre qui porterait l'exposition totale au-delà de la valeur du compte est
refusé (levier maximal 1). Réduire ou clôturer une position reste toujours
possible.

### Réel — crypto uniquement

Désactivé par défaut. Pour l'activer, avant de lancer le logiciel :

```powershell
$env:TRADING_REEL = "1"
$env:CCXT_PLATEFORME = "binance"      # ou kraken, bitget, okx… (nom ccxt)
$env:CCXT_CLE = "votre-cle-api"
$env:CCXT_SECRET = "votre-secret-api"
.\trading\lancer.ps1
```

Garde-fous :

- **créez une clé d'API sans droit de retrait**, limitée si possible à votre
  adresse IP ;
- chaque ordre réel exige de taper `CONFIRMER` dans la boîte de dialogue ;
- les clés ne sont lues que dans les variables d'environnement, jamais écrites
  sur le disque ;
- l'onglet « Soldes réels » affiche les soldes de la plateforme.

Commencez par de très petites quantités pour vérifier le comportement de votre
plateforme (quantité minimale, frais, précision).

### Actions, ETF, forex, matières premières en réel

Le logiciel sert à l'analyse, au calcul de la taille de position et au
journal ; **l'ordre se passe chez votre courtier** (Boursorama, Degiro,
Interactive Brokers, MetaTrader 5…). Chaque courtier a sa propre API, avec ses
contraintes d'agrément et de sécurité : un connecteur se développe courtier par
courtier, sur demande.

## Analyse par l'IA locale

Le bouton « Analyser l'instrument affiché » envoie à Ollama un résumé chiffré
(cours, moyennes mobiles, RSI, MACD, Bollinger, ATR, plus hauts et plus bas)
et affiche la lecture de Qwen3 : tendance, niveaux clés, scénarios avec
invalidation, risques. L'IA ne reçoit pas vos positions et ne peut pas passer
d'ordre.

Prérequis : Ollama installé et un modèle téléchargé, voir
[`../INSTALL-IA-LOCALE.md`](../INSTALL-IA-LOCALE.md). Le logiciel utilise le
premier modèle `qwen3` trouvé ; `OLLAMA_MODELE` permet d'en imposer un autre.

## Configuration

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `TRADING_CAPITAL_PAPIER` | `10000` | Capital fictif à la création du compte |
| `TRADING_FRAIS_PAPIER_PCT` | `0.1` | Frais simulés, en % du montant |
| `TRADING_LEVIER_MAX_PAPIER` | `1` | Exposition maximale / valeur du compte |
| `TRADING_DB` | `trading\donnees\trading.db` | Base SQLite (compte, ordres, alertes) |
| `OLLAMA_URL` | `http://127.0.0.1:11434` | Adresse d'Ollama |
| `OLLAMA_MODELE` | premier `qwen3` installé | Modèle utilisé pour l'analyse |
| `TRADING_REEL` | absent | `1` pour autoriser les ordres réels crypto |
| `CCXT_PLATEFORME` | `binance` | Plateforme crypto (données et ordres réels) |
| `CCXT_CLE`, `CCXT_SECRET` | absents | Clés d'API de la plateforme |

Pour repartir d'un compte papier neuf : fermer le logiciel, renommer
`trading\donnees\trading.db`, relancer.

## Architecture

```text
trading/
├── lancer.ps1              lanceur Windows (venv, dépendances, serveur)
├── app/
│   ├── main.py             API FastAPI + page web
│   ├── sources/            données : Yahoo, ccxt, démo ; cache de 30 s
│   ├── indicateurs.py      SMA, EMA, RSI, MACD, Bollinger, ATR (Python pur)
│   ├── risque.py           taille de position
│   ├── courtiers/papier.py simulation et comptabilité des positions
│   ├── courtiers/reel.py   ordres réels crypto, avec confirmation
│   ├── analyse_ia.py       résumé technique + appel à Ollama
│   ├── stockage.py         SQLite
│   └── static/             interface (HTML, CSS, JS, Lightweight Charts)
└── tests/                  pytest, sans réseau (source démo, Ollama simulé)
```

La bibliothèque de graphiques TradingView Lightweight Charts™ 4.2.3 est
embarquée dans `app/static/vendor/` (licence Apache 2.0) : l'interface ne
dépend d'aucun CDN.

## Tests

```bash
cd trading
python -m pip install -r requirements-dev.txt
python -m pytest tests -q
```

Les tests n'utilisent pas le réseau : ils s'appuient sur la source de
démonstration et simulent Ollama.

## Avertissement

Outil d'aide à la décision. Ni le logiciel ni l'analyse de l'IA ne constituent
un conseil en investissement. Le trading comporte un risque de perte en
capital ; les produits à effet de levier peuvent faire perdre plus que la mise.
