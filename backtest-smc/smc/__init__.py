"""Backtest d'un modele Smart Money Concepts pur sur XAUUSD en M5, ratio 1:1.

Le paquet est organise en couches independantes :

    config      parametres explicites du test
    data        chargement et controle qualite des donnees
    structure   swings, cassures de structure (BOS / CHoCH)
    liquidity   pools de liquidite et balayages
    zones       order blocks et fair value gaps
    signals     assemblage du setup et generation des ordres
    engine      execution avec les frictions reelles du marche
    metrics     performance et tests de significativite
    robustness  analyse glissante, Monte-Carlo, temoin aleatoire
    report      rapport, export CSV et JSON

La separation entre `signals` et `engine` est la garantie principale du
systeme : la decision ne voit jamais les barres qui suivent, et l'execution
ne connait rien au modele.
"""

from .config import (
    ConfigBacktest,
    Couts,
    Instrument,
    ParamsSMC,
    Risque,
    Sessions,
)
from .data import Serie, charger_ohlcv, vers_serie
from .engine import MoteurBacktest, ResultatBacktest, Trade, lancer_backtest
from .metrics import Statistiques, calculer_statistiques
from .report import exporter_json, exporter_trades, rapport_texte
from .robustness import analyser_robustesse, monte_carlo, temoin_aleatoire, walk_forward
from .signals import GenerateurSignaux, OrdreProjete

__version__ = "1.0.0"

__all__ = [
    "ConfigBacktest",
    "Couts",
    "Instrument",
    "ParamsSMC",
    "Risque",
    "Sessions",
    "Serie",
    "charger_ohlcv",
    "vers_serie",
    "MoteurBacktest",
    "ResultatBacktest",
    "Trade",
    "lancer_backtest",
    "Statistiques",
    "calculer_statistiques",
    "GenerateurSignaux",
    "OrdreProjete",
    "rapport_texte",
    "exporter_trades",
    "exporter_json",
    "analyser_robustesse",
    "walk_forward",
    "monte_carlo",
    "temoin_aleatoire",
    "__version__",
]
