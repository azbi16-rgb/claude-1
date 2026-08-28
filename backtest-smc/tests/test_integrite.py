"""Tests d'integrite du systeme.

Ce fichier contient les deux verifications qui decident si l'ensemble vaut
quelque chose :

  * aucun signal ne doit dependre d'une barre posterieure a sa generation ;
  * sur du bruit pur, le modele doit perdre exactement ce que coutent les
    frais, jamais gagner.

Un backtest qui echoue ici est un backtest qui ment, quelle que soit la
beaute de sa courbe.
"""

from __future__ import annotations

import numpy as np
import pytest

from conftest import RACINE, config_neutre
from smc.config import ConfigBacktest, Couts, ParamsSMC, Risque, Sessions
from smc.engine import MoteurBacktest, lancer_backtest
from smc.metrics import calculer_statistiques
from smc.signals import GenerateurSignaux


def _config_reelle() -> ConfigBacktest:
    """Configuration proche des conditions de marche."""
    return ConfigBacktest(
        couts=Couts(spread=0.25, utiliser_spread_donnees=True, commission_par_lot_ar=7.0),
        risque=Risque(capital_initial=10_000.0, risque_par_trade_pct=0.5),
        sessions=Sessions(actif=True),
        smc=ParamsSMC(),
    )


class TestAbsenceDeLookAhead:
    """La verification centrale : rejouer chaque decision a l'aveugle.

    Pour chaque ordre produit sur la serie complete, on relance la lecture
    SMC sur une serie tronquee juste apres la barre qui a genere le signal.
    Si le meme ordre ressort avec les memes prix, c'est qu'aucune barre
    future n'est intervenue dans la decision.
    """

    def test_signaux_identiques_sur_serie_tronquee(self, serie_synthetique):
        config = _config_reelle()
        complet = GenerateurSignaux(serie_synthetique, config).generer()
        assert len(complet) >= 20, "echantillon trop maigre pour conclure"

        # Un echantillon regulier couvre le debut et la fin de la periode.
        pas = max(1, len(complet) // 12)
        echantillon = complet[::pas][:12]

        for ordre in echantillon:
            tronquee = serie_synthetique.sous_serie(0, ordre.genere_a + 1)
            partiels = GenerateurSignaux(tronquee, config).generer()
            # Un meme retournement de structure peut cloturer plusieurs
            # balayages : l'identite d'un ordre est donc le couple
            # (barre du CHoCH, barre du balayage).
            correspondants = [
                o
                for o in partiels
                if o.genere_a == ordre.genere_a and o.index_sweep == ordre.index_sweep
            ]

            assert correspondants, (
                f"L'ordre genere a la barre {ordre.genere_a} depuis le balayage "
                f"{ordre.index_sweep} disparait quand on coupe la serie a cet "
                "instant : il utilisait une barre future."
            )
            rejoue = correspondants[0]
            assert rejoue.direction == ordre.direction
            assert rejoue.prix_limite == pytest.approx(ordre.prix_limite)
            assert rejoue.stop == pytest.approx(ordre.stop)
            assert rejoue.objectif == pytest.approx(ordre.objectif)
            assert rejoue.expire_a == ordre.expire_a
            assert rejoue.type_zone == ordre.type_zone

    def test_le_jeu_d_ordres_connu_a_un_instant_est_stable(self, serie_synthetique):
        """Verification complementaire : rien n'apparait ni ne disparait.

        A une barre donnee, l'ensemble des ordres deja produits doit etre
        exactement le meme, qu'on ait ou non la suite de la serie sous les
        yeux.
        """
        config = _config_reelle()
        complet = GenerateurSignaux(serie_synthetique, config).generer()
        assert complet

        for coupure in (len(serie_synthetique) // 3, len(serie_synthetique) // 2):
            attendus = {
                (o.genere_a, o.index_sweep, round(o.prix_limite, 4), round(o.stop, 4))
                for o in complet
                if o.genere_a < coupure
            }
            tronquee = serie_synthetique.sous_serie(0, coupure)
            obtenus = {
                (o.genere_a, o.index_sweep, round(o.prix_limite, 4), round(o.stop, 4))
                for o in GenerateurSignaux(tronquee, config).generer()
            }
            assert obtenus == attendus, (
                f"A la barre {coupure}, {len(attendus ^ obtenus)} ordres different "
                "selon que la suite de la serie est visible ou non."
            )

    def test_ordre_jamais_actif_avant_sa_generation(self, serie_synthetique):
        config = _config_reelle()
        for ordre in GenerateurSignaux(serie_synthetique, config).generer():
            assert ordre.actif_de > ordre.genere_a
            assert ordre.index_choch <= ordre.genere_a
            assert ordre.index_sweep < ordre.index_choch

    def test_aucune_entree_sur_la_barre_du_signal(self, serie_synthetique):
        config = _config_reelle()
        resultat = lancer_backtest(serie_synthetique, config)
        ordres = {o.genere_a: o for o in GenerateurSignaux(serie_synthetique, config).generer()}
        for trade in resultat.trades:
            ordre = ordres.get(trade.index_choch)
            if ordre is not None:
                assert trade.index_entree >= ordre.actif_de

    def test_troncature_ne_change_pas_la_structure_passee(self, serie_synthetique):
        """Les swings et cassures deja connus ne bougent pas quand on coupe."""
        from smc.structure import EtatStructure

        params = ParamsSMC()
        complet = EtatStructure(serie_synthetique, params)
        coupure = len(serie_synthetique) // 2
        tronque = EtatStructure(serie_synthetique.sous_serie(0, coupure), params)

        connus_complet = [s for s in complet.swings if s.connu_a < coupure]
        connus_tronque = [s for s in tronque.swings if s.connu_a < coupure]
        assert len(connus_complet) == len(connus_tronque)
        for a, b in zip(connus_complet, connus_tronque):
            assert (a.index, a.prix, a.type) == (b.index, b.prix, b.type)

        cassures_complet = [c.index for c in complet.cassures if c.index < coupure]
        cassures_tronque = [c.index for c in tronque.cassures if c.index < coupure]
        assert cassures_complet == cassures_tronque


class TestTemoinDeBruit:
    """Sur une marche aleatoire, le modele ne doit rien trouver.

    Une marche aleatoire ne contient aucune structure exploitable. Le
    resultat attendu est donc une perte, du montant des frictions. Un
    resultat positif signalerait une fuite d'information.
    """

    @staticmethod
    def _serie_bruit(graine: int, jours: int = 90):
        import sys

        sys.path.insert(0, str(RACINE / "outils"))
        from generer_donnees import generer

        from smc.data import vers_serie

        df = generer(jours=jours, graine=graine).set_index("datetime")
        return vers_serie(df, pas_minutes=5)

    def test_esperance_negative_sur_plusieurs_tirages(self):
        config = _config_reelle()
        total_r = 0.0
        total_trades = 0
        details = []
        for graine in (11, 22, 33, 44):
            serie = self._serie_bruit(graine)
            resultat = lancer_backtest(serie, config)
            stats = calculer_statistiques(resultat)
            total_r += stats.esperance_r * stats.nb_trades
            total_trades += stats.nb_trades
            details.append((graine, stats.nb_trades, round(stats.esperance_r, 4)))

        assert total_trades >= 50, f"pas assez de trades : {details}"
        esperance = total_r / total_trades
        assert esperance < 0, (
            "Le modele degage un profit sur du bruit pur, ce qui est "
            f"impossible sans fuite d'information. Detail : {details}"
        )

    def test_sans_frais_le_bruit_reste_proche_de_zero(self):
        """Frictions retirees, l'esperance doit tourner autour de zero.

        La borne est large : avec quelques centaines de trades, la
        fluctuation d'echantillonnage seule justifie un ecart notable. Le
        test attrape une derive franche, pas un bruit statistique.
        """
        config = config_neutre(sessions=Sessions(actif=True))
        total_r = 0.0
        total_trades = 0
        for graine in (55, 66, 77):
            serie = self._serie_bruit(graine)
            resultat = lancer_backtest(serie, config)
            total_r += float(resultat.r_multiples().sum())
            total_trades += len(resultat.trades)

        assert total_trades >= 30
        esperance = total_r / total_trades
        assert -0.35 < esperance < 0.35, (
            f"Esperance de {esperance:+.4f} R sur du bruit sans frais : "
            "une derive de cette ampleur trahit un biais de simulation."
        )


class TestCoherenceDesTrades:
    """Invariants que tout journal de trades doit respecter."""

    @staticmethod
    @pytest.fixture(scope="class")
    def resultat():
        serie = TestTemoinDeBruit._serie_bruit(2024, jours=120)
        return serie, lancer_backtest(serie, _config_reelle())

    def test_chronologie(self, resultat):
        _, sortie = resultat
        for trade in sortie.trades:
            assert trade.index_sortie >= trade.index_entree
            assert trade.date_sortie >= trade.date_entree
            assert trade.duree_barres >= 0

    def test_pas_de_chevauchement(self, resultat):
        _, sortie = resultat
        precedent = -1
        for trade in sortie.trades:
            assert trade.index_entree > precedent, "deux positions se chevauchent"
            precedent = trade.index_sortie

    def test_comptabilite_exacte(self, resultat):
        _, sortie = resultat
        capital = sortie.config.risque.capital_initial
        for trade in sortie.trades:
            assert trade.pnl_net == pytest.approx(
                trade.pnl_brut - trade.commission + trade.swap
            )
            assert trade.capital_avant == pytest.approx(capital)
            capital += trade.pnl_net
            assert trade.capital_apres == pytest.approx(capital)
        assert sortie.capital_final == pytest.approx(capital)

    def test_les_prix_restent_dans_les_barres(self, resultat):
        serie, sortie = resultat
        for trade in sortie.trades:
            i = trade.index_entree
            # Le prix comptable inclut le spread : on tolere une marge d'un
            # dollar autour de la fourchette de la barre.
            assert serie.low[i] - 1.0 <= trade.prix_entree <= serie.high[i] + 1.0

    def test_perte_bornee_hors_gap(self, resultat):
        """Sans gap, une perte ne peut pas depasser sensiblement 1 R."""
        _, sortie = resultat
        pertes = [t.r_multiple for t in sortie.trades if t.raison_sortie == "sl"]
        if pertes:
            # La marge couvre commission et slippage.
            assert min(pertes) > -2.0
            assert float(np.median(pertes)) > -1.5

    def test_reproductibilite(self):
        serie = TestTemoinDeBruit._serie_bruit(321, jours=60)
        config = _config_reelle()
        premier = lancer_backtest(serie, config)
        second = lancer_backtest(serie, config)
        assert len(premier.trades) == len(second.trades)
        assert premier.capital_final == pytest.approx(second.capital_final)


class TestCoherenceDesDeuxTemoins:
    """Le taux neutre theorique doit retomber sur le temoin mesure.

    Deux chemins independants aboutissent au meme nombre : d'un cote la
    formule (R - s) / 2R, de l'autre des milliers d'entrees tirees au sort
    passees dans le moteur. Leur accord valide a la fois le raisonnement et
    la mecanique d'execution ; leur desaccord signalerait une erreur dans
    l'une des deux.
    """

    def test_formule_et_tirage_au_sort_concordent(self):
        from smc.robustness import temoin_aleatoire

        serie = TestTemoinDeBruit._serie_bruit(1515, jours=150)
        config = _config_reelle()
        resultat = lancer_backtest(serie, config)
        stats = calculer_statistiques(resultat)
        if stats.nb_trades < 40:
            pytest.skip("effectif insuffisant pour comparer")

        temoin = temoin_aleatoire(serie, config, stats, nb_tirages=20)
        assert temoin is not None

        ecart = abs(stats.taux_neutre - temoin.taux_reussite_moyen)
        assert ecart < 6.0, (
            f"Le taux neutre theorique ({stats.taux_neutre:.2f} %) s'ecarte de "
            f"{ecart:.2f} points du temoin mesure "
            f"({temoin.taux_reussite_moyen:.2f} %)."
        )

    def test_le_taux_neutre_reste_sous_cinquante_pourcent(self):
        """Avec un spread strictement positif, l'entree neutre perd toujours."""
        serie = TestTemoinDeBruit._serie_bruit(1616, jours=90)
        stats = calculer_statistiques(lancer_backtest(serie, _config_reelle()))
        if stats.nb_trades == 0:
            pytest.skip("aucun trade")
        assert 0.0 < stats.taux_neutre < 50.0


class TestResolutionIntrabar:
    """Le mode M1 doit trancher les barres ambigues, pas les deviner."""

    def test_le_mode_intrabar_change_le_verdict_des_barres_ambigues(self):
        import sys

        sys.path.insert(0, str(RACINE / "outils"))
        from generer_donnees import generer, generer_m1

        from smc.data import vers_serie

        df = generer(jours=30, graine=808)
        df_m1 = generer_m1(df, graine=809)
        serie = vers_serie(df.set_index("datetime"), pas_minutes=5)
        serie_m1 = vers_serie(df_m1.set_index("datetime"), pas_minutes=1)

        config = _config_reelle()
        generateur = GenerateurSignaux(serie, config)
        ordres = generateur.generer()
        if not ordres:
            pytest.skip("aucun signal sur cette periode")

        pessimiste = MoteurBacktest(serie, config).executer(ordres)
        intrabar = MoteurBacktest(
            serie, config.avec(politique_ambigu="intrabar"), serie_m1=serie_m1
        ).executer(ordres)

        assert len(pessimiste.trades) == len(intrabar.trades)
        if pessimiste.nb_barres_ambigues > 0:
            # Le mode pessimiste ne peut jamais faire mieux que la resolution
            # a la minute : il attribue toutes les barres douteuses au stop.
            assert intrabar.capital_final >= pessimiste.capital_final
