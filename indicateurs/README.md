# Indicateurs MetaTrader 5

Ce dossier est indépendant du guide d'installation d'IA locale qui occupe le
reste du dépôt. Il héberge l'indicateur MT5 qui produit le rapport Wyckoff
destiné à être relu par Claude.

| Fichier | Rôle |
| --- | --- |
| `MTF_Wyckoff_Exporter_v1.03.mq5` | Analyse Wyckoff multi-timeframe (MN1 → M1), export TXT |
| `validation/valider-detection.py` | Banc de validation de la détection (v1.02 vs v1.03) |

## Installation

1. Copier le `.mq5` dans `MQL5/Indicators/`
2. MetaEditor → Compiler (F7)
3. Glisser l'indicateur sur le graphique du symbole voulu
4. Le rapport est écrit dans `MQL5/Files/Wyckoff_Analysis.txt`

## Pourquoi une v1.03

La v1.02 fonctionnait, mais pas selon Wyckoff. Sous l'étiquette Wyckoff elle
appliquait en réalité un suivi de tendance, et ses détecteurs d'événements se
déclenchaient sur du bruit. Le rapport du 10/08/2026 sur XAUUSD en donnait la
preuve : sept timeframes sur neuf annonçaient un upthrust *simultanément*, et
le H1 était noté haussier alors qu'il cumulait un Buying Climax, un upthrust et
une offre dominante à 99 % du range — la définition même d'un avertissement de
distribution.

Les sept corrections apportées sont détaillées en tête du fichier `.mq5`. Les
plus structurantes :

- **Le trading range est validé, plus déduit.** La v1.02 déclarait « range »
  dès que le déplacement net sur 60 bougies restait sous 3 × ATR(14) : le
  résultat dépendait de `InpRangeWindow`, pas du marché. La v1.03 exige une
  largeur bornée en ATR, au moins deux touches *distinctes* de chaque borne
  (des bougies consécutives comptent pour une seule visite), et l'absence de
  tendance mesurée par `|z| < InpTrendZ` face à la volatilité **réalisée** de
  la même fenêtre. Sinon l'état est `INDETERMINE` et le score vaut 0 :
  l'outil dit qu'il ne sait pas.
- **L'ice et le creek sont des bornes robustes.** Un spring perce l'ice par
  définition. Si la borne est l'extrême brut de la fenêtre, le spring la
  déplace, elle n'est plus touchée qu'une fois et le range s'auto-invalide.
- **Les événements de range n'existent que dans un range.** Spring, upthrust,
  SOS et SOW ne sont plus cherchés en markup/markdown. Les climax restent
  détectés partout : ce sont eux qui arrêtent une tendance.
- **Le test fait la différence.** Un spring non testé passe en surveillance,
  pas en signal. C'est la seule mesure qui sépare proprement le vrai du faux.
- **Le prix de référence vient des bougies, pas du tick.** Si le flux de ticks
  du terminal se fige, `SYMBOL_BID` reste bloqué pendant que l'historique
  avance, et plans comme distances de confluence sont calculés contre un prix
  faux. Observé le 10/08/2026 : Bid figé à 4337,44 pendant 36 minutes alors que
  les bougies M1 montaient à 4394,98 — 57 points d'écart, qui inversaient le
  signe de 3 zones de confluence sur 4. L'écart est désormais signalé en tête
  de rapport, avec un diagnostic du terminal (symbole dans le Market Watch,
  connexion, mode de trading, âge du dernier tick) pour pointer la cause.
- **La fenêtre d'analyse est plafonnée en calendaire.** 60 bougies ne veulent
  pas dire la même chose partout : en MN1 cela faisait cinq ans, pour un
  timeframe qui pèse 2,00 sur une somme de poids de 8,85 — soit plus de 40 % de
  la masse du score, avec un horizon qui n'est pas celui d'un trade H1.
  `InpMaxLookbackDays` (730 par défaut) borne la fenêtre ; seul le MN1 est
  concerné, qui passe de 60 à 24 bougies. La dominance du volume suit la même
  fenêtre.
- **Les événements priment sur l'antériorité.** Le mouvement qui précède un
  range n'est qu'un a priori. Ce qui distingue une re-accumulation d'une
  distribution, ce sont les événements *dedans* : un spring au plancher signe
  une absorption. Observé le 10/08/2026 : un M30 étiqueté « DISTRIBUTION
  potentielle » contenait un spring à 4313,47 et son prix venait de franchir
  le creek — la séquence exacte d'une re-accumulation, lue à l'envers.
- **Un range que le prix a quitté ne donne pas de signal.** Le rapport annonçait
  simultanément « RANGE VALIDE » et « le range est CASSÉ ». Tant qu'aucune
  clôture ne confirme la cassure (SOS/SOW), la lecture directionnelle du range
  est suspendue et aucun setup n'en est tiré.

## Banc de validation

Un code qui compile ne prouve pas qu'un détecteur détecte la bonne chose. Le
banc porte la logique des deux versions en Python et les confronte à des
marchés dont on connaît la réponse.

```bash
python3 indicateurs/validation/valider-detection.py
```

Résultats sur 200 cas par mesure (code de sortie 0 si tout passe) :

| Marché de référence | Mesure | v1.02 | v1.03 |
| --- | --- | --- | --- |
| Tendance haussière pure | upthrusts détectés | **189/200** | **0/200** |
| Range avec un vrai spring | spring détecté | 199/200 | 188/200 |
| Range avec un vrai spring | test confirmé | non cherché | **184/200** |
| Même range sans spring | faux springs | **125/200** | 38/200 |
| Même range sans spring | faux tests confirmés | non cherché | **0/200** |
| Marche aléatoire | tendance déclarée | 84/200 | 24/200 |
| Marche aléatoire | springs | 121/200 | 10/200 |
| Marche aléatoire | upthrusts | 110/200 | 18/200 |
| Range **après hausse** avec spring | classé re-accumulation | non géré | **179/200** |

La ligne décisive est celle du **test** : 184/200 sur de vrais springs, 0/200
sur du bruit. C'est ce contraste qui justifie l'écart de score entre un spring
testé (+1.50) et un spring non testé (+0.60), et le fait qu'un spring non testé
ne déclenche aucune entrée.

Modifier un seuil du `.mq5` implique de relancer ce banc et de mettre à jour
les chiffres cités dans les commentaires du code.

## Limites assumées et connues

- Le **tick volume** de MT5 n'est pas du volume échangé. Fiable en tendance,
  à relativiser le week-end et sur les séances écourtées (celles-ci sont
  désormais écartées du calcul de la moyenne).
- Le *measured move* projette la largeur du range. Le vrai comptage Wyckoff se
  fait en point & figure, hors de portée d'un indicateur en bougies.
- Les marchés de référence du banc sont synthétiques. Ils prouvent qu'un
  détecteur ne se déclenche pas sur du bruit et se déclenche sur une structure
  connue ; ils ne remplacent pas un backtest sur données réelles.
- L'état bascule sur un seuil (`|z|` contre `InpTrendZ`). Deux bougies peuvent
  suffire à faire passer un timeframe de `MARKUP` à `RANGE`. Le rapport signale
  désormais `[PROCHE DU SEUIL]` quand `|z|` est à moins de 0,20 du seuil, mais
  aucune hystérésis n'est appliquée.
