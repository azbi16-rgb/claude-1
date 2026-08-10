# Routine de signaux XAUUSD — tendance mineure (SMC)

Une **routine planifiée** se réveille toutes les 4 heures, collecte des données
fraîches sur l'or, lit la structure selon la théorie de Dow et les *Smart Money
Concepts*, puis publie un setup **conditionnel** sur la tendance mineure. Elle
consigne chaque passage dans ce dossier.

Ce n'est pas un conseil financier ni une prédiction : c'est un cadre de
décision. L'exécution et le risque restent à l'opérateur.

## Cadence

| Élément | Valeur |
| --- | --- |
| Fréquence | toutes les 4 h, calée sur la minute de création |
| Session | une session neuve à chaque tir (aucune mémoire de la précédente) |
| Notification | *push* à la fin de chaque tir |
| Branche d'écriture | `claude/xauusd-trading-signals-routine-10auw3` |

La mémoire de la routine, ce sont les fichiers ci-dessous : c'est la seule chose
qui survit d'un tir au suivant.

## Les trois tendances

Découpage de Dow, transposé aux horizons du trader :

| Tendance | Horizon | Source de la lecture |
| --- | --- | --- |
| Primaire | semaines à mois | historique hebdomadaire/mensuel XAUUSD |
| Intermédiaire | jours | sommets et creux successifs en journalier |
| **Mineure** | heures | série H4 reconstruite par la routine (voir plus bas) |

La routine **tranche sur la mineure**, mais refuse un setup mineur qui combat
l'intermédiaire sans signal de retournement caractérisé (*CHoCH* suivi d'un
*BOS*). Une tendance mineure contre-tendance donne au mieux un trade réduit,
signalé comme tel dans le score.

## Sources de données

L'environnement d'exécution ne dispose **ni de MetaTrader 5 ni de
TradingView** : ces MCP ne sont pas connectés ici. La routine les utilise en
priorité s'ils apparaissent un jour, et retombe sinon sur la chaîne suivante,
vérifiée le 2026-08-10 :

| Donnée | Outil | État |
| --- | --- | --- |
| Spot XAUUSD live | `Alpha_Vantage · GOLD_SILVER_SPOT` (`symbol=XAU`) | disponible |
| Historique quotidien / hebdo / mensuel | `Alpha_Vantage · GOLD_SILVER_HISTORY` | disponible |
| Cotation future or (plus haut / plus bas du jour, moyennes 50 et 200) | `FMP · commodity · commodities-quote` (`GCUSD`) | disponible |
| Bougies intraday XAUUSD (H4, H1, M15) | `FMP · chart`, `FMP · forex`, `Alpha_Vantage · FX_INTRADAY`, `TIME_SERIES_INTRADAY` | **refusé** — abonnement insuffisant |

Aucune bougie intraday n'est donc accessible en lecture directe. La routine
contourne le problème en **construisant elle-même sa série** : à chaque tir elle
ajoute une ligne à `serie-h4.csv`. Six lignes par jour, soit exactement le pas
H4. Au bout de quelques jours, la série suffit à lire des sommets et des creux
mineurs ; avant cela, la routine le dit et réduit son score de confiance.

## Fichiers

### `serie-h4.csv`

Une ligne par tir, la plus ancienne en haut. Séparateur virgule, en-tête inclus.

```csv
horodatage_utc,spot_xau,gc_dernier,gc_plus_haut_jour,gc_plus_bas_jour,structure_mineure
2026-08-10T08:00:00Z,4348.20,4411.10,4421.20,4373.90,indetermine
```

`structure_mineure` vaut `haussiere`, `baissiere` ou `indetermine` — la lecture
Dow faite par la routine au moment du tir, conservée pour repérer les
retournements a posteriori.

### `journal/AAAA-MM-JJ.md`

Un bloc par tir : le snapshot horodaté, la lecture des trois tendances, le setup
conditionnel (biais, zone d'entrée, invalidation, stop, objectifs, R:R) et le
score de confiance sur 100. Un fichier par jour.

## Limites assumées

- **Le spot est échantillonné, pas continu.** Entre deux tirs, un balayage de
  liquidité peut passer inaperçu ; le plus haut et le plus bas du jour du future
  `GCUSD` servent de garde-fou, sans dire *quand* ils ont été touchés.
- **Le future n'est pas le spot.** `GCUSD` cote quelques dizaines de dollars
  au-dessus du spot XAUUSD (base de portage). Ses extrêmes servent à la
  structure, jamais à fixer un stop : les niveaux exécutables sont exprimés en
  spot.
- **Les trois premiers jours sont aveugles** sur la tendance mineure, le temps
  que la série se remplisse.

## Piloter la routine

Le déclencheur se gère depuis une session Claude : demander la liste des
routines, mettre en pause, changer la cadence ou supprimer. Rien à installer
côté machine.
