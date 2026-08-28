"""Statistiques de performance et tests de significativite.

Sur un ratio 1:1, la seule question qui compte est : le taux de reussite
observe depasse-t-il, de facon statistiquement credible, le taux d'equilibre
impose par les frais ? Ce module y repond avec un intervalle de confiance et
un test binomial, plutot qu'avec un pourcentage brut qui ne prouve rien.
"""

from __future__ import annotations

import math
from collections import defaultdict
from dataclasses import dataclass, field

import numpy as np

from .engine import ResultatBacktest, Trade

# Nombre de barres M5 dans une annee de marche : 288 par jour, 5 jours par
# semaine, 52 semaines. Sert a annualiser le ratio de Sharpe.
BARRES_M5_PAR_AN = 288 * 5 * 52


def _phi(x: float) -> float:
    """Fonction de repartition de la loi normale centree reduite."""
    return 0.5 * (1.0 + math.erf(x / math.sqrt(2.0)))


def intervalle_wilson(succes: int, total: int, z: float = 1.96) -> tuple[float, float]:
    """Intervalle de confiance de Wilson pour une proportion.

    Prefere a l'intervalle normal : il reste valide sur petits effectifs et
    ne deborde jamais de [0, 1].
    """
    if total == 0:
        return (0.0, 0.0)
    p = succes / total
    denominateur = 1 + z**2 / total
    centre = (p + z**2 / (2 * total)) / denominateur
    ecart = z * math.sqrt(p * (1 - p) / total + z**2 / (4 * total**2)) / denominateur
    return (max(0.0, centre - ecart), min(1.0, centre + ecart))


def survie_binomiale(k: int, n: int, p: float) -> float:
    """P(X >= k) pour X binomiale(n, p).

    Calcul exact tant que l'effectif reste raisonnable, approximation
    normale avec correction de continuite au-dela : la difference est
    negligeable et le calcul exact deviendrait couteux.
    """
    if n <= 0:
        return 1.0
    if k <= 0:
        return 1.0
    if k > n:
        return 0.0
    if p <= 0.0:
        return 0.0 if k > 0 else 1.0
    if p >= 1.0:
        return 1.0

    if n <= 1000:
        total = 0.0
        for i in range(k, n + 1):
            total += math.comb(n, i) * (p**i) * ((1 - p) ** (n - i))
        return min(1.0, max(0.0, total))

    moyenne = n * p
    ecart = math.sqrt(n * p * (1 - p))
    if ecart == 0:
        return 1.0 if moyenne >= k else 0.0
    return 1.0 - _phi((k - 0.5 - moyenne) / ecart)


@dataclass
class Statistiques:
    """Tableau de bord complet d'une simulation."""

    # Effectifs
    nb_trades: int = 0
    nb_gagnants: int = 0
    nb_perdants: int = 0
    nb_neutres: int = 0

    # Resultats
    capital_initial: float = 0.0
    capital_final: float = 0.0
    rendement_pct: float = 0.0
    pnl_net: float = 0.0
    pnl_brut: float = 0.0
    total_commissions: float = 0.0
    total_swaps: float = 0.0

    # Ratios
    taux_reussite: float = 0.0
    taux_reussite_ic: tuple[float, float] = (0.0, 0.0)
    taux_equilibre: float = 0.0  # taux de reussite requis pour ne rien perdre
    marge_sur_equilibre: float = 0.0  # points de pourcentage au-dessus
    p_value: float = 1.0  # P(observer ce resultat si le modele n'a aucun avantage)
    # Taux de reussite qu'obtiendrait une entree DEPOURVUE d'information, aux
    # memes stops et avec le meme spread. C'est la vraie reference : le modele
    # ne prouve quelque chose qu'en s'en ecartant nettement vers le haut.
    taux_neutre: float = 0.0
    apport_lecture: float = 0.0  # points gagnes par rapport a l'entree neutre
    esperance_r: float = 0.0
    esperance_monetaire: float = 0.0
    gain_moyen_r: float = 0.0
    perte_moyenne_r: float = 0.0
    facteur_profit: float = 0.0
    sqn: float = 0.0
    t_statistique: float = 0.0
    sharpe_annualise: float = 0.0
    sortino_annualise: float = 0.0

    # Risque
    drawdown_max_pct: float = 0.0
    drawdown_max_monetaire: float = 0.0
    drawdown_max_r: float = 0.0
    duree_drawdown_max: int = 0
    plus_longue_serie_pertes: int = 0
    plus_longue_serie_gains: int = 0

    # Execution
    taux_remplissage: float = 0.0
    nb_barres_ambigues: int = 0
    part_ambigue_pct: float = 0.0
    duree_moyenne_barres: float = 0.0
    mfe_moyen_r: float = 0.0
    mae_moyen_r: float = 0.0
    mae_moyen_gagnants_r: float = 0.0
    risque_prix_moyen: float = 0.0
    cout_moyen_en_r: float = 0.0

    # Repartitions
    par_direction: dict[str, dict] = field(default_factory=dict)
    par_heure: dict[int, dict] = field(default_factory=dict)
    par_jour: dict[str, dict] = field(default_factory=dict)
    par_mois: dict[str, dict] = field(default_factory=dict)
    par_zone: dict[str, dict] = field(default_factory=dict)
    raisons_sortie: dict[str, int] = field(default_factory=dict)


def taux_neutre(trades: list[Trade]) -> float:
    """Probabilite de reussite d'une entree depourvue d'information.

    Le raisonnement, pour un achat servi a l'ask P avec un stop a R sous le
    prix et un objectif a R au-dessus. Au moment du remplissage, le prix
    affiche (le bid) vaut P - s. Il reste donc :

        vers le stop     (P - s) - (P - R) = R - s
        vers l'objectif  (P + R) - (P - s) = R + s

    Pour un marche sans direction privilegiee, la probabilite d'atteindre
    l'objectif avant le stop est le rapport de la distance opposee a la somme
    des deux, soit (R - s) / 2R.

    C'est la raison pour laquelle un ratio 1:1 n'est PAS un pari a pile ou
    face : avec un stop de 2 dollars et un spread de 40 cents sur l'once, une
    entree sans avantage ne gagne que 40 % du temps. Tout ce que la lecture
    du marche doit apporter, c'est l'ecart entre ce chiffre et le taux
    d'equilibre.
    """
    valeurs = []
    for trade in trades:
        risque = trade.risque_prix
        if risque <= 0:
            continue
        # Un spread superieur au risque rendrait le trade perdant d'avance.
        valeurs.append(max(0.0, (risque - trade.spread_entree) / (2.0 * risque)))
    return float(np.mean(valeurs)) if valeurs else 0.0


def _agreger(trades: list[Trade]) -> dict:
    """Sous-total elementaire pour une repartition."""
    if not trades:
        return {"nb": 0, "reussite": 0.0, "somme_r": 0.0, "pnl": 0.0}
    gagnants = sum(1 for t in trades if t.pnl_net > 0)
    return {
        "nb": len(trades),
        "reussite": 100.0 * gagnants / len(trades),
        "somme_r": sum(t.r_multiple for t in trades),
        "pnl": sum(t.pnl_net for t in trades),
    }


def _series_consecutives(valeurs: list[bool]) -> tuple[int, int]:
    """Plus longue serie de True et plus longue serie de False."""
    max_vrai = max_faux = courant_vrai = courant_faux = 0
    for valeur in valeurs:
        if valeur:
            courant_vrai += 1
            courant_faux = 0
            max_vrai = max(max_vrai, courant_vrai)
        else:
            courant_faux += 1
            courant_vrai = 0
            max_faux = max(max_faux, courant_faux)
    return max_vrai, max_faux


def _drawdown(courbe: np.ndarray) -> tuple[float, float, int]:
    """Drawdown maximal en pourcentage, en montant, et sa duree."""
    if len(courbe) < 2:
        return 0.0, 0.0, 0
    pics = np.maximum.accumulate(courbe)
    creux = pics - courbe
    with np.errstate(divide="ignore", invalid="ignore"):
        creux_pct = np.where(pics > 0, 100.0 * creux / pics, 0.0)

    dd_montant = float(creux.max())
    dd_pct = float(creux_pct.max())

    # Duree : plus longue plage sans nouveau sommet.
    duree = duree_max = 0
    sommet = courbe[0]
    for valeur in courbe[1:]:
        if valeur >= sommet:
            sommet = valeur
            duree = 0
        else:
            duree += 1
            duree_max = max(duree_max, duree)
    return dd_pct, dd_montant, duree_max


def calculer_statistiques(resultat: ResultatBacktest) -> Statistiques:
    """Construit le tableau de bord a partir d'une simulation."""
    trades = resultat.trades
    stats = Statistiques()
    stats.capital_initial = resultat.config.risque.capital_initial
    stats.capital_final = resultat.capital_final
    stats.taux_remplissage = resultat.taux_remplissage
    stats.nb_barres_ambigues = resultat.nb_barres_ambigues

    if not trades:
        return stats

    r = np.array([t.r_multiple for t in trades], dtype=np.float64)
    pnl = np.array([t.pnl_net for t in trades], dtype=np.float64)

    stats.nb_trades = len(trades)
    stats.nb_gagnants = int((pnl > 0).sum())
    stats.nb_perdants = int((pnl < 0).sum())
    stats.nb_neutres = int((pnl == 0).sum())

    stats.pnl_net = float(pnl.sum())
    stats.pnl_brut = float(sum(t.pnl_brut for t in trades))
    stats.total_commissions = float(sum(t.commission for t in trades))
    stats.total_swaps = float(sum(t.swap for t in trades))
    stats.rendement_pct = 100.0 * (stats.capital_final / stats.capital_initial - 1.0)

    stats.taux_reussite = 100.0 * stats.nb_gagnants / stats.nb_trades
    stats.taux_reussite_ic = tuple(
        100.0 * borne for borne in intervalle_wilson(stats.nb_gagnants, stats.nb_trades)
    )

    gains = r[r > 0]
    pertes = r[r < 0]
    stats.gain_moyen_r = float(gains.mean()) if gains.size else 0.0
    stats.perte_moyenne_r = float(pertes.mean()) if pertes.size else 0.0
    stats.esperance_r = float(r.mean())
    stats.esperance_monetaire = float(pnl.mean())

    somme_gains = float(gains.sum())
    somme_pertes = float(-pertes.sum())
    stats.facteur_profit = (
        somme_gains / somme_pertes if somme_pertes > 0 else float("inf")
    )

    # --- Taux d'equilibre ------------------------------------------------
    # Determine empiriquement a partir des gains et pertes REELS, frais
    # compris : c'est le taux de reussite en dessous duquel le modele perd
    # de l'argent, quel que soit le ratio affiche sur le papier.
    if gains.size and pertes.size:
        g, p = stats.gain_moyen_r, stats.perte_moyenne_r
        if g - p != 0:
            stats.taux_equilibre = 100.0 * (-p) / (g - p)
    elif not pertes.size:
        stats.taux_equilibre = 0.0
    else:
        stats.taux_equilibre = 100.0
    stats.marge_sur_equilibre = stats.taux_reussite - stats.taux_equilibre

    # Probabilite d'obtenir au moins autant de gagnants si le modele n'avait
    # aucun avantage, c'est-a-dire s'il tombait juste au taux d'equilibre.
    stats.p_value = survie_binomiale(
        stats.nb_gagnants, stats.nb_trades, stats.taux_equilibre / 100.0
    )

    stats.taux_neutre = 100.0 * taux_neutre(trades)
    stats.apport_lecture = stats.taux_reussite - stats.taux_neutre

    # --- Dispersion -------------------------------------------------------
    ecart = float(r.std(ddof=1)) if len(r) > 1 else 0.0
    if ecart > 0:
        stats.sqn = math.sqrt(len(r)) * stats.esperance_r / ecart
        stats.t_statistique = stats.sqn

    duree_moyenne = float(np.mean([t.duree_barres for t in trades]))
    stats.duree_moyenne_barres = duree_moyenne

    # Annualisation : on rapporte la performance par trade a la frequence
    # effective observee sur la periode simulee.
    if len(resultat.trades) > 1 and resultat.debut is not None:
        span_barres = trades[-1].index_sortie - trades[0].index_entree
        if span_barres > 0:
            trades_par_an = len(trades) * BARRES_M5_PAR_AN / span_barres
            if ecart > 0:
                stats.sharpe_annualise = (
                    stats.esperance_r / ecart * math.sqrt(max(trades_par_an, 1e-9))
                )
            negatifs = r[r < 0]
            ecart_bas = float(negatifs.std(ddof=1)) if len(negatifs) > 1 else 0.0
            if ecart_bas > 0:
                stats.sortino_annualise = (
                    stats.esperance_r / ecart_bas * math.sqrt(max(trades_par_an, 1e-9))
                )

    # --- Risque -----------------------------------------------------------
    courbe = resultat.courbe_capital()
    stats.drawdown_max_pct, stats.drawdown_max_monetaire, stats.duree_drawdown_max = (
        _drawdown(courbe)
    )
    courbe_r = np.concatenate(([0.0], np.cumsum(r)))
    pics_r = np.maximum.accumulate(courbe_r)
    stats.drawdown_max_r = float((pics_r - courbe_r).max())

    gagnant_par_trade = [t.pnl_net > 0 for t in trades]
    stats.plus_longue_serie_gains, stats.plus_longue_serie_pertes = _series_consecutives(
        gagnant_par_trade
    )

    # --- Execution --------------------------------------------------------
    stats.part_ambigue_pct = 100.0 * resultat.nb_barres_ambigues / stats.nb_trades
    stats.mfe_moyen_r = float(np.mean([t.mfe_r for t in trades]))
    stats.mae_moyen_r = float(np.mean([t.mae_r for t in trades]))
    gagnants_trades = [t for t in trades if t.pnl_net > 0]
    stats.mae_moyen_gagnants_r = (
        float(np.mean([t.mae_r for t in gagnants_trades])) if gagnants_trades else 0.0
    )
    stats.risque_prix_moyen = float(np.mean([t.risque_prix for t in trades]))

    # Poids des frais rapporte au risque engage : la mesure qui dit combien
    # le courtier prend sur chaque unite de risque.
    couts_r = [
        (t.commission - t.swap) / t.risque_monetaire
        for t in trades
        if t.risque_monetaire > 0
    ]
    stats.cout_moyen_en_r = float(np.mean(couts_r)) if couts_r else 0.0

    # --- Repartitions -----------------------------------------------------
    stats.par_direction = {
        "achat": _agreger([t for t in trades if t.direction == 1]),
        "vente": _agreger([t for t in trades if t.direction == -1]),
    }

    par_heure: dict[int, list[Trade]] = defaultdict(list)
    par_jour: dict[str, list[Trade]] = defaultdict(list)
    par_mois: dict[str, list[Trade]] = defaultdict(list)
    par_zone: dict[str, list[Trade]] = defaultdict(list)
    noms_jours = ("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")
    for trade in trades:
        par_heure[trade.heure_entree].append(trade)
        jour_index = int((trade.date_entree.astype("datetime64[D]").astype(int) + 3) % 7)
        par_jour[noms_jours[jour_index]].append(trade)
        mois = str(trade.date_entree.astype("datetime64[M]"))
        par_mois[mois].append(trade)
        par_zone[trade.type_zone].append(trade)

    stats.par_heure = {h: _agreger(v) for h, v in sorted(par_heure.items())}
    stats.par_jour = {j: _agreger(v) for j, v in par_jour.items()}
    stats.par_mois = {m: _agreger(v) for m, v in sorted(par_mois.items())}
    stats.par_zone = {z: _agreger(v) for z, v in par_zone.items()}

    raisons: dict[str, int] = defaultdict(int)
    for trade in trades:
        raisons[trade.raison_sortie] += 1
    stats.raisons_sortie = dict(raisons)

    return stats
