"""Zones d'interet : order blocks et fair value gaps.

Ces deux objets designent la meme idee sous deux angles : l'endroit d'ou est
partie l'impulsion, la ou des ordres n'ont pas ete servis. On y place l'ordre
limite, avec le stop derriere l'extremum qui a produit le mouvement.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

from .config import ModeEntree, ParamsSMC
from .data import Serie

TypeZone = Literal["ob", "fvg"]


@dataclass(frozen=True)
class Zone:
    """Fourchette de prix ou l'on souhaite etre servi.

    `haut` et `bas` bornent la zone. `origine` est la barre qui l'a creee,
    `connu_a` la barre a partir de laquelle elle est identifiable.
    """

    haut: float
    bas: float
    type: TypeZone
    direction: int  # +1 zone de demande (achat), -1 zone d'offre (vente)
    origine: int
    connu_a: int

    @property
    def milieu(self) -> float:
        return (self.haut + self.bas) / 2.0

    @property
    def epaisseur(self) -> float:
        return self.haut - self.bas

    def prix_entree(self, mode: ModeEntree) -> float:
        """Prix de l'ordre limite selon l'agressivite choisie.

        - `bord`    : premiere touche de la zone, le plus de trades ;
        - `50`      : mitigation a moitie, meilleur prix, moins de remplissages ;
        - `extreme` : bord oppose, le meilleur prix et le plus rare.
        """
        if mode == "bord":
            return self.haut if self.direction == -1 else self.bas
        if mode == "50":
            return self.milieu
        if mode == "extreme":
            return self.bas if self.direction == -1 else self.haut
        raise ValueError(f"Mode d'entree inconnu : {mode}")


def trouver_order_block(
    serie: Serie, index_cassure: int, direction: int, params: ParamsSMC
) -> Zone | None:
    """Order block a l'origine de l'impulsion qui a casse la structure.

    Pour une impulsion haussiere, c'est la derniere bougie baissiere avant le
    depart. On remonte depuis la barre de cassure, dans la limite de
    `recherche_ob_max` barres.
    """
    debut = max(0, index_cassure - params.recherche_ob_max)
    for i in range(index_cassure, debut - 1, -1):
        baissiere = serie.close[i] < serie.open[i]
        haussiere = serie.close[i] > serie.open[i]
        if direction == 1 and baissiere:
            return Zone(
                haut=float(serie.high[i]),
                bas=float(serie.low[i]),
                type="ob",
                direction=1,
                origine=i,
                connu_a=index_cassure,
            )
        if direction == -1 and haussiere:
            return Zone(
                haut=float(serie.high[i]),
                bas=float(serie.low[i]),
                type="ob",
                direction=-1,
                origine=i,
                connu_a=index_cassure,
            )
    return None


def trouver_fvg(
    serie: Serie, debut: int, fin: int, direction: int
) -> Zone | None:
    """Fair value gap le plus recent dans l'intervalle [debut, fin].

    Un FVG haussier existe quand le bas de la barre `i` reste au-dessus du
    haut de la barre `i-2` : le marche a saute une zone de prix. Il est
    connaissable a la cloture de `i`.
    """
    debut = max(2, debut)
    for i in range(fin, debut - 1, -1):
        if direction == 1 and serie.low[i] > serie.high[i - 2]:
            return Zone(
                haut=float(serie.low[i]),
                bas=float(serie.high[i - 2]),
                type="fvg",
                direction=1,
                origine=i - 1,
                connu_a=i,
            )
        if direction == -1 and serie.high[i] < serie.low[i - 2]:
            return Zone(
                haut=float(serie.low[i - 2]),
                bas=float(serie.high[i]),
                type="fvg",
                direction=-1,
                origine=i - 1,
                connu_a=i,
            )
    return None


def choisir_zone(
    serie: Serie,
    index_cassure: int,
    index_depart: int,
    direction: int,
    params: ParamsSMC,
) -> Zone | None:
    """Selectionne la zone d'entree selon le parametrage.

    En mode combine, l'order block prime : il offre un stop naturel derriere
    son extremum. Le FVG sert de repli quand aucune bougie opposee n'existe
    dans la jambe, ce qui arrive sur les departs verticaux.
    """
    ob = fvg = None
    if params.type_zone in ("ob", "ob+fvg"):
        ob = trouver_order_block(serie, index_cassure, direction, params)
    if params.type_zone in ("fvg", "ob+fvg"):
        fvg = trouver_fvg(serie, index_depart, index_cassure, direction)

    if params.type_zone == "ob":
        return ob
    if params.type_zone == "fvg":
        return fvg
    return ob or fvg


def zone_valide(zone: Zone, prix_courant: float, direction: int) -> bool:
    """Verifie que la zone est encore devant le prix.

    Une zone de demande deja traversee par le bas n'a plus de sens : l'ordre
    limite serait immediatement execute au marche.
    """
    if direction == 1:
        return prix_courant > zone.bas
    return prix_courant < zone.haut
