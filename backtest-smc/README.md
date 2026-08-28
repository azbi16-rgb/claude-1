# Backtest SMC pur — XAUUSD, M5, ratio 1:1

Système Python pour tester honnêtement un modèle **Smart Money Concepts** sur
l'or, en cinq minutes, avec un objectif placé à exactement un pour un.

L'ambition n'est pas de produire une belle courbe : c'est de savoir si le
modèle a un avantage réel, et de refuser de conclure quand les chiffres ne le
permettent pas.

## Le modèle testé

Aucun indicateur. Quatre étapes, dans cet ordre :

1. **Balayage** — le prix dépasse un extremum antérieur, là où dorment les
   stops, puis **clôture à l'intérieur**. Le dépassement servait à remplir des
   ordres, pas à poursuivre.
2. **Changement de caractère** — dans les barres qui suivent, la structure se
   retourne par une clôture au-delà du swing opposé (CHoCH).
3. **Zone** — on identifie l'origine de l'impulsion de retournement : order
   block, à défaut fair value gap.
4. **Ordre** — ordre limite dans la zone, stop derrière l'extremum du
   balayage, objectif à exactement 1 R.

Filtres : session de Londres et de New York, biais de structure H1, prime /
décote, bornes sur la distance de stop.

## Installation

```bash
pip install -r requirements.txt
```

## Utilisation

```bash
# Contrôler la qualité d'un fichier avant toute chose
python -m smc.cli verifier --donnees XAUUSD_M5.csv

# Backtest complet
python -m smc.cli backtest --donnees XAUUSD_M5.csv --sortie resultats/

# Avec résolution des barres ambiguës à la minute (le plus honnête)
python -m smc.cli backtest --donnees XAUUSD_M5.csv --m1 XAUUSD_M1.csv --intrabar

# Sensibilité à un paramètre
python -m smc.cli balayage --donnees XAUUSD_M5.csv \
  --parametre buffer_sl --valeurs 0.1,0.2,0.3,0.5
```

Le code de retour vaut `0` si le modèle franchit tous les critères
statistiques, `1` sinon — utilisable dans un script.

### Données

Formats reconnus automatiquement : export MetaTrader (`<DATE>`, `<TIME>`,
`<OPEN>`…), Dukascopy, TradingView, ou tout CSV avec une colonne temporelle et
`open`, `high`, `low`, `close`. Une colonne `spread` est utilisée si elle
existe, en points ou en dollars — la conversion est automatique.

**Les prix sont supposés être des BID**, convention MetaTrader.

Sans fichier réel, on peut générer une série de test :

```bash
python outils/generer_donnees.py --sortie donnees/synthetique_M5.csv --jours 400
```

Ces données sont du **bruit**. Elles valident le moteur, jamais la stratégie.

## Ce qui rend ce backtest honnête

### Aucune information future

Chaque objet détecté porte l'indice de la barre à partir de laquelle il est
*connaissable*. Un swing validé par deux barres à sa droite existe à l'indice
`i` mais n'est visible qu'à `i + 2`. Un ordre né à la clôture de la barre `i`
n'est éligible qu'à `i + 1`.

Ce n'est pas qu'une intention : `tests/test_integrite.py` rejoue chaque
décision sur une série **tronquée juste après la barre qui l'a produite** et
exige un ordre identique au centime près. C'est la seule preuve qui vaille.

### La mécanique réelle du courtier

Les données sont des bid, `ask = bid + spread`. Un achat s'ouvre à l'ask et se
ferme au bid ; une vente l'inverse. Un `BUY LIMIT` à *P* se déclenche quand
`ask ≤ P`, donc quand `bid ≤ P − spread`. Le stop d'une vente part quand
`ask ≥ stop`, donc plus tôt que ne le laisse croire le graphique.

Conséquence voulue : **le spread ne se paie pas en dollars sur le résultat, il
se paie en probabilité.** Un gain rapporte 1 R, une perte coûte 1 R, mais le
marché doit parcourir une distance plus grande pour atteindre l'objectif que
pour atteindre le stop.

### Le chiffre que personne n'affiche

Pour une entrée dépourvue d'information, avec un stop à distance *R* et un
spread *s*, la probabilité d'atteindre l'objectif avant le stop vaut :

```text
p = (R − s) / 2R
```

Avec un stop de 2,00 $ et un spread de 0,40 $ sur l'once : **40 %**, pas 50 %.
Le rapport affiche ce taux à côté du taux d'équilibre. Toute la valeur de la
lecture SMC tient dans l'écart entre les deux.

Cette formule est vérifiée d'un second chemin, indépendant : des milliers
d'entrées tirées au sort passées dans le moteur. Les deux concordent à moins de
six points, et un test échoue si ce n'est plus le cas.

### Les barres ambiguës sont comptées

Quand une barre de cinq minutes touche le stop *et* l'objectif, l'ordre des
événements est inconnu. Trois politiques :

| Politique | Comportement |
| --- | --- |
| `pessimiste` (défaut) | le stop l'emporte |
| `intrabar` | rejoue la barre à la minute, avec un fichier M1 |
| `optimiste` | l'objectif l'emporte — pour mesurer l'écart, jamais pour conclure |

Le rapport indique la part des sorties concernées. Au-delà de 25 %, le verdict
le signale : le résultat dépend alors d'une convention plus que du marché.

### Un verdict qui refuse de conclure

Le rapport se termine par une liste de verrous. Chacun bloque :

- moins de 100 trades ;
- espérance négative ;
- taux de réussite sous le seuil d'équilibre ;
- p-value supérieure à 5 % ;
- borne basse de l'intervalle de confiance sous le seuil d'équilibre ;
- plus de 25 % de sorties sur barre ambiguë ;
- modèle non distinguable d'entrées tirées au sort ;
- majorité de sous-périodes perdantes.

### Contrôles de robustesse

- **Analyse glissante** — six tranches d'effectif égal, pour voir si
  l'avantage tient dans le temps.
- **Monte-Carlo** — 5 000 rééchantillonnages de l'ordre des trades. Donne le
  drawdown au 95e centile et la plus longue série de pertes à prévoir.
- **Témoin aléatoire** — mêmes stops, mêmes sessions, même ratio, mais un
  moment et un sens tirés au sort. Isole exactement ce que la lecture apporte.

## Frictions modélisées

| Élément | Défaut | Détail |
| --- | --- | --- |
| Spread | 0,25 $ | variable si la colonne existe |
| Commission | 7 $ / lot | aller-retour |
| Slippage | 0,10 $ | sur les stops seulement, pas sur les limites |
| Portage | −6 / +2 $ par lot | triplé le mercredi soir |
| Gaps | oui | un stop emporté sort au prix d'ouverture |
| Taille minimale | 0,01 lot | un ordre trop petit est annulé et compté |

## Organisation

| Module | Rôle |
| --- | --- |
| `smc/config.py` | tous les paramètres, explicites |
| `smc/data.py` | chargement, contrôle qualité, agrégation causale |
| `smc/structure.py` | swings, BOS, CHoCH, biais H1 |
| `smc/liquidity.py` | pools de liquidité et balayages |
| `smc/zones.py` | order blocks et fair value gaps |
| `smc/signals.py` | assemblage du setup, génération des ordres |
| `smc/engine.py` | exécution avec les frictions réelles |
| `smc/metrics.py` | performance et tests de significativité |
| `smc/robustness.py` | glissant, Monte-Carlo, témoin |
| `smc/report.py` | rapport, CSV, JSON |

La séparation entre `signals` et `engine` est la garantie principale : la
décision ne voit jamais les barres qui suivent, et l'exécution ne connaît rien
au modèle.

## Tests

```bash
python -m pytest tests/ -q
```

123 tests. Les plus importants :

- `test_integrite.py` — absence d'information future, prouvée par
  re-simulation ; sur du bruit pur l'espérance doit être négative ;
- `test_engine.py` — chaque prix d'exécution vérifié à la main ;
- `test_metrics.py` — loi binomiale et intervalle de Wilson contre des
  valeurs de référence.

## Limites

- Un seul trade à la fois, pas de position partielle ni de déplacement du stop.
- Le modèle est **une** lecture SMC parmi d'autres. Un résultat négatif
  condamne cette lecture-là, sur cette période-là, avec ces frais-là.
- Sur données synthétiques, aucune conclusion sur la stratégie n'est possible :
  le bruit ne contient rien à trouver.
- Un backtest reste une reconstitution. Ce qu'il produit de plus utile n'est
  pas un rendement, c'est un ordre de grandeur du drawdown à supporter.
