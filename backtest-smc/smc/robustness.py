"""Controles de robustesse.

Un bon resultat sur une periode ne prouve rien. Trois questions sont posees
ici, et ce sont les trois qui font echouer la plupart des modeles :

  * l'avantage tient-il sur toutes les sous-periodes ? (analyse glissante)
  * quelle sequence de pertes faut-il etre pret a encaisser ? (Monte-Carlo)
  * fait-on mieux qu'une entree tiree au sort ? (temoin aleatoire)

Le temoin aleatoire est le plus severe : sur un ratio 1:1, une entree au
hasard obtient deja pres de 50 % de reussite. Si le modele n'est pas
nettement au-dessus, sa lecture du marche n'apporte rien.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .config import ConfigBacktest
from .data import Serie
from .engine import MoteurBacktest, ResultatBacktest, lancer_backtest
from .metrics import Statistiques, calculer_statistiques, survie_binomiale
from .signals import GenerateurSignaux, OrdreProjete


@dataclass
class SegmentWalkForward:
    """Performance sur une tranche temporelle."""

    numero: int
    debut: np.datetime64
    fin: np.datetime64
    nb_trades: int
    taux_reussite: float
    esperance_r: float
    somme_r: float
    facteur_profit: float


@dataclass
class ResultatMonteCarlo:
    """Distribution des trajectoires possibles a partir des memes trades."""

    nb_simulations: int
    r_final_p05: float
    r_final_median: float
    r_final_p95: float
    drawdown_p50: float
    drawdown_p95: float
    drawdown_p99: float
    pire_drawdown: float
    proba_perte: float  # part des trajectoires finissant negatives
    plus_longue_serie_pertes_p95: int


@dataclass
class ResultatTemoin:
    """Comparaison entre le modele et des entrees tirees au sort."""

    nb_tirages: int
    nb_trades_moyen: float
    taux_reussite_moyen: float
    taux_reussite_p95: float
    esperance_r_moyenne: float
    taux_reussite_modele: float
    esperance_r_modele: float
    percentile_du_modele: float  # rang du modele dans la distribution temoin
    verdict: str


@dataclass
class RapportRobustesse:
    segments: list[SegmentWalkForward] = field(default_factory=list)
    monte_carlo: ResultatMonteCarlo | None = None
    temoin: ResultatTemoin | None = None


# --------------------------------------------------------------------------
# Analyse glissante
# --------------------------------------------------------------------------


def walk_forward(resultat: ResultatBacktest, nb_segments: int = 6) -> list[SegmentWalkForward]:
    """Decoupe les trades en tranches consecutives d'effectif egal.

    Le decoupage se fait sur les trades et non sur le calendrier : chaque
    segment porte alors le meme poids statistique.
    """
    trades = resultat.trades
    if len(trades) < nb_segments or nb_segments < 2:
        return []

    bornes = np.linspace(0, len(trades), nb_segments + 1).astype(int)
    segments: list[SegmentWalkForward] = []
    for k in range(nb_segments):
        tranche = trades[bornes[k] : bornes[k + 1]]
        if not tranche:
            continue
        r = np.array([t.r_multiple for t in tranche])
        gains = float(r[r > 0].sum())
        pertes = float(-r[r < 0].sum())
        segments.append(
            SegmentWalkForward(
                numero=k + 1,
                debut=tranche[0].date_entree,
                fin=tranche[-1].date_sortie,
                nb_trades=len(tranche),
                taux_reussite=100.0 * float((r > 0).sum()) / len(tranche),
                esperance_r=float(r.mean()),
                somme_r=float(r.sum()),
                facteur_profit=gains / pertes if pertes > 0 else float("inf"),
            )
        )
    return segments


# --------------------------------------------------------------------------
# Monte-Carlo
# --------------------------------------------------------------------------


def monte_carlo(
    resultat: ResultatBacktest, nb_simulations: int = 5000, graine: int = 12345
) -> ResultatMonteCarlo | None:
    """Reechantillonne l'ordre des trades pour explorer les trajectoires.

    Le tirage se fait avec remise sur les multiples de R observes. On
    conserve donc la distribution des resultats mais on casse leur ordre :
    la sequence realisee n'est qu'une realisation parmi d'autres, et ce sont
    les mauvaises qui dimensionnent le compte.
    """
    r = resultat.r_multiples()
    if r.size < 10:
        return None

    generateur = np.random.default_rng(graine)
    n = r.size
    tirages = generateur.choice(r, size=(nb_simulations, n), replace=True)

    cumuls = np.cumsum(tirages, axis=1)
    finaux = cumuls[:, -1]

    pics = np.maximum.accumulate(cumuls, axis=1)
    drawdowns = (pics - cumuls).max(axis=1)

    # Plus longue serie de pertes par trajectoire.
    pertes = tirages < 0
    series = np.zeros(nb_simulations, dtype=np.int32)
    courant = np.zeros(nb_simulations, dtype=np.int32)
    for colonne in range(n):
        courant = np.where(pertes[:, colonne], courant + 1, 0)
        series = np.maximum(series, courant)

    return ResultatMonteCarlo(
        nb_simulations=nb_simulations,
        r_final_p05=float(np.percentile(finaux, 5)),
        r_final_median=float(np.percentile(finaux, 50)),
        r_final_p95=float(np.percentile(finaux, 95)),
        drawdown_p50=float(np.percentile(drawdowns, 50)),
        drawdown_p95=float(np.percentile(drawdowns, 95)),
        drawdown_p99=float(np.percentile(drawdowns, 99)),
        pire_drawdown=float(drawdowns.max()),
        proba_perte=float((finaux < 0).mean()),
        plus_longue_serie_pertes_p95=int(np.percentile(series, 95)),
    )


# --------------------------------------------------------------------------
# Temoin aleatoire
# --------------------------------------------------------------------------


def _ordres_aleatoires(
    serie: Serie,
    modele: list[OrdreProjete],
    config: ConfigBacktest,
    generateur: np.random.Generator,
) -> list[OrdreProjete]:
    """Fabrique un jeu d'ordres factices calques sur le modele.

    On conserve tout ce qui n'est pas la lecture du marche : le nombre de
    trades, la distribution des distances de stop, le ratio 1:1 et les
    heures d'activite. Seuls le moment precis et le sens sont tires au sort.
    La comparaison isole donc exactement ce que le modele pretend apporter.
    """
    if not modele:
        return []

    distances = np.array([abs(o.prix_limite - o.stop) for o in modele])
    barres_admissibles = [
        i
        for i in range(len(serie) - 2)
        if config.sessions.autorise(
            int(serie.heures[i]), int(serie.jours_semaine[i])
        )
    ]
    if not barres_admissibles:
        return []

    choix = generateur.choice(len(barres_admissibles), size=len(modele), replace=False
                              if len(modele) <= len(barres_admissibles) else True)
    ordres: list[OrdreProjete] = []
    for k, position in enumerate(choix):
        i = barres_admissibles[int(position)]
        direction = 1 if generateur.random() < 0.5 else -1
        distance = float(generateur.choice(distances))
        # Entree au marche a la cloture : un ordre limite place au hasard ne
        # serait pas comparable, son taux de remplissage n'aurait aucun sens.
        prix = float(serie.close[i])
        stop = prix - direction * distance
        objectif = prix + direction * distance * config.smc.ratio_rr
        ordres.append(
            OrdreProjete(
                direction=direction,
                prix_limite=prix,
                stop=config.instrument.arrondir_prix(stop),
                objectif=config.instrument.arrondir_prix(objectif),
                genere_a=i,
                actif_de=i + 1,
                expire_a=i + 1,  # a prendre a la barre suivante, ou rien
                index_sweep=i,
                index_choch=i,
                type_zone="aleatoire",
                zone_haut=prix,
                zone_bas=prix,
                extreme_sweep=prix,
                niveau_liquidite=prix,
            )
        )
    ordres.sort(key=lambda o: o.actif_de)
    return ordres


def temoin_aleatoire(
    serie: Serie,
    config: ConfigBacktest,
    stats_modele: Statistiques,
    nb_tirages: int = 40,
    serie_m1: Serie | None = None,
) -> ResultatTemoin | None:
    """Rejoue le meme moteur avec des entrees tirees au sort.

    Le verdict compare le taux de reussite du modele au 95e centile de la
    distribution temoin : etre au-dessus de la moyenne ne suffit pas, il
    faut sortir du bruit.
    """
    generateur_signaux = GenerateurSignaux(serie, config)
    ordres_modele = generateur_signaux.generer()
    if not ordres_modele or stats_modele.nb_trades == 0:
        return None

    rng = np.random.default_rng(config.graine)
    taux: list[float] = []
    esperances: list[float] = []
    effectifs: list[int] = []

    for _ in range(nb_tirages):
        ordres = _ordres_aleatoires(serie, ordres_modele, config, rng)
        if not ordres:
            continue
        moteur = MoteurBacktest(serie, config, serie_m1=serie_m1)
        resultat = moteur.executer(ordres)
        if not resultat.trades:
            continue
        r = resultat.r_multiples()
        taux.append(100.0 * float((r > 0).sum()) / r.size)
        esperances.append(float(r.mean()))
        effectifs.append(r.size)

    if not taux:
        return None

    tableau = np.array(taux)
    percentile = 100.0 * float((tableau < stats_modele.taux_reussite).mean())
    p95 = float(np.percentile(tableau, 95))

    if stats_modele.taux_reussite > p95 and stats_modele.esperance_r > 0:
        verdict = "Le modele bat nettement le tirage au sort."
    elif stats_modele.taux_reussite > float(tableau.mean()):
        verdict = "Le modele est au-dessus du hasard, mais pas hors de son bruit."
    else:
        verdict = "Le modele ne fait pas mieux qu'une entree au hasard."

    return ResultatTemoin(
        nb_tirages=len(taux),
        nb_trades_moyen=float(np.mean(effectifs)),
        taux_reussite_moyen=float(tableau.mean()),
        taux_reussite_p95=p95,
        esperance_r_moyenne=float(np.mean(esperances)),
        taux_reussite_modele=stats_modele.taux_reussite,
        esperance_r_modele=stats_modele.esperance_r,
        percentile_du_modele=percentile,
        verdict=verdict,
    )


# --------------------------------------------------------------------------
# Sensibilite aux parametres
# --------------------------------------------------------------------------


def balayer_parametre(
    serie: Serie,
    config: ConfigBacktest,
    nom: str,
    valeurs: list,
    serie_m1: Serie | None = None,
) -> list[tuple]:
    """Rejoue le backtest en faisant varier un parametre SMC.

    Un modele solide degrade doucement quand on bouge un reglage. Un pic
    isole entoure de resultats mediocres est le signe d'un surajustement.
    """
    from dataclasses import replace

    resultats: list[tuple] = []
    for valeur in valeurs:
        params = replace(config.smc, **{nom: valeur})
        variante = config.avec(smc=params)
        resultat = lancer_backtest(serie, variante, serie_m1=serie_m1)
        stats = calculer_statistiques(resultat)
        resultats.append(
            (
                valeur,
                stats.nb_trades,
                stats.taux_reussite,
                stats.esperance_r,
                stats.esperance_r * stats.nb_trades,
            )
        )
    return resultats


def analyser_robustesse(
    serie: Serie,
    config: ConfigBacktest,
    resultat: ResultatBacktest,
    stats: Statistiques,
    *,
    nb_segments: int = 6,
    nb_simulations: int = 5000,
    nb_tirages_temoin: int = 40,
    serie_m1: Serie | None = None,
) -> RapportRobustesse:
    """Execute l'ensemble des controles."""
    return RapportRobustesse(
        segments=walk_forward(resultat, nb_segments),
        monte_carlo=monte_carlo(resultat, nb_simulations, config.graine),
        temoin=temoin_aleatoire(
            serie, config, stats, nb_tirages_temoin, serie_m1=serie_m1
        ),
    )
