"""Point d'entrée unique vers les données de marché, avec un cache court.

Le cache évite de solliciter Yahoo ou la plateforme crypto à chaque
rafraîchissement de l'interface.
"""

import threading
import time
from typing import Callable, Optional

from ..config import charger
from . import crypto, demo, yahoo
from .base import MARCHES, UNITES, Bougie, ErreurDonnees, verifier

__all__ = ["MARCHES", "UNITES", "Bougie", "ErreurDonnees", "charger_bougies", "dernier_prix"]

DUREE_CACHE = 30  # secondes

_cache: dict[tuple[str, str, str], tuple[float, list[Bougie]]] = {}
_verrou = threading.Lock()


def _source(marche: str, symbole: str, unite: str) -> list[Bougie]:
    if marche == "demo":
        return demo.bougies(symbole, unite)
    if marche == "crypto":
        return crypto.bougies(symbole, unite, charger().ccxt_plateforme)
    return yahoo.bougies(marche, symbole, unite)


def charger_bougies(
    marche: str,
    symbole: str,
    unite: str,
    source: Optional[Callable[[str, str, str], list[Bougie]]] = None,
) -> list[Bougie]:
    verifier(marche, unite)
    if not symbole.strip():
        raise ValueError("Symbole vide.")
    cle = (marche, symbole.strip().upper(), unite)
    with _verrou:
        entree = _cache.get(cle)
        if entree and time.monotonic() - entree[0] < DUREE_CACHE:
            return entree[1]
    resultat = (source or _source)(*cle)
    with _verrou:
        _cache[cle] = (time.monotonic(), resultat)
    return resultat


def dernier_prix(marche: str, symbole: str) -> float:
    """Dernier cours connu : clôture de la bougie la plus récente en 5 minutes.

    Le forex et les matières premières passent aussi par ici : pour eux, « 5m »
    donne un prix plus frais que la bougie journalière.
    """
    return charger_bougies(marche, symbole, "5m")[-1].c


def vider_cache() -> None:
    with _verrou:
        _cache.clear()
