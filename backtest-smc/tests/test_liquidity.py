"""Tests des balayages de liquidite."""

from __future__ import annotations

import pytest

from conftest import serie_depuis
from smc.config import ParamsSMC
from smc.liquidity import detecter_sweeps
from smc.structure import EtatStructure

PARAMS = ParamsSMC(fractal_gauche=2, fractal_droite=2)


def sweeps_de(barres, params=PARAMS):
    serie = serie_depuis(barres)
    etat = EtatStructure(serie, params)
    return detecter_sweeps(serie, etat, params), serie


class TestBalayage:
    BASE = [
        (10.0, 10.5, 9.5, 10.0),
        (10.0, 11.0, 9.8, 10.5),
        (10.5, 15.0, 10.4, 14.0),  # sommet 15.0 en 2, connu en 4
        (14.0, 14.2, 10.0, 10.5),
        (10.5, 10.8, 10.0, 10.2),
        (10.2, 12.0, 10.1, 11.8),
    ]

    def test_balayage_de_sommet_detecte(self):
        barres = self.BASE + [
            (11.8, 15.5, 11.7, 14.0),  # depasse 15.0 puis cloture dessous
        ]
        sweeps, _ = sweeps_de(barres)
        assert len(sweeps) == 1
        sweep = sweeps[0]
        assert sweep.index == 6
        assert sweep.direction == -1  # prend la liquidite haute : setup vendeur
        assert sweep.niveau == pytest.approx(15.0)
        assert sweep.extreme == pytest.approx(15.5)

    def test_cloture_au_dessus_n_est_pas_un_balayage(self):
        """Depasser et rester au-dessus, c'est une cassure, pas un balayage."""
        barres = self.BASE + [
            (11.8, 16.0, 11.7, 15.8),
        ]
        sweeps, _ = sweeps_de(barres)
        assert sweeps == []

    def test_balayage_de_creux_detecte(self):
        barres = [
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 10.2, 9.0, 9.5),
            (9.5, 9.6, 5.0, 6.0),  # creux 5.0 en 2
            (6.0, 9.0, 5.5, 8.5),
            (8.5, 10.0, 8.0, 9.5),
            (9.5, 10.0, 9.0, 9.8),
            (9.8, 10.0, 4.5, 6.5),  # descend sous 5.0 puis referme au-dessus
        ]
        sweeps, _ = sweeps_de(barres)
        assert len(sweeps) == 1
        assert sweeps[0].direction == 1  # setup acheteur
        assert sweeps[0].extreme == pytest.approx(4.5)

    def test_niveau_consomme_une_seule_fois(self):
        barres = self.BASE + [
            (11.8, 15.5, 11.7, 14.0),  # premier balayage
            (14.0, 15.6, 13.5, 14.0),  # meme niveau : deja pris
        ]
        sweeps, _ = sweeps_de(barres)
        assert len(sweeps) == 1
        assert sweeps[0].index == 6

    def test_balayage_impossible_avant_confirmation_du_sommet(self):
        """Un sommet non encore confirme ne peut pas etre balaye."""
        barres = [
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.0, 10.4, 14.0),  # sommet en 2, connu seulement en 4
            (14.0, 15.2, 10.0, 10.5),  # depasse 15.0 des la barre 3
            (10.5, 10.8, 10.0, 10.2),
        ]
        sweeps, _ = sweeps_de(barres)
        assert all(s.index >= 4 for s in sweeps)

    # Deux sommets quasi egaux, le second legerement PLUS BAS : le second ne
    # prend donc pas la liquidite du premier, et les deux restent en place
    # jusqu'a ce qu'une seule barre les emporte ensemble.
    DOUBLE_SOMMET = [
        (10.0, 10.5, 9.5, 10.0),
        (10.0, 11.0, 9.8, 10.5),
        (10.5, 15.00, 10.4, 12.0),  # sommet 1
        (12.0, 12.2, 10.0, 10.5),
        (10.5, 10.8, 10.0, 10.2),
        (10.2, 11.0, 10.1, 10.8),
        (10.8, 14.95, 10.7, 12.0),  # sommet 2, quasi egal mais plus bas
        (12.0, 12.2, 10.0, 10.5),
        (10.5, 10.8, 10.0, 10.2),
        (10.2, 15.60, 10.1, 12.0),  # balaie les deux d'un coup
    ]

    def test_pool_d_egalites_compte_les_niveaux(self):
        params = ParamsSMC(fractal_gauche=2, fractal_droite=2, tolerance_egalite=0.20)
        sweeps, _ = sweeps_de(self.DOUBLE_SOMMET, params)
        assert sweeps
        dernier = sweeps[-1]
        assert dernier.index == 9
        assert dernier.nb_niveaux == 2
        # Le niveau retenu est le plus bas emporte : c'est lui qui a declenche
        # la cascade de stops.
        assert dernier.niveau == pytest.approx(14.95)

    def test_un_sommet_plus_haut_prend_la_liquidite_du_precedent(self):
        """Comportement voulu : chaque sommet depasse consomme le niveau."""
        barres = [
            (10.0, 10.5, 9.5, 10.0),
            (10.0, 11.0, 9.8, 10.5),
            (10.5, 15.00, 10.4, 12.0),  # sommet 1
            (12.0, 12.2, 10.0, 10.5),
            (10.5, 10.8, 10.0, 10.2),
            (10.2, 11.0, 10.1, 10.8),
            (10.8, 15.05, 10.7, 12.0),  # depasse 15.00 et referme dessous
        ]
        sweeps, _ = sweeps_de(barres)
        assert len(sweeps) == 1
        assert sweeps[0].index == 6
        assert sweeps[0].niveau == pytest.approx(15.00)

    def test_option_pool_obligatoire(self):
        """Avec `exiger_pool_egal`, un sommet isole ne declenche rien."""
        barres = self.BASE + [(11.8, 15.5, 11.7, 14.0)]
        params = ParamsSMC(fractal_gauche=2, fractal_droite=2, exiger_pool_egal=True)
        sweeps, _ = sweeps_de(barres, params)
        assert sweeps == []

    def test_option_pool_obligatoire_accepte_les_egalites(self):
        params = ParamsSMC(
            fractal_gauche=2,
            fractal_droite=2,
            tolerance_egalite=0.20,
            exiger_pool_egal=True,
        )
        sweeps, _ = sweeps_de(self.DOUBLE_SOMMET, params)
        assert len(sweeps) == 1
        assert sweeps[0].nb_niveaux == 2
