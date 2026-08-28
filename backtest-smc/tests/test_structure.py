"""Tests de la lecture structurelle : swings, BOS, CHoCH, biais superieur."""

from __future__ import annotations

import numpy as np
import pytest

from conftest import serie_depuis
from smc.config import ParamsSMC
from smc.data import agreger
from smc.structure import (
    EtatStructure,
    biais_htf,
    detecter_cassures,
    detecter_swings,
)

PARAMS = ParamsSMC(fractal_gauche=2, fractal_droite=2)


class TestSwings:
    def test_swing_haut_detecte_et_date_correctement(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.0, 10.4, 14.0),  # sommet en 2
            (14.0, 11.0, 10.0, 10.5),
            (10.5, 10.8, 10.0, 10.2),
        ])
        swings = detecter_swings(serie, PARAMS)
        hauts = [s for s in swings if s.type == "haut"]
        assert len(hauts) == 1
        assert hauts[0].index == 2
        assert hauts[0].prix == pytest.approx(15.0)
        # Deux barres a droite sont necessaires : le sommet n'existe qu'en 4.
        assert hauts[0].connu_a == 4

    def test_swing_bas_detecte(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 10.2, 9.0, 9.5),
            (9.5, 9.6, 5.0, 6.0),  # creux en 2
            (6.0, 9.0, 5.5, 8.5),
            (8.5, 10.0, 8.0, 9.5),
        ])
        bas = [s for s in detecter_swings(serie, PARAMS) if s.type == "bas"]
        assert len(bas) == 1
        assert bas[0].index == 2 and bas[0].connu_a == 4

    def test_pas_de_swing_sans_domination_a_droite(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.0, 10.4, 14.0),
            (14.0, 15.5, 13.0, 15.0),  # depasse le sommet suppose
            (15.0, 16.0, 14.0, 15.5),
        ])
        hauts = [s for s in detecter_swings(serie, PARAMS) if s.type == "haut"]
        assert all(s.index != 2 for s in hauts)

    def test_swing_jamais_connu_avant_sa_confirmation(self):
        """Propriete structurelle : connu_a vaut toujours index + fractale."""
        rng = np.random.default_rng(7)
        prix = 2000 + np.cumsum(rng.normal(0, 1, 400))
        barres = [
            (float(p), float(p) + 0.6, float(p) - 0.6, float(p) + 0.1) for p in prix
        ]
        serie = serie_depuis(barres)
        for swing in detecter_swings(serie, PARAMS):
            assert swing.connu_a == swing.index + PARAMS.fractal_droite


class TestCassures:
    def _serie_avec_sommet(self):
        # Sommet net en 2 (15.0), confirme en 4, puis franchi en 6.
        return serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.0, 10.4, 14.0),
            (14.0, 14.2, 10.0, 10.5),
            (10.5, 10.8, 10.0, 10.2),
            (10.2, 12.0, 10.1, 11.8),
            (11.8, 16.0, 11.7, 15.5),  # cloture au-dessus de 15.0
        ])

    def test_cassure_detectee_a_la_cloture(self):
        serie = self._serie_avec_sommet()
        swings = detecter_swings(serie, PARAMS)
        cassures = detecter_cassures(serie, swings, PARAMS)
        assert len(cassures) == 1
        assert cassures[0].index == 6
        assert cassures[0].direction == 1
        assert cassures[0].niveau == pytest.approx(15.0)
        assert cassures[0].connu_a == 6

    def test_meche_seule_ne_casse_pas_la_structure(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.0, 10.4, 14.0),
            (14.0, 14.2, 10.0, 10.5),
            (10.5, 10.8, 10.0, 10.2),
            (10.2, 12.0, 10.1, 11.8),
            (11.8, 16.0, 11.7, 12.0),  # depasse en meche, cloture en dessous
        ])
        swings = detecter_swings(serie, PARAMS)
        assert detecter_cassures(serie, swings, PARAMS) == []

    def test_choch_apres_une_tendance_opposee(self):
        """Le premier franchissement contraire est un CHoCH, pas un BOS."""
        barres = [
            # Descente : creux successifs franchis vers le bas.
            (100.0, 100.5, 99.0, 99.5),
            (99.5, 99.8, 96.0, 96.5),
            (96.5, 97.0, 94.0, 94.5),   # creux en 2
            (94.5, 96.0, 94.2, 95.5),
            (95.5, 96.5, 95.0, 96.0),
            (96.0, 96.5, 93.0, 93.5),   # franchit 94.0 -> baissier
            (93.5, 95.0, 93.2, 94.5),
            (94.5, 97.0, 94.0, 96.5),   # sommet en 7
            (96.5, 96.8, 95.0, 95.5),
            (95.5, 96.0, 94.5, 95.0),
            (95.0, 98.0, 94.8, 97.5),   # franchit 97.0 -> CHoCH haussier
        ]
        serie = serie_depuis(barres)
        swings = detecter_swings(serie, PARAMS)
        cassures = detecter_cassures(serie, swings, PARAMS)
        directions = [(c.index, c.direction, c.type) for c in cassures]
        assert any(d == -1 for _, d, _ in directions)
        haussieres = [c for c in cassures if c.direction == 1]
        assert haussieres, f"aucune cassure haussiere dans {directions}"
        assert haussieres[0].type == "choch"

    def test_tendance_suit_la_derniere_cassure(self):
        serie = self._serie_avec_sommet()
        etat = EtatStructure(serie, PARAMS)
        assert etat.tendance[5] == 0  # aucune cassure encore
        assert etat.tendance[6] == 1


class TestDealingRange:
    def test_position_relative_dans_la_fourchette(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 20.0, 10.4, 19.0),  # sommet 20 en 2
            (19.0, 19.2, 10.0, 10.5),
            (10.5, 10.8, 10.0, 10.2),
            (10.2, 10.5, 10.0, 10.2),
            (10.2, 10.4,  0.0,  5.0),  # creux 0 en 6
            (5.0, 8.0, 4.0, 7.5),
            (7.5, 9.0, 7.0, 8.5),
        ])
        etat = EtatStructure(serie, PARAMS)
        fourchette = etat.dealing_range(8)
        assert fourchette is not None
        bas, haut = fourchette
        assert bas == pytest.approx(0.0) and haut == pytest.approx(20.0)
        assert etat.position_relative(8, 10.0) == pytest.approx(0.5)
        assert etat.position_relative(8, 15.0) == pytest.approx(0.75)

    def test_fourchette_absente_tant_que_les_bornes_manquent(self):
        serie = serie_depuis([(10.0, 10.5, 9.5, 10.0)] * 5)
        etat = EtatStructure(serie, PARAMS)
        assert etat.dealing_range(4) is None


class TestBiaisSuperieur:
    def test_agregation_ne_devoile_pas_la_bougie_en_cours(self):
        serie = serie_depuis(
            [(10.0 + i * 0.1, 10.5 + i * 0.1, 9.5 + i * 0.1, 10.0 + i * 0.1)
             for i in range(24)],
            debut="2024-01-01 08:00:00",
        )
        agregee, derniere_close = agreger(serie, 60)
        assert len(agregee) == 2
        # Pendant la premiere heure, aucune bougie H1 n'est close.
        assert all(derniere_close[i] == -1 for i in range(12))
        # Pendant la seconde, seule la premiere est disponible.
        assert all(derniere_close[i] == 0 for i in range(12, 24))

    def test_agregation_resume_correctement_la_bougie(self):
        serie = serie_depuis(
            [
                (10.0, 12.0, 9.0, 11.0),
                (11.0, 15.0, 10.5, 14.0),
                (14.0, 14.5, 8.0, 9.0),
            ]
            + [(9.0, 9.5, 8.5, 9.0)] * 9,
            debut="2024-01-01 08:00:00",
        )
        agregee, _ = agreger(serie, 60)
        assert agregee.open[0] == pytest.approx(10.0)
        assert agregee.high[0] == pytest.approx(15.0)
        assert agregee.low[0] == pytest.approx(8.0)
        assert agregee.close[0] == pytest.approx(9.0)

    def test_biais_reste_nul_au_debut(self):
        serie = serie_depuis(
            [(10.0, 10.5, 9.5, 10.0)] * 60, debut="2024-01-01 08:00:00"
        )
        biais = biais_htf(serie, ParamsSMC(htf_minutes=60))
        assert biais[0] == 0

    def test_timeframe_superieur_doit_etre_multiple(self):
        serie = serie_depuis([(10.0, 10.5, 9.5, 10.0)] * 10)
        with pytest.raises(ValueError):
            agreger(serie, 7)
