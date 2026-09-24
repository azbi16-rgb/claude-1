"""Cryptomonnaies via ccxt : données publiques, sans clé d'API."""

from functools import lru_cache

from .base import Bougie, ErreurDonnees

UNITES_CCXT = {"5m": "5m", "15m": "15m", "1h": "1h", "4h": "4h", "1d": "1d", "1wk": "1w"}


@lru_cache(maxsize=8)
def _plateforme(nom: str):
    import ccxt

    if not hasattr(ccxt, nom):
        raise ErreurDonnees(f"Plateforme crypto inconnue de ccxt : {nom}.")
    return getattr(ccxt, nom)({"enableRateLimit": True})


def bougies(symbole: str, unite: str, plateforme: str) -> list[Bougie]:
    symbole = symbole.strip().upper()
    try:
        lignes = _plateforme(plateforme).fetch_ohlcv(
            symbole, timeframe=UNITES_CCXT[unite], limit=1000
        )
    except ErreurDonnees:
        raise
    except Exception as exc:
        raise ErreurDonnees(
            f"{plateforme} : échec pour {symbole} ({exc}). Format attendu : BTC/USDT."
        ) from exc
    if not lignes:
        raise ErreurDonnees(f"{plateforme} ne renvoie aucun cours pour {symbole}.")
    return [Bougie(int(t // 1000), float(o), float(h), float(l), float(c), float(v or 0))
            for t, o, h, l, c, v in lignes]
