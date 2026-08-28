"""Tests des zones d'entree : order blocks et fair value gaps."""

from __future__ import annotations

import pytest

from conftest import serie_depuis
from smc.config import ParamsSMC
from smc.zones import Zone, choisir_zone, trouver_fvg, trouver_order_block, zone_valide

PARAMS = ParamsSMC(recherche_ob_max=8)


class TestOrderBlock:
    def test_derniere_bougie_baissiere_avant_une_impulsion_haussiere(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.2),   # 0 haussiere
            (10.2, 10.4, 9.8, 9.9),    # 1 baissiere
            (9.9, 10.1, 9.7, 9.8),     # 2 baissiere  <- la derniere avant le depart
            (9.8, 11.5, 9.75, 11.4),   # 3 impulsion
            (11.4, 12.5, 11.3, 12.4),  # 4 cassure
        ])
        zone = trouver_order_block(serie, index_cassure=4, direction=1, params=PARAMS)
        assert zone is not None
        assert zone.origine == 2
        assert zone.haut == pytest.approx(10.1)
        assert zone.bas == pytest.approx(9.7)
        assert zone.type == "ob" and zone.direction == 1
        # La zone n'est identifiable qu'une fois la cassure constatee.
        assert zone.connu_a == 4

    def test_derniere_bougie_haussiere_avant_une_impulsion_baissiere(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 9.8),
            (9.8, 10.6, 9.7, 10.4),   # 1 haussiere
            (10.4, 10.8, 10.2, 10.7),  # 2 haussiere <- origine
            (10.7, 10.75, 9.0, 9.1),   # 3 impulsion baissiere
            (9.1, 9.2, 8.0, 8.1),      # 4 cassure
        ])
        zone = trouver_order_block(serie, index_cassure=4, direction=-1, params=PARAMS)
        assert zone is not None
        assert zone.origine == 2
        assert zone.haut == pytest.approx(10.8)
        assert zone.bas == pytest.approx(10.2)

    def test_absence_d_order_block_dans_la_fenetre(self):
        """Un depart vertical sans bougie opposee ne fournit pas d'order block."""
        serie = serie_depuis([
            (10.0, 10.5, 9.9, 10.4),
            (10.4, 11.0, 10.3, 10.9),
            (10.9, 11.5, 10.8, 11.4),
        ])
        params = ParamsSMC(recherche_ob_max=2)
        assert trouver_order_block(serie, 2, 1, params) is None


class TestFairValueGap:
    def test_fvg_haussier(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.4),   # 0 : haut 10.5
            (10.4, 11.5, 10.3, 11.4),  # 1 : impulsion
            (11.4, 12.0, 10.8, 11.9),  # 2 : bas 10.8 > 10.5 -> gap
        ])
        zone = trouver_fvg(serie, debut=2, fin=2, direction=1)
        assert zone is not None
        assert zone.bas == pytest.approx(10.5)
        assert zone.haut == pytest.approx(10.8)
        assert zone.connu_a == 2 and zone.origine == 1

    def test_fvg_baissier(self):
        serie = serie_depuis([
            (11.0, 11.5, 10.8, 11.0),  # 0 : bas 10.8
            (11.0, 11.1, 9.5, 9.6),    # 1 : impulsion
            (9.6, 10.2, 9.0, 9.2),     # 2 : haut 10.2 < 10.8 -> gap
        ])
        zone = trouver_fvg(serie, debut=2, fin=2, direction=-1)
        assert zone is not None
        assert zone.bas == pytest.approx(10.2)
        assert zone.haut == pytest.approx(10.8)

    def test_pas_de_gap_quand_les_barres_se_chevauchent(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.4),
            (10.4, 11.0, 10.3, 10.9),
            (10.9, 11.2, 10.4, 11.1),  # bas 10.4 < haut 10.5 : pas de gap
        ])
        assert trouver_fvg(serie, 2, 2, 1) is None

    def test_le_gap_le_plus_recent_est_retenu(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.4),
            (10.4, 11.5, 10.3, 11.4),
            (11.4, 12.0, 10.8, 11.9),  # gap 1 : 10.5 -> 10.8
            (11.9, 13.0, 11.8, 12.9),
            (12.9, 13.5, 12.2, 13.4),  # gap 2 : 12.0 -> 12.2
        ])
        zone = trouver_fvg(serie, debut=2, fin=4, direction=1)
        assert zone is not None
        assert zone.bas == pytest.approx(12.0)


class TestSelectionEtEntree:
    def test_order_block_prioritaire_en_mode_combine(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.5, 10.2),
            (10.2, 10.4, 9.8, 9.9),    # baissiere : order block
            (9.9, 11.5, 9.85, 11.4),
            (11.4, 12.5, 11.0, 12.4),  # gap possible aussi
        ])
        params = ParamsSMC(type_zone="ob+fvg")
        zone = choisir_zone(serie, index_cassure=3, index_depart=0, direction=1, params=params)
        assert zone is not None and zone.type == "ob"

    def test_repli_sur_le_gap_sans_order_block(self):
        serie = serie_depuis([
            (10.0, 10.5, 9.9, 10.4),
            (10.4, 11.5, 10.3, 11.4),
            (11.4, 12.0, 10.8, 11.9),
        ])
        params = ParamsSMC(type_zone="ob+fvg", recherche_ob_max=2)
        zone = choisir_zone(serie, index_cassure=2, index_depart=0, direction=1, params=params)
        assert zone is not None and zone.type == "fvg"

    @pytest.mark.parametrize(
        "mode,attendu",
        [("bord", 9.7), ("50", 9.9), ("extreme", 10.1)],
    )
    def test_prix_d_entree_selon_le_mode_achat(self, mode, attendu):
        zone = Zone(haut=10.1, bas=9.7, type="ob", direction=1, origine=0, connu_a=1)
        assert zone.prix_entree(mode) == pytest.approx(attendu)

    @pytest.mark.parametrize(
        "mode,attendu",
        [("bord", 10.1), ("50", 9.9), ("extreme", 9.7)],
    )
    def test_prix_d_entree_selon_le_mode_vente(self, mode, attendu):
        zone = Zone(haut=10.1, bas=9.7, type="ob", direction=-1, origine=0, connu_a=1)
        assert zone.prix_entree(mode) == pytest.approx(attendu)

    def test_mode_inconnu_rejete(self):
        zone = Zone(haut=10.1, bas=9.7, type="ob", direction=1, origine=0, connu_a=1)
        with pytest.raises(ValueError):
            zone.prix_entree("au_pif")

    def test_validite_de_la_zone(self):
        demande = Zone(haut=10.1, bas=9.7, type="ob", direction=1, origine=0, connu_a=1)
        assert zone_valide(demande, prix_courant=11.0, direction=1)
        assert not zone_valide(demande, prix_courant=9.5, direction=1)

        offre = Zone(haut=10.1, bas=9.7, type="ob", direction=-1, origine=0, connu_a=1)
        assert zone_valide(offre, prix_courant=9.0, direction=-1)
        assert not zone_valide(offre, prix_courant=10.5, direction=-1)
