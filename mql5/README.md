# SMC_AZBI — indicateur MetaTrader 5

Indicateur MQL5 d'analyse Smart Money Concepts multi-timeframe. Il n'envoie
aucun ordre : il lit le marché et écrit un rapport `SMC_AZBI.txt` destiné à être
relu par Claude.

## Version 1.04 — plans par échelle et tendance par classe

### Un plan par timeframe

La v1.03 ne produisait qu'un seul couple de plans (achat / vente), bâti sur le
POI le plus proche parmi D1, H4 et H1. Une entrée journalière et une entrée
horaire s'y trouvaient donc mélangées, et l'échelle mensuelle n'était jamais
tradée.

La v1.04 produit un plan complet **pour chaque échelle de travail** :

| Échelle | Classe | TF directeur (porte P1) | Déclencheurs (porte P5) |
| --- | --- | --- | --- |
| MN1 | MAJOR | MN1 (aucun TF au-dessus) | D1 / H4 |
| W1 | MAJOR | MN1 | H4 / H1 |
| D1 | MAJOR | W1 | H4 / H1 |
| H4 | MEDIUM | D1 | H1 / M15 |

Chaque plan est autonome : POI, dealing range, ATR, IDM et position
premium/discount proviennent de **son** timeframe, et de lui seul.

Les portes P1 et P5 deviennent relatives à l'échelle du plan. Auparavant elles
étaient figées sur D1 (biais) et M15/M5 (confirmation) : exiger un CHoCH M15
pour valider une entrée mensuelle fermait la porte en permanence, ou l'ouvrait
sur du bruit.

Les échelles MINOR (M30 à M1) ne portent aucun plan. Elles restent analysées et
servent de déclencheur.

### Tendance par classe

La tendance est agrégée par poids structurel :

| Classe | Timeframes | Rôle |
| --- | --- | --- |
| MAJOR | MN1, W1, D1 | biais de fond |
| MEDIUM | H4, H1 | contexte de swing |
| MINOR | M30, M15, M5, M1 | déclenchement |

Une classe n'a de tendance que si **aucun** de ses timeframes ne la contredit.
Deux échelles de même poids en sens opposés ne se moyennent pas : c'est un
`CONFLIT INTERNE`, lu comme une absence de biais. Même logique que les portes,
qui restent binaires et non compensatoires.

L'alignement des trois classes est rappelé sous chaque plan, en clair comme une
**information et non comme une sixième porte**.

### Conséquences sur les cibles

- L'échelle de cibles est alimentée par MN1 et W1 en plus de D1/H4/H1. Sans
  cela, un plan mensuel n'avait aucune liquidité opposée à sa mesure.
- Le cap structurel (au-delà duquel viser supposerait un retournement) est pris
  sur l'extrême FORT du timeframe du plan, à défaut sur celui du TF directeur,
  au lieu du D1 en dur.

## Installation

Copier `SMC_AZBI.mq5` dans `MQL5/Indicators` du terminal, compiler avec
MetaEditor, puis appliquer l'indicateur au graphique du symbole voulu. Le
rapport est écrit dans `MQL5/Files/SMC_AZBI.txt` (ou dans le dossier commun si
`InpUseCommonFolder` est activé).

Le fichier est volontairement **sans accents** : il est compilé pour Windows et
lu par un terminal dont l'encodage par défaut n'est pas UTF-8.
