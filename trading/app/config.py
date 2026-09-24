"""Configuration, lue exclusivement depuis les variables d'environnement.

Les clés d'API ne sont jamais écrites dans un fichier du dépôt.
"""

import os
from dataclasses import dataclass
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent


def _float(nom: str, defaut: float) -> float:
    valeur = os.environ.get(nom)
    return float(valeur) if valeur else defaut


@dataclass(frozen=True)
class Config:
    base_de_donnees: Path
    capital_papier: float
    frais_papier_pct: float
    levier_max_papier: float
    ollama_url: str
    ollama_modele: str
    reel_active: bool
    ccxt_plateforme: str
    ccxt_cle: str
    ccxt_secret: str

    @property
    def reel_configure(self) -> bool:
        return self.reel_active and bool(self.ccxt_cle and self.ccxt_secret)


def charger() -> Config:
    return Config(
        base_de_donnees=Path(
            os.environ.get("TRADING_DB", RACINE / "donnees" / "trading.db")
        ),
        capital_papier=_float("TRADING_CAPITAL_PAPIER", 10_000.0),
        frais_papier_pct=_float("TRADING_FRAIS_PAPIER_PCT", 0.1),
        levier_max_papier=_float("TRADING_LEVIER_MAX_PAPIER", 1.0),
        ollama_url=os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434"),
        ollama_modele=os.environ.get("OLLAMA_MODELE", ""),
        reel_active=os.environ.get("TRADING_REEL") == "1",
        ccxt_plateforme=os.environ.get("CCXT_PLATEFORME", "binance"),
        ccxt_cle=os.environ.get("CCXT_CLE", ""),
        ccxt_secret=os.environ.get("CCXT_SECRET", ""),
    )
