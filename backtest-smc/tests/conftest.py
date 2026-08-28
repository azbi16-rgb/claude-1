"""Outillage commun aux tests.

Les tests construisent leurs series a la main, barre par barre : c'est la
seule facon de verifier qu'un chiffre attendu tombe juste. Les donnees
generees aleatoirement ne servent qu'aux tests d'integrite globale.
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
import pandas as pd
import pytest

RACINE = Path(__file__).resolve().parents[1]
if str(RACINE) not in sys.path:
    sys.path.insert(0, str(RACINE))

from smc.config import (  # noqa: E402
    ConfigBacktest,
    Couts,
    Instrument,
    ParamsSMC,
    Risque,
    Sessions,
)
from smc.data import Serie  # noqa: E402


def serie_depuis(
    barres: list[tuple[float, float, float, float]],
    *,
    debut: str = "2024-01-01 08:00:00",
    pas_minutes: int = 5,
    spread: list[float] | None = None,
) -> Serie:
    """Fabrique une `Serie` a partir d'une liste de quadruplets OHLC."""
    n = len(barres)
    horodatage = pd.date_range(debut, periods=n, freq=f"{pas_minutes}min")
    tableau = np.array(barres, dtype=np.float64)
    return Serie(
        horodatage=horodatage.to_numpy(dtype="datetime64[ns]"),
        open=tableau[:, 0].copy(),
        high=tableau[:, 1].copy(),
        low=tableau[:, 2].copy(),
        close=tableau[:, 3].copy(),
        volume=np.ones(n) * 100.0,
        spread=None if spread is None else np.array(spread, dtype=np.float64),
        pas_minutes=pas_minutes,
    )


def config_neutre(**surcharges) -> ConfigBacktest:
    """Configuration sans friction : isole la mecanique testee.

    Les tests de mecanique reintroduisent une a une les frictions dont ils
    ont besoin, ce qui evite qu'un ecart de deux centimes vienne d'un cout
    oublie plutot que du comportement teste.
    """
    base = {
        "instrument": Instrument(),
        "couts": Couts(
            spread=0.0,
            utiliser_spread_donnees=False,
            commission_par_lot_ar=0.0,
            slippage_stop=0.0,
            slippage_limite=0.0,
            swap_long_par_lot=0.0,
            swap_short_par_lot=0.0,
        ),
        "risque": Risque(
            capital_initial=10_000.0,
            mode_taille="lots_fixes",
            lots_fixes=0.10,
            risque_par_trade_pct=1.0,
        ),
        "sessions": Sessions(actif=False),
        "smc": ParamsSMC(),
    }
    base.update(surcharges)
    return ConfigBacktest(**base)


@pytest.fixture
def config():
    return config_neutre()


@pytest.fixture
def serie_synthetique():
    """Serie de bruit reutilisee par les tests d'integrite (lente a generer)."""
    sys.path.insert(0, str(RACINE / "outils"))
    from generer_donnees import generer  # noqa: E402

    from smc.data import vers_serie

    df = generer(jours=120, graine=4242).set_index("datetime")
    return vers_serie(df, pas_minutes=5)
