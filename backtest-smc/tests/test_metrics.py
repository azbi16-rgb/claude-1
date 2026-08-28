"""Tests des statistiques et des tests de significativite."""

from __future__ import annotations

import math

import numpy as np
import pytest

from conftest import config_neutre
from smc.engine import ResultatBacktest, Trade
from smc.metrics import (
    calculer_statistiques,
    intervalle_wilson,
    survie_binomiale,
    taux_neutre,
)
from smc.robustness import monte_carlo, walk_forward


def faux_trade(
    numero: int,
    r: float,
    risque: float = 100.0,
    direction: int = 1,
    risque_prix: float = 2.0,
    spread: float = 0.0,
) -> Trade:
    """Trade minimal, suffisant pour les calculs statistiques."""
    pnl = r * risque
    return Trade(
        identifiant=numero,
        direction=direction,
        index_entree=numero * 10,
        index_sortie=numero * 10 + 5,
        date_entree=np.datetime64("2024-01-01T08:00") + np.timedelta64(numero, "h"),
        date_sortie=np.datetime64("2024-01-01T09:00") + np.timedelta64(numero, "h"),
        prix_entree=2000.0,
        prix_sortie=2000.0 + r,
        stop=1998.0,
        objectif=2002.0,
        lots=0.5,
        risque_prix=risque_prix,
        risque_monetaire=risque,
        pnl_brut=pnl,
        commission=0.0,
        swap=0.0,
        pnl_net=pnl,
        r_multiple=r,
        raison_sortie="tp" if r > 0 else "sl",
        mfe_r=max(r, 0.0),
        mae_r=min(r, 0.0),
        barre_ambigue=False,
        spread_entree=spread,
        duree_barres=5,
        capital_avant=10_000.0,
        capital_apres=10_000.0 + pnl,
        index_sweep=numero * 10 - 8,
        index_choch=numero * 10 - 2,
        type_zone="ob",
        heure_entree=8,
    )


def resultat_depuis(multiples: list[float]) -> ResultatBacktest:
    config = config_neutre()
    trades = []
    capital = config.risque.capital_initial
    for numero, r in enumerate(multiples, start=1):
        trade = faux_trade(numero, r)
        trade.capital_avant = capital
        capital += trade.pnl_net
        trade.capital_apres = capital
        trades.append(trade)
    return ResultatBacktest(
        trades=trades,
        config=config,
        capital_final=capital,
        nb_ordres_generes=len(multiples) * 2,
        nb_ordres_remplis=len(multiples),
        nb_ordres_expires=len(multiples),
        nb_ordres_annules_taille=0,
        nb_barres_ambigues=0,
        debut=np.datetime64("2024-01-01T08:00"),
        fin=np.datetime64("2024-02-01T08:00"),
    )


class TestOutilsStatistiques:
    def test_survie_binomiale_exacte(self):
        # P(X >= 8) pour n = 10, p = 0.5 vaut (45 + 10 + 1) / 1024.
        assert survie_binomiale(8, 10, 0.5) == pytest.approx(56 / 1024)

    def test_survie_binomiale_bornes(self):
        assert survie_binomiale(0, 10, 0.5) == 1.0
        assert survie_binomiale(11, 10, 0.5) == 0.0
        assert survie_binomiale(5, 0, 0.5) == 1.0

    def test_approximation_normale_coherente_avec_l_exact(self):
        """A la frontiere des mille tirages, les deux voies doivent coincider."""
        exact = survie_binomiale(520, 1000, 0.5)
        n, p, k = 1001, 0.5, 520
        moyenne, ecart = n * p, math.sqrt(n * p * (1 - p))
        approx = 1.0 - 0.5 * (1 + math.erf(((k - 0.5 - moyenne) / ecart) / math.sqrt(2)))
        assert abs(exact - approx) < 0.02

    def test_wilson_encadre_la_proportion(self):
        bas, haut = intervalle_wilson(50, 100)
        assert bas < 0.5 < haut
        assert 0.39 < bas < 0.41 and 0.59 < haut < 0.61

    def test_wilson_reste_dans_zero_un(self):
        bas, haut = intervalle_wilson(0, 5)
        assert bas == 0.0 and 0 < haut < 1
        bas, haut = intervalle_wilson(5, 5)
        assert haut == 1.0 and 0 < bas < 1

    def test_wilson_se_resserre_avec_l_effectif(self):
        petit = intervalle_wilson(30, 60)
        grand = intervalle_wilson(300, 600)
        assert (grand[1] - grand[0]) < (petit[1] - petit[0])


class TestStatistiques:
    def test_serie_vide(self):
        stats = calculer_statistiques(resultat_depuis([]))
        assert stats.nb_trades == 0
        assert stats.esperance_r == 0.0

    def test_comptages_de_base(self):
        stats = calculer_statistiques(resultat_depuis([1.0, -1.0, 1.0, -1.0, 1.0]))
        assert stats.nb_trades == 5
        assert stats.nb_gagnants == 3 and stats.nb_perdants == 2
        assert stats.taux_reussite == pytest.approx(60.0)
        assert stats.esperance_r == pytest.approx(0.2)
        assert stats.facteur_profit == pytest.approx(1.5)

    def test_taux_d_equilibre_a_un_pour_un_parfait(self):
        """Gains et pertes exactement symetriques : l'equilibre est a 50 %."""
        stats = calculer_statistiques(resultat_depuis([1.0, -1.0] * 25))
        assert stats.taux_equilibre == pytest.approx(50.0)
        assert stats.marge_sur_equilibre == pytest.approx(0.0)

    def test_les_frais_relevent_le_taux_d_equilibre(self):
        """Un gain ampute par les frais exige davantage que 50 % de reussite."""
        # Le gagnant ne rapporte que 0.9 R, le perdant coute 1.05 R.
        stats = calculer_statistiques(resultat_depuis([0.9, -1.05] * 30))
        assert stats.taux_equilibre > 50.0
        assert stats.taux_equilibre == pytest.approx(100 * 1.05 / (0.9 + 1.05))

    def test_p_value_faible_quand_l_avantage_est_net(self):
        # 70 % de reussite sur 100 trades a 1:1 : difficilement le hasard.
        stats = calculer_statistiques(resultat_depuis([1.0] * 70 + [-1.0] * 30))
        assert stats.taux_reussite == pytest.approx(70.0)
        assert stats.p_value < 0.001

    def test_p_value_elevee_quand_le_resultat_est_banal(self):
        stats = calculer_statistiques(resultat_depuis([1.0, -1.0] * 25))
        assert stats.p_value > 0.4

    def test_drawdown_calcule_sur_la_courbe(self):
        # Trois gains puis quatre pertes : creux de 4 R depuis le sommet.
        stats = calculer_statistiques(resultat_depuis([1.0, 1.0, 1.0, -1.0, -1.0, -1.0, -1.0]))
        assert stats.drawdown_max_r == pytest.approx(4.0)
        assert stats.drawdown_max_monetaire == pytest.approx(400.0)
        assert stats.plus_longue_serie_pertes == 4
        assert stats.plus_longue_serie_gains == 3

    def test_intervalle_de_confiance_renseigne(self):
        stats = calculer_statistiques(resultat_depuis([1.0] * 55 + [-1.0] * 45))
        bas, haut = stats.taux_reussite_ic
        assert bas < 55.0 < haut

    def test_repartition_par_sens(self):
        config = config_neutre()
        trades = [faux_trade(i, 1.0, direction=1) for i in range(1, 4)]
        trades += [faux_trade(i, -1.0, direction=-1) for i in range(4, 6)]
        resultat = ResultatBacktest(
            trades=trades, config=config, capital_final=10_100.0,
            nb_ordres_generes=5, nb_ordres_remplis=5, nb_ordres_expires=0,
            nb_ordres_annules_taille=0, nb_barres_ambigues=0,
            debut=np.datetime64("2024-01-01T08:00"), fin=np.datetime64("2024-01-02T08:00"),
        )
        stats = calculer_statistiques(resultat)
        assert stats.par_direction["achat"]["nb"] == 3
        assert stats.par_direction["vente"]["nb"] == 2
        assert stats.par_direction["achat"]["reussite"] == pytest.approx(100.0)

    def test_sqn_positif_quand_l_esperance_l_est(self):
        stats = calculer_statistiques(resultat_depuis([1.0] * 60 + [-1.0] * 40))
        assert stats.sqn > 0
        assert stats.t_statistique == pytest.approx(stats.sqn)


class TestTauxNeutre:
    """Le taux qu'obtient une entree sans information, du seul fait du spread."""

    def test_sans_spread_le_pari_est_equilibre(self):
        trades = [faux_trade(i, 1.0, risque_prix=2.0, spread=0.0) for i in range(1, 6)]
        assert taux_neutre(trades) == pytest.approx(0.5)

    def test_le_spread_abaisse_le_taux_neutre(self):
        # R = 2.00, spread = 0.40 : (2 - 0.4) / 4 = 0.40
        trades = [faux_trade(i, 1.0, risque_prix=2.0, spread=0.40) for i in range(1, 6)]
        assert taux_neutre(trades) == pytest.approx(0.40)

    def test_un_stop_large_dilue_le_cout_du_spread(self):
        serre = taux_neutre([faux_trade(1, 1.0, risque_prix=1.0, spread=0.40)])
        large = taux_neutre([faux_trade(1, 1.0, risque_prix=8.0, spread=0.40)])
        assert serre < large < 0.5
        assert serre == pytest.approx(0.30)  # (1 - 0.4) / 2
        assert large == pytest.approx(0.475)  # (8 - 0.4) / 16

    def test_spread_superieur_au_risque_borne_a_zero(self):
        assert taux_neutre([faux_trade(1, 1.0, risque_prix=0.30, spread=0.50)]) == 0.0

    def test_liste_vide(self):
        assert taux_neutre([]) == 0.0

    def test_apport_de_la_lecture_mesure_l_ecart(self):
        # 45 % de reussite observee contre 40 % pour une entree neutre.
        trades = [faux_trade(i, 1.0, risque_prix=2.0, spread=0.40) for i in range(1, 46)]
        trades += [faux_trade(i, -1.0, risque_prix=2.0, spread=0.40) for i in range(46, 101)]
        resultat = ResultatBacktest(
            trades=trades, config=config_neutre(), capital_final=9_000.0,
            nb_ordres_generes=100, nb_ordres_remplis=100, nb_ordres_expires=0,
            nb_ordres_annules_taille=0, nb_barres_ambigues=0,
            debut=np.datetime64("2024-01-01T08:00"), fin=np.datetime64("2024-02-01T08:00"),
        )
        stats = calculer_statistiques(resultat)
        assert stats.taux_reussite == pytest.approx(45.0)
        assert stats.taux_neutre == pytest.approx(40.0)
        assert stats.apport_lecture == pytest.approx(5.0)
        # Cinq points gagnes sur le hasard, mais l'equilibre reste a 50 % :
        # l'avantage est reel et pourtant insuffisant.
        assert stats.taux_equilibre == pytest.approx(50.0)
        assert stats.marge_sur_equilibre < 0


class TestRobustesse:
    def test_decoupage_en_segments(self):
        resultat = resultat_depuis([1.0, -1.0] * 30)
        segments = walk_forward(resultat, nb_segments=6)
        assert len(segments) == 6
        assert sum(s.nb_trades for s in segments) == 60

    def test_pas_de_segments_sur_effectif_trop_faible(self):
        assert walk_forward(resultat_depuis([1.0, -1.0]), nb_segments=6) == []

    def test_monte_carlo_encadre_le_resultat(self):
        resultat = resultat_depuis([1.0] * 60 + [-1.0] * 40)
        mc = monte_carlo(resultat, nb_simulations=800, graine=1)
        assert mc is not None
        assert mc.r_final_p05 < mc.r_final_median < mc.r_final_p95
        # Somme reelle des R : 60 - 40 = 20.
        assert abs(mc.r_final_median - 20.0) < 12.0
        assert mc.drawdown_p95 >= mc.drawdown_p50
        assert mc.pire_drawdown >= mc.drawdown_p99

    def test_monte_carlo_refuse_les_petits_echantillons(self):
        assert monte_carlo(resultat_depuis([1.0, -1.0]), nb_simulations=100) is None

    def test_monte_carlo_reproductible(self):
        resultat = resultat_depuis([1.0] * 30 + [-1.0] * 30)
        premier = monte_carlo(resultat, nb_simulations=400, graine=7)
        second = monte_carlo(resultat, nb_simulations=400, graine=7)
        assert premier.drawdown_p95 == pytest.approx(second.drawdown_p95)
