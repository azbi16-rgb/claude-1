# SMC_SCAN_D1_ARME — scanner de POI Daily armés (MetaTrader 5)

Indicateur MT5 **en lecture seule** : il parcourt toute la cote du broker et
signale les symboles dont le POI Daily est déjà armé. Aucun ordre n'est jamais
envoyé.

Fichier : `SMC_SCAN_D1_ARME.mq5` → à copier dans
`MQL5/Indicators/` du terminal, puis compiler dans MetaEditor (F7).

## États

Du plus froid au plus chaud. L'ordre **est** la hiérarchie : il pilote le tri.

| État | Signification |
| --- | --- |
| `AUCUN POI` | rien d'exploitable en D1 |
| `APPROCHE` | POI valide, prix pas encore dedans, des portes fermées |
| `DANS/NON` | le prix **est** dans le POI mais une porte est fermée |
| `PRET` | P1–P4 ouvertes + R:R valide, **prix pas encore dans le POI** |
| `ARME` | idem, prix dans le POI, il ne manque que le déclencheur H4/H1 |
| `DECLENCHE` | les 5 portes ouvertes |

`PRET` est la nouveauté : un plan complet qui n'attend que la venue du prix.
La colonne `dATR` dit à quelle distance.

## Les cinq portes

| Porte | Condition |
| --- | --- |
| P1 | biais W1 dans le sens du trade |
| P2 | IDM D1 du côté du trade balayé |
| P3 | POI non mitigé, avec imbalance |
| P4 | le POI lui-même du bon côté du dealing range D1 |
| P5 | déclencheur H4 ou H1 de moins de `InpTriggerMaxAge` bougies |

Plus : R:R après spread ≥ `InpMinRR`, spread ≤ `InpMaxSpreadATR` × ATR, et le
veto anti-spike sur Boom / Crash / DEX / Skew Step.

## Correctifs de la version 1.10

### Blocage de l'historique (le plus important)

Trois situations étaient confondues sous un seul message « chargement » :

- **série non synchronisée** → la donnée arrive, on repasse. Seul cas qui
  consomme un essai.
- **série synchronisée mais courte** → le broker n'a pas plus d'historique et
  n'en aura pas demain. Verdict immédiat, plus d'attente inutile.
- **D1 trop court** → la seule série obligatoire manque, aucun verdict.

Le plancher unique de 60 bougies sur les quatre timeframes excluait
définitivement tout symbole de moins de ~14 mois : le catalogue actions
(plafonné à 236 bougies D1, donc ~50 bougies W1) et les synthétiques récents.
Sur un scan réel, **336 symboles sur 600** étaient bloqués, tous par ce seul
critère. Les seuils sont désormais réglables par timeframe
(`InpMinBarsD1/W1/H4/H1`), et W1 / H4 / H1 sont **facultatifs** : trop courts,
le symbole est quand même analysé et la porte concernée l'annonce
(`P1(W1 39b)`, `P5(LTF indispo)`).

### Condamnation définitive

Le compteur d'essais n'était jamais remis à zéro. Un symbole ayant dépassé le
plafond restait `NODATA` pour toujours, même une fois l'historique arrivé ; un
symbole ayant connu une coupure réseau perdait ses essais à vie. Le compteur
est maintenant remis à zéro dès que les séries sont synchronisées.

### Alertes perdues

L'ancien étranglement à une alerte toutes les 5 secondes s'appliquait alors que
dix symboles sont traités dans la même seconde : les alertes suivantes étaient
perdues, et définitivement, puisque `prevState` avait déjà été mis à jour — la
transition ne se reproduisait jamais. Les transitions d'un même réveil sont
maintenant mises en file et partent ensemble.

De plus, une alerte ne se déclenche plus sur la simple **arrivée des données** :
`prevState` reste à −1 tant qu'aucune porte n'a été évaluée.

### Contexte de timeframe qui fuyait entre symboles

Les contextes W1 / H4 / H1 sont globaux. Renoncer à analyser un timeframe sans
le remettre à zéro aurait fait répondre la porte P1 sur la tendance W1 du
symbole **précédent**. `ResetTFCtx` est appelé sur tous les chemins.

### Cibles W1 jamais utilisées

Les hauts et bas **faibles** W1 étaient poussés dans la liste de cibles… mais
calculés uniquement en mode complet, dont W1 est exclu. Ils valaient donc
toujours zéro et disparaissaient en silence, privant de cible des plans
valides. Ils sont maintenant calculés dans les deux modes.

### Classement

Le tri se faisait au R:R pour tout le monde. Or le R:R croît mécaniquement avec
la distance de la cible **et** avec la finesse de la zone, qui rabat le stop sur
son plancher `InpSLMinATR`. Le tableau récompensait donc l'inaccessible : une
zone à 24 ATR affichait un R:R de 9,6 et trônait au-dessus d'un plan complet à
3 ATR. Le critère dépend désormais de l'état :

- prix **dans** le POI → la qualité tranche (R:R, puis distance) ;
- `PRET` → la distance tranche (puis R:R) ;
- `APPROCHE` → le nombre de portes ouvertes, puis la distance.

Le tri est aussi calculé **une seule fois** par rendu, sur un ordre conservé
d'un rendu à l'autre (tri par insertion, quasi linéaire), au lieu de deux tris
à bulles complets — un pour l'écran, un pour le fichier.

### Messages qui affirmaient plus qu'ils ne savaient

- `P4(50% ZONE MORTE)` s'affichait quand il n'y avait **pas de dealing range du
  tout** : 50 % est la valeur de repli de `PosOfLevel`, pas une mesure. Devient
  `P4(pas de range D1)`.
- `P1` ne distinguait pas un désaccord du marché d'une W1 illisible ou sans
  tendance établie. Trois messages distincts désormais.
- La colonne `MANQUE` restait vide sur certains chemins au lieu d'afficher `-`.

### Travail mort supprimé

- `BreakAfter()` / `Zone.sBreak` : calculés pour chaque zone, jamais relus.
- `Zone.posOK` : recalculait exactement la porte P4, jamais relu.
  `PosOKFor()` n'a plus qu'un seul appelant — la porte elle-même.
- `CalcLots()` était appelé pour les **deux** sens de chaque symbole, soit ~14
  appels API par symbole, et son résultat n'était jamais affiché. Il n'est plus
  appelé que pour le sens retenu, et les colonnes `LOTS`, `RISQUE` et `SLatr`
  sont écrites dans le fichier.
- Le fichier n'est plus réécrit toutes les 3 secondes mais en fin de cycle, ou
  toutes les `InpWriteEverySec` secondes.

### Liquidité derrière le POI — désormais optionnelle

`SetLiquidityBehind()` remplissait quatre champs que personne ne lisait, alors
que l'en-tête promet un « SL dégageant la liquidité intacte ». Le niveau trouvé
peut maintenant alimenter le placement du stop, aux côtés de l'IDM et des
EQH/EQL — mais **sous l'option `InpSLClearSwing`, désactivée par défaut**.

Raison : ce n'est pas un nettoyage, c'est un changement de stratégie. Mesuré
sur un scan réel, le stop s'élargit d'un facteur 3 et le R:R suit
(GBPSGD : SL 1.70661 → 1.69849, R:R 5.82 → 1.79), ce qui fait sortir des plans
de l'état `PRET`. Le stop est plus sûr, mais le choix appartient au
propriétaire de la stratégie, pas au correctif.

### Divers

- Colonnes élargies : `%-14s` tronquait « USDJPY RSI Trend Down Index » (27
  caractères) et `Breaker` débordait, ce qui décalait une ligne sur deux.
- Nouvelle colonne `PORTES` (`4/5`).
- À état égal, l'achat n'est plus privilégié par simple ordre du code : on
  départage sur les portes ouvertes, puis le R:R, puis la distance.
- Le volume minimum qui force un risque supérieur à celui demandé est signalé
  dans le fichier (`[volume_min -> risque reel 3.42%]`).

## Version 1.11 — ce que le premier scan réel a corrigé

Le premier scan avec la 1.10 a révélé deux défauts introduits par la 1.10
elle-même. Ils sont corrigés.

### Le veto anti-spike était inversé (grave)

La 1.10 comparait les noms en majuscules pour résister aux renommages du
broker. Mais **`"INDEX"` contient `"DEX"`**, et tous les synthétiques Deriv
finissent par « Index ». La branche DEX captait donc les noms avant la règle
Skew et appliquait la règle inverse :

| Symbole | Origine (correct) | v1.10 | v1.11 |
| --- | --- | --- | --- |
| `Skew Step Index 4 Down` | +1 | −1 | +1 |
| `Skew Step Index 5 Up` | −1 | +1 | −1 |
| `USDJPY RSI Trend Down Index` | 0 | −1 | 0 |
| `Trek Up Index` | 0 | +1 | 0 |

22 régressions au total sur les noms réels de la cote. Un veto **inversé** est
pire que pas de veto : il autorise précisément le trade que la règle interdit.

`DEX`, `UP` et `DOWN` sont désormais comparés comme des **mots entiers**.
`BOOM` et `CRASH` restent en sous-chaîne : aucun mot courant ne les contient,
et cela tolère les noms accolés. La variante « Skewed Step » reste reconnue.

Un test permanent (`npm test`) échoue si la comparaison redevient une
sous-chaîne.

### Stops élargis sans le dire

Voir « Liquidité derrière le POI » ci-dessus : passé sous option, désactivée
par défaut.

## Version 1.12 — dimensionnement de position faux sur les paires exotiques

Bug **antérieur** à la 1.10, resté invisible tant que `CalcLots()` n'était pas
affiché. En le montrant, la 1.10 l'a mis au jour.

`SYMBOL_TRADE_TICK_VALUE` est déjà exprimé **dans la devise du compte** : le
rapport `tick_value / tick_size` donne donc directement la valeur d'une unité
de prix, conversion comprise. Or le code repliait sur
`SYMBOL_TRADE_CONTRACT_SIZE` dès que le rapport `valUnit / contrat` sortait de
`[0.2 ; 5]` — c'est-à-dire précisément pour toute paire dont la devise de
cotation est loin du dollar.

Sur EURJPY, 645 était remplacé par 100 000, soit un facteur 155 : le taux
USDJPY. Le repli ne corrigeait rien, il **introduisait** l'erreur.

| Symbole | Annoncé | Réel |
| --- | --- | --- |
| EURJPY | 0,01 lot — **41,95 %** | 0,03 lot — 0,81 % |
| AUDJPY | 0,01 lot — **24,44 %** | 0,06 lot — 0,95 % |

Touchait JPY (×155), HKD (×7,8), ZAR (×18), THB, MXN. Les paires cotées en
USD, EUR, CAD, CHF et les synthétiques Deriv étaient justes — leur rapport
restait dans la fourchette.

Conséquence pratique : la plupart des avertissements
`[volume_min -> risque reel …]` de la 1.10 étaient de **fausses alertes**. Ils
ne subsistent que là où le lot minimum contraint réellement.

Le repli est supprimé. Un test échoue s'il revient.

## Point volontairement non tranché

Dans `ScanStructure()`, le commentaire affirme que le niveau à franchir *monte*
sur la mèche de balayage. Or, quand le dernier balayage date de plus de
`SWEEP_WINDOW` bougies, l'extrême est réinitialisé à celui de la bougie
courante, qui peut être **plus bas** que le balayage précédent : le seuil
redescend alors sous un sommet déjà balayé. Cela peut aussi se lire comme un
ré-ancrage volontaire — un balayage très ancien n'engage plus la structure
actuelle.

Trancher déplacerait BOS, CHoCH, IDM, dealing range et POI sur tous les
symboles et tous les timeframes. Le comportement d'origine est donc **conservé
tel quel**, et la question documentée dans le code.

## Réglages conseillés

| Paramètre | Défaut | Note |
| --- | --- | --- |
| `InpMinBarsW1` | 24 | débloque les instruments de moins de 14 mois |
| `InpFilterExclude` | `""` | mettre `micro` supprime les doublons `XXXmicro` |
| `InpShowOnlyHot` | `false` | à `true`, l'écran ne garde que PRET / ARME / DECLENCHE |
| `InpMinRR` | 3.0 | mesuré sur la cible la **plus proche**, pas la finale |
| `InpSLClearSwing` | `false` | à `true`, stops nettement plus larges et R:R plus bas |

## Vérification

MQL5 ne se compile pas hors de MetaEditor. **La compilation dans MetaEditor
reste à faire avant utilisation.** Ce qui est vérifié automatiquement :

- `npm test` — garde-fous sur le source : absence d'accent, comparaison de
  `DEX` par mot entier, aucun envoi d'ordre, remise à zéro du compteur
  d'essais, file d'alertes, seuils d'historique par timeframe.
- Contrôle statique hors dépôt : équilibrage des délimiteurs hors chaînes et
  commentaires, identifiants supprimés, appels non résolus, fonctions et
  paramètres d'entrée inutilisés.

Les fichiers `.mq5` ne contiennent aucun accent : ils sont compilés sous
Windows par un éditeur dont l'encodage par défaut n'est pas UTF-8.
