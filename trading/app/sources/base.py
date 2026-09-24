"""Types communs à toutes les sources de données de marché."""

from dataclasses import dataclass

MARCHES = ("actions", "etf", "forex", "matieres", "crypto", "demo")

# Unités de temps proposées dans l'interface.
UNITES = ("5m", "15m", "1h", "4h", "1d", "1wk")

# Durée d'une bougie en secondes, pour la source de démonstration.
SECONDES = {"5m": 300, "15m": 900, "1h": 3600, "4h": 14_400, "1d": 86_400, "1wk": 604_800}


class ErreurDonnees(Exception):
    """La source n'a pas pu fournir de cours (symbole inconnu, réseau…)."""


@dataclass(frozen=True)
class Bougie:
    t: int  # horodatage Unix de l'ouverture, en secondes
    o: float
    h: float
    l: float  # noqa: E741 — notation OHLC standard
    c: float
    v: float


def verifier(marche: str, unite: str) -> None:
    if marche not in MARCHES:
        raise ValueError(f"Marché inconnu : {marche}. Choix : {', '.join(MARCHES)}.")
    if unite not in UNITES:
        raise ValueError(f"Unité inconnue : {unite}. Choix : {', '.join(UNITES)}.")
