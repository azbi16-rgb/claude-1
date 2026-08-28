"""Liquidite : pools de sommets egaux et balayages (sweeps).

Le balayage est le declencheur du modele : le prix depasse un extremum
anterieur - la ou dorment les stops - puis rentre dans la fourchette. Ce
rejet signale que le depassement servait a remplir des ordres, pas a
poursuivre.
"""

from __future__ import annotations

from dataclasses import dataclass

from .config import ParamsSMC
from .data import Serie
from .structure import EtatStructure, Swing


@dataclass(frozen=True)
class Sweep:
    """Balayage d'un niveau de liquidite.

    `direction` designe le sens du SETUP recherche : balayer des sommets
    (liquidite acheteuse) prepare une vente, donc `direction = -1`.
    """

    index: int  # barre qui balaie puis rejette
    direction: int  # +1 setup acheteur, -1 setup vendeur
    niveau: float  # niveau de liquidite pris
    extreme: float  # extremum atteint pendant le balayage
    nb_niveaux: int  # nombre de swings emportes (pool d'egalites)
    connu_a: int  # egal a `index` : le rejet est acquis a la cloture


def _pool_egal(
    swings: list[Swing], reference: float, tolerance: float
) -> list[Swing]:
    """Swings dont le prix est egal a `reference`, a la tolerance pres."""
    return [s for s in swings if abs(s.prix - reference) <= tolerance]


def detecter_sweeps(
    serie: Serie, etat: EtatStructure, params: ParamsSMC
) -> list[Sweep]:
    """Recense les balayages barre par barre.

    Conditions retenues pour un balayage de sommets :
      1. le haut de la barre depasse un swing haut connu ;
      2. la cloture revient sous ce swing (rejet effectif) ;
      3. le swing n'a pas deja ete balaye.

    La cloture sous le niveau est exigee : sans elle, on confondrait un
    balayage avec une cassure haussiere ordinaire.
    """
    sweeps: list[Sweep] = []
    n = len(serie)
    haut, bas, cloture = serie.high, serie.low, serie.close

    # Niveaux encore intacts, alimentes au fil des confirmations. On procede
    # de facon incrementale, exactement comme un operateur qui ajoute une
    # ligne sur son graphique quand un sommet se forme et l'efface quand il
    # est pris.
    hauts_actifs: list[Swing] = []
    bas_actifs: list[Swing] = []
    par_confirmation: dict[int, list[Swing]] = {}
    for swing in etat.swings:
        par_confirmation.setdefault(swing.connu_a, []).append(swing)

    for i in range(n):
        for swing in par_confirmation.get(i, ()):
            cible_liste = hauts_actifs if swing.type == "haut" else bas_actifs
            cible_liste.append(swing)
            if len(cible_liste) > params.lookback_liquidite:
                del cible_liste[: len(cible_liste) - params.lookback_liquidite]

        # --- Balayage de sommets : prepare une vente ---------------------
        if hauts_actifs:
            candidats = [
                s
                for s in hauts_actifs
                if s.index < i and haut[i] > s.prix and cloture[i] < s.prix
            ]
            if candidats:
                # Le niveau significatif est le plus bas emporte : c'est lui
                # qui a declenche la cascade de stops.
                cible = min(candidats, key=lambda s: s.prix)
                pool = _pool_egal(candidats, cible.prix, params.tolerance_egalite)
                if not params.exiger_pool_egal or len(pool) >= 2:
                    sweeps.append(
                        Sweep(
                            index=i,
                            direction=-1,
                            niveau=float(cible.prix),
                            extreme=float(haut[i]),
                            nb_niveaux=len(pool),
                            connu_a=i,
                        )
                    )
                pris = {s.index for s in candidats}
                hauts_actifs = [s for s in hauts_actifs if s.index not in pris]

        # --- Balayage de creux : prepare un achat ------------------------
        if bas_actifs:
            candidats = [
                s
                for s in bas_actifs
                if s.index < i and bas[i] < s.prix and cloture[i] > s.prix
            ]
            if candidats:
                cible = max(candidats, key=lambda s: s.prix)
                pool = _pool_egal(candidats, cible.prix, params.tolerance_egalite)
                if not params.exiger_pool_egal or len(pool) >= 2:
                    sweeps.append(
                        Sweep(
                            index=i,
                            direction=1,
                            niveau=float(cible.prix),
                            extreme=float(bas[i]),
                            nb_niveaux=len(pool),
                            connu_a=i,
                        )
                    )
                pris = {s.index for s in candidats}
                bas_actifs = [s for s in bas_actifs if s.index not in pris]

    return sweeps
