"""Tests de la mecanique d'execution.

Chaque test verifie un chiffre calcule a la main. C'est la partie du systeme
ou une erreur passe le plus facilement inapercue : un backtest fautif ne
plante pas, il rend simplement un resultat trop beau.
"""

from __future__ import annotations

import pytest

from conftest import config_neutre, serie_depuis
from smc.config import Couts, Risque
from smc.engine import MoteurBacktest
from smc.signals import OrdreProjete


def ordre(direction: int, limite: float, stop: float, objectif: float, **kwargs):
    """Ordre minimal, sans passer par la lecture SMC."""
    defauts = dict(
        genere_a=0,
        actif_de=1,
        expire_a=50,
        index_sweep=0,
        index_choch=0,
        type_zone="ob",
        zone_haut=limite,
        zone_bas=limite,
        extreme_sweep=stop,
        niveau_liquidite=limite,
    )
    defauts.update(kwargs)
    return OrdreProjete(
        direction=direction,
        prix_limite=limite,
        stop=stop,
        objectif=objectif,
        **defauts,
    )


class TestRemplissage:
    """Declenchement des ordres limites, cote bid contre cote ask."""

    def test_achat_rempli_au_prix_limite(self):
        # Spread de 0.20 : l'ordre d'achat a 2000 exige un bid a 1999.80.
        config = config_neutre(couts=Couts(spread=0.20, utiliser_spread_donnees=False,
                                           commission_par_lot_ar=0.0, slippage_stop=0.0,
                                           slippage_limite=0.0, swap_long_par_lot=0.0,
                                           swap_short_par_lot=0.0))
        serie = serie_depuis([
            (2001.00, 2001.20, 2000.80, 2001.00),  # 0 : rien
            (2001.00, 2001.50, 1999.75, 2000.50),  # 1 : touche 1999.75 -> rempli
            (2000.50, 2000.60, 2000.40, 2000.50),  # 2
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 2000.00, 1998.00, 2002.00)])
        assert resultat.nb_ordres_remplis == 1
        trade = resultat.trades[0] if resultat.trades else None
        # Position encore ouverte en fin de serie : fermee d'office.
        assert trade is not None
        assert trade.prix_entree == pytest.approx(2000.00)
        assert trade.index_entree == 1

    def test_achat_non_rempli_si_le_bid_ne_descend_pas_assez(self):
        """Le spread rend l'ordre plus difficile a servir : c'est voulu."""
        config = config_neutre(couts=Couts(spread=0.20, utiliser_spread_donnees=False,
                                           commission_par_lot_ar=0.0, slippage_stop=0.0,
                                           slippage_limite=0.0, swap_long_par_lot=0.0,
                                           swap_short_par_lot=0.0))
        serie = serie_depuis([
            (2001.00, 2001.20, 2000.80, 2001.00),
            (2001.00, 2001.50, 1999.90, 2000.50),  # bid mini 1999.90 > 1999.80
            (2000.50, 2000.60, 2000.40, 2000.50),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 2000.00, 1998.00, 2002.00)])
        assert resultat.nb_ordres_remplis == 0
        assert resultat.trades == []

    def test_gap_sert_l_achat_a_l_ouverture(self):
        """Une ouverture sous le seuil donne un prix meilleur, pas le niveau."""
        config = config_neutre()  # spread nul
        serie = serie_depuis([
            (2001.00, 2001.20, 2000.80, 2001.00),
            (1998.50, 1999.00, 1998.40, 1998.90),  # ouvre sous la limite
            (1998.90, 1999.00, 1998.80, 1998.90),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 2000.00, 1996.00, 2004.00)])
        assert resultat.trades[0].prix_entree == pytest.approx(1998.50)

    def test_vente_rempli_au_bid(self):
        config = config_neutre(couts=Couts(spread=0.20, utiliser_spread_donnees=False,
                                           commission_par_lot_ar=0.0, slippage_stop=0.0,
                                           slippage_limite=0.0, swap_long_par_lot=0.0,
                                           swap_short_par_lot=0.0))
        serie = serie_depuis([
            (1999.00, 1999.20, 1998.80, 1999.00),
            (1999.00, 2000.10, 1998.90, 1999.50),  # bid atteint 2000.10 >= 2000
            (1999.50, 1999.60, 1999.40, 1999.50),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(-1, 2000.00, 2002.00, 1998.00)])
        assert resultat.trades[0].prix_entree == pytest.approx(2000.00)

    def test_ordre_inactif_sur_sa_barre_de_generation(self):
        """Un signal calcule a la cloture de la barre 3 ne peut pas s'executer a 3."""
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1995.00, 2000.00),  # 3 : traverse largement
            (2000.00, 2000.10, 1999.90, 2000.00),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer(
            [ordre(1, 1998.00, 1994.00, 2002.00, genere_a=3, actif_de=4, expire_a=10)]
        )
        # La barre 3 descend a 1995 mais l'ordre n'est pas encore arme.
        assert resultat.nb_ordres_remplis == 0

    def test_expiration_de_l_ordre(self):
        config = config_neutre()
        serie = serie_depuis([(2000.0, 2000.1, 1999.9, 2000.0)] * 6 + [
            (2000.0, 2000.1, 1990.0, 2000.0),  # descend, mais trop tard
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer(
            [ordre(1, 1995.00, 1993.00, 1997.00, genere_a=0, actif_de=1, expire_a=3)]
        )
        assert resultat.nb_ordres_remplis == 0
        assert resultat.nb_ordres_expires == 1


class TestSorties:
    """Stop, objectif, gaps et resolution des barres ambigues."""

    def test_objectif_atteint_donne_un_r_positif(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),  # rempli a 2000 - non : limite 1999
            (1999.50, 2001.50, 1999.40, 2001.00),  # objectif 2001 touche
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        trade = resultat.trades[0]
        assert trade.raison_sortie == "tp"
        assert trade.prix_entree == pytest.approx(1999.00)
        assert trade.prix_sortie == pytest.approx(2001.00)
        # 2.00 de mouvement, 100 onces, 0.10 lot = 20 USD.
        assert trade.pnl_net == pytest.approx(20.00)
        assert trade.r_multiple == pytest.approx(1.0)

    def test_stop_atteint_donne_moins_un_r(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 1999.60, 1996.50, 1997.00),  # stop 1997 touche
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        trade = resultat.trades[0]
        assert trade.raison_sortie == "sl"
        assert trade.pnl_net == pytest.approx(-20.00)
        assert trade.r_multiple == pytest.approx(-1.0)

    def test_symetrie_du_resultat_a_la_vente(self):
        """Une vente gagnante rapporte exactement ce qu'une perte coute."""
        config = config_neutre(couts=Couts(spread=0.20, utiliser_spread_donnees=False,
                                           commission_par_lot_ar=0.0, slippage_stop=0.0,
                                           slippage_limite=0.0, swap_long_par_lot=0.0,
                                           swap_short_par_lot=0.0))
        serie = serie_depuis([
            (1999.00, 1999.20, 1998.80, 1999.00),
            (1999.00, 2000.50, 1998.90, 1999.50),  # vente servie a 2000
            (1999.50, 1999.60, 1997.70, 1997.80),  # bid 1997.70 <= 1998 - 0.20
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(-1, 2000.00, 2002.00, 1998.00)])
        trade = resultat.trades[0]
        assert trade.raison_sortie == "tp"
        # Sortie comptable = ask = 1997.80 + 0.20 = 1998.00
        assert trade.prix_sortie == pytest.approx(1998.00)
        assert trade.pnl_net == pytest.approx(20.00)

    def test_stop_de_vente_declenche_avant_le_niveau_en_bid(self):
        """Le stop d'une vente se compare a l'ask, donc part plus tot."""
        config = config_neutre(couts=Couts(spread=0.30, utiliser_spread_donnees=False,
                                           commission_par_lot_ar=0.0, slippage_stop=0.0,
                                           slippage_limite=0.0, swap_long_par_lot=0.0,
                                           swap_short_par_lot=0.0))
        serie = serie_depuis([
            (1999.00, 1999.20, 1998.80, 1999.00),
            (1999.00, 2000.50, 1998.90, 1999.50),
            (1999.50, 2001.80, 1999.40, 2001.70),  # bid 2001.80 >= 2002 - 0.30
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(-1, 2000.00, 2002.00, 1998.00)])
        trade = resultat.trades[0]
        assert trade.raison_sortie == "sl"
        assert trade.prix_sortie == pytest.approx(2002.00)
        assert trade.pnl_net == pytest.approx(-20.00)

    def test_gap_emporte_le_stop_au_dela_du_niveau(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1994.00, 1994.50, 1993.00, 1993.50),  # ouvre bien sous le stop
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        trade = resultat.trades[0]
        assert trade.prix_sortie == pytest.approx(1994.00)
        # La perte depasse le risque prevu : c'est le risque de gap.
        assert trade.r_multiple < -1.0

    def test_barre_ambigue_resolue_en_defaveur_par_defaut(self):
        config = config_neutre()  # politique pessimiste
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 2001.50, 1996.50, 1999.00),  # touche stop ET objectif
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        trade = resultat.trades[0]
        assert trade.raison_sortie == "sl"
        assert trade.barre_ambigue is True

    def test_politique_optimiste_inverse_le_resultat(self):
        config = config_neutre().avec(politique_ambigu="optimiste")
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 2001.50, 1996.50, 1999.00),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        assert resultat.trades[0].raison_sortie == "tp"

    def test_sortie_possible_sur_la_barre_d_entree(self):
        """Une barre large peut servir l'ordre puis emporter le stop."""
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.20, 1996.00, 1996.50),  # sert a 1999 puis stop a 1997
            (1996.50, 1996.60, 1996.40, 1996.50),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        trade = resultat.trades[0]
        assert trade.index_entree == 1 and trade.index_sortie == 1
        assert trade.raison_sortie == "sl"

    def test_position_ouverte_fermee_en_fin_de_serie(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (2000.00, 2000.10, 1999.90, 2000.05),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        assert len(resultat.trades) == 1
        assert resultat.trades[0].raison_sortie == "expiration_donnees"


class TestCouts:
    """Commissions, slippage, portage et leur effet sur le resultat."""

    def test_commission_retranchee_du_resultat(self):
        couts = Couts(spread=0.0, utiliser_spread_donnees=False,
                      commission_par_lot_ar=7.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=0.0,
                      swap_short_par_lot=0.0)
        config = config_neutre(couts=couts)
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 2001.50, 1999.40, 2001.00),
        ])
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)]).trades[0]
        assert trade.commission == pytest.approx(0.70)  # 7 USD/lot x 0.10
        assert trade.pnl_net == pytest.approx(19.30)
        assert trade.r_multiple < 1.0  # un gain a 1:1 ne rend jamais 1 R plein

    def test_slippage_applique_au_stop_seulement(self):
        couts = Couts(spread=0.0, utiliser_spread_donnees=False,
                      commission_par_lot_ar=0.0, slippage_stop=0.15,
                      slippage_limite=0.0, swap_long_par_lot=0.0,
                      swap_short_par_lot=0.0)
        config = config_neutre(couts=couts)
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 1999.60, 1996.50, 1997.00),
        ])
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)]).trades[0]
        assert trade.prix_sortie == pytest.approx(1996.85)
        assert trade.pnl_net == pytest.approx(-21.50)

    def test_portage_triple_le_mercredi_soir(self):
        couts = Couts(spread=0.0, utiliser_spread_donnees=False,
                      commission_par_lot_ar=0.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=-6.0,
                      swap_short_par_lot=2.0)
        config = config_neutre(couts=couts)
        # 2024-01-03 est un mercredi : la nuit du mercredi au jeudi est triple.
        serie = serie_depuis(
            [(2000.00, 2000.10, 1999.90, 2000.00)]
            + [(2000.00, 2000.10, 1999.00, 2000.00)]  # entree le 3 a 23h
            + [(2000.00, 2000.10, 1999.90, 2000.00)] * 4,  # sortie le 4
            debut="2024-01-03 22:00:00",
            pas_minutes=60,
        )
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1990.00, 2010.00)]).trades[0]
        assert str(trade.date_entree)[:10] == "2024-01-03"
        assert str(trade.date_sortie)[:10] == "2024-01-04"
        # Une seule nuit franchie, celle du mercredi au jeudi : elle est triple.
        assert trade.swap == pytest.approx(-6.0 * 0.10 * 3)

    def test_portage_simple_les_autres_nuits(self):
        couts = Couts(spread=0.0, utiliser_spread_donnees=False,
                      commission_par_lot_ar=0.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=-6.0,
                      swap_short_par_lot=2.0)
        config = config_neutre(couts=couts)
        # 2024-01-02 est un mardi : la nuit du mardi au mercredi est simple.
        serie = serie_depuis(
            [(2000.00, 2000.10, 1999.90, 2000.00)]
            + [(2000.00, 2000.10, 1999.00, 2000.00)]
            + [(2000.00, 2000.10, 1999.90, 2000.00)] * 4,
            debut="2024-01-02 22:00:00",
            pas_minutes=60,
        )
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1990.00, 2010.00)]).trades[0]
        assert trade.swap == pytest.approx(-6.0 * 0.10)

    def test_aucun_portage_si_le_trade_ne_passe_pas_minuit(self):
        couts = Couts(spread=0.0, utiliser_spread_donnees=False,
                      commission_par_lot_ar=0.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=-6.0,
                      swap_short_par_lot=2.0)
        config = config_neutre(couts=couts)
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 2001.50, 1999.40, 2001.00),
        ], debut="2024-01-02 09:00:00")
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)]).trades[0]
        assert trade.swap == 0.0

    def test_le_spread_des_donnees_prime_sur_la_valeur_fixe(self):
        couts = Couts(spread=0.20, utiliser_spread_donnees=True,
                      commission_par_lot_ar=0.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=0.0,
                      swap_short_par_lot=0.0)
        config = config_neutre(couts=couts)
        serie = serie_depuis(
            [
                (2000.00, 2000.10, 1999.90, 2000.00),
                (2000.00, 2000.10, 1999.00, 2000.00),
                (1999.50, 2001.50, 1999.40, 2001.00),
            ],
            spread=[0.50, 0.50, 0.50],
        )
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        # Avec un spread de 0.50, il faut un bid a 1998.50 : la barre ne
        # descend qu'a 1999.00, donc aucun remplissage.
        assert resultat.nb_ordres_remplis == 0

    def test_spread_en_points_converti(self):
        """Les exports MetaTrader donnent le spread en points entiers."""
        couts = Couts(spread=0.20, utiliser_spread_donnees=True,
                      commission_par_lot_ar=0.0, slippage_stop=0.0,
                      slippage_limite=0.0, swap_long_par_lot=0.0,
                      swap_short_par_lot=0.0)
        config = config_neutre(couts=couts)
        serie = serie_depuis(
            [(2000.00, 2000.10, 1999.90, 2000.00)] * 3,
            spread=[30.0, 30.0, 30.0],  # 30 points = 0.30
        )
        moteur = MoteurBacktest(serie, config)
        assert moteur._spreads[0] == pytest.approx(0.30)


class TestDimensionnement:
    """Taille de position et garde-fous de capital."""

    def test_taille_calculee_sur_le_risque(self):
        config = config_neutre(
            risque=Risque(
                capital_initial=10_000.0,
                mode_taille="pourcentage_fixe",
                risque_par_trade_pct=1.0,
            )
        )
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 1999.60, 1996.50, 1997.00),
        ])
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)]).trades[0]
        # 1 % de 10 000 = 100 USD ; stop de 2.00 sur 100 onces = 200 USD/lot.
        assert trade.lots == pytest.approx(0.50)
        assert trade.pnl_net == pytest.approx(-100.00)

    def test_ordre_abandonne_si_la_taille_tombe_sous_le_minimum(self):
        config = config_neutre(
            risque=Risque(
                capital_initial=100.0,  # compte minuscule
                mode_taille="pourcentage_fixe",
                risque_par_trade_pct=0.1,
            )
        )
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 1999.60, 1996.50, 1997.00),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)])
        assert resultat.nb_ordres_annules_taille == 1
        assert resultat.trades == []

    def test_arrondi_des_lots_toujours_vers_le_bas(self):
        from smc.config import Instrument

        instrument = Instrument()
        assert instrument.arrondir_lots(0.1899) == pytest.approx(0.18)
        assert instrument.arrondir_lots(0.30) == pytest.approx(0.30)
        assert instrument.arrondir_lots(0.009) == pytest.approx(0.0)

    def test_une_seule_position_a_la_fois(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),  # sert le premier ordre
            (1999.00, 1999.10, 1998.50, 1999.00),  # servirait le second
            (1999.00, 2001.50, 1998.90, 2001.00),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([
            ordre(1, 1999.00, 1997.00, 2001.00, genere_a=0, actif_de=1, expire_a=3),
            ordre(1, 1998.60, 1996.60, 2000.60, genere_a=0, actif_de=1, expire_a=3),
        ])
        # Le second ordre ne peut pas etre servi tant que le premier vit.
        assert resultat.nb_ordres_remplis == 1

    def test_drawdown_maximal_arrete_la_simulation(self):
        config = config_neutre(
            risque=Risque(
                capital_initial=1_000.0,
                mode_taille="lots_fixes",
                lots_fixes=0.10,
                risque_par_trade_pct=1.0,
                drawdown_max_pct=1.0,
            )
        )
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),
            (1999.50, 1999.60, 1996.50, 1997.00),
            (1997.00, 1997.10, 1996.90, 1997.00),
            (1997.00, 1997.10, 1990.00, 1997.00),
        ])
        moteur = MoteurBacktest(serie, config)
        resultat = moteur.executer([
            ordre(1, 1999.00, 1997.00, 2001.00, genere_a=0, actif_de=1, expire_a=2),
            ordre(1, 1996.00, 1994.00, 1998.00, genere_a=3, actif_de=4, expire_a=8),
        ])
        assert resultat.arret_anticipe is not None
        assert len(resultat.trades) == 1


class TestExcursions:
    """MFE et MAE, exprimes en multiples de risque."""

    def test_excursions_signees(self):
        config = config_neutre()
        serie = serie_depuis([
            (2000.00, 2000.10, 1999.90, 2000.00),
            (2000.00, 2000.10, 1999.00, 2000.00),  # entree a 1999
            (2000.00, 2000.00, 1998.00, 1999.50),  # va a 2000 puis 1998
            (1999.50, 2001.50, 1999.40, 2001.00),  # objectif
        ])
        moteur = MoteurBacktest(serie, config)
        trade = moteur.executer([ordre(1, 1999.00, 1997.00, 2001.00)]).trades[0]
        # Risque de 2.00 ; excursion favorable maximale = 2001 - 1999 = 2.00
        assert trade.mfe_r == pytest.approx(1.0)
        # Excursion defavorable = 1998 - 1999 = -1.00, soit -0.5 R
        assert trade.mae_r == pytest.approx(-0.5)
