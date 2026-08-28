"""Structure de marche : points de swing, BOS et CHoCH.

Regle fondamentale de ce module : tout objet detecte porte l'indice de la
barre a partir de laquelle il est CONNAISSABLE (`connu_a`). Un swing haut
valide par deux barres a sa droite existe a l'indice `i` mais n'est visible
qu'a `i + 2`. Confondre les deux revient a trader avec la reponse sous les
yeux, et c'est l'erreur qui rend la plupart des backtests SMC inutilisables.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

import numpy as np

from .config import ParamsSMC
from .data import Serie

TypeSwing = Literal["haut", "bas"]
TypeCassure = Literal["bos", "choch"]


@dataclass(frozen=True)
class Swing:
    """Extremum local confirme par des fractales."""

    index: int  # barre ou se situe l'extremum
    prix: float
    type: TypeSwing
    connu_a: int  # premiere barre a laquelle le swing est confirme


@dataclass(frozen=True)
class Cassure:
    """Franchissement d'un swing anterieur.

    `bos` prolonge la tendance en cours, `choch` la retourne. La distinction
    depend de l'etat de la structure au moment du franchissement.
    """

    index: int  # barre dont la cloture franchit le niveau
    type: TypeCassure
    direction: int  # +1 vers le haut, -1 vers le bas
    niveau: float  # prix du swing franchi
    index_swing: int  # barre du swing franchi
    connu_a: int  # egal a `index` : une cloture est connue a sa cloture


def detecter_swings(serie: Serie, params: ParamsSMC) -> list[Swing]:
    """Detecte les swings par fractales asymetriques.

    Un swing haut domine strictement les `fractal_droite` barres suivantes et
    domine (au sens large) les `fractal_gauche` barres precedentes. La
    tolerance a gauche evite de perdre les doubles sommets exacts, frequents
    sur l'or ou les sommets egaux forment justement des pools de liquidite.
    """
    gauche, droite = params.fractal_gauche, params.fractal_droite
    n = len(serie)
    swings: list[Swing] = []
    if n < gauche + droite + 1:
        return swings

    haut, bas = serie.high, serie.low
    for i in range(gauche, n - droite):
        fenetre_g = slice(i - gauche, i)
        fenetre_d = slice(i + 1, i + 1 + droite)
        if haut[i] >= haut[fenetre_g].max() and haut[i] > haut[fenetre_d].max():
            swings.append(Swing(index=i, prix=float(haut[i]), type="haut", connu_a=i + droite))
        if bas[i] <= bas[fenetre_g].min() and bas[i] < bas[fenetre_d].min():
            swings.append(Swing(index=i, prix=float(bas[i]), type="bas", connu_a=i + droite))

    swings.sort(key=lambda s: (s.connu_a, s.index))
    return swings


def detecter_cassures(
    serie: Serie, swings: list[Swing], params: ParamsSMC
) -> list[Cassure]:
    """Deroule la structure barre par barre et qualifie chaque franchissement.

    On maintient, a chaque instant, le dernier swing haut et le dernier swing
    bas CONNUS et non encore franchis. Une cloture au-dessus du swing haut
    courant est un BOS si la tendance etait deja haussiere, un CHoCH si elle
    etait baissiere. Symetriquement vers le bas.
    """
    n = len(serie)
    cassures: list[Cassure] = []
    if not swings:
        return cassures

    # File des swings par barre de confirmation.
    par_confirmation: dict[int, list[Swing]] = {}
    for swing in swings:
        par_confirmation.setdefault(swing.connu_a, []).append(swing)

    haut_courant: Swing | None = None
    bas_courant: Swing | None = None
    tendance = 0  # +1 haussiere, -1 baissiere, 0 indeterminee

    reference = serie.close if params.cassure_sur_cloture else serie.high
    reference_bas = serie.close if params.cassure_sur_cloture else serie.low

    for i in range(n):
        # 1. Le franchissement est teste avec les swings connus AVANT la barre.
        if haut_courant is not None and reference[i] > haut_courant.prix:
            type_cassure: TypeCassure = "choch" if tendance == -1 else "bos"
            cassures.append(
                Cassure(
                    index=i,
                    type=type_cassure,
                    direction=1,
                    niveau=haut_courant.prix,
                    index_swing=haut_courant.index,
                    connu_a=i,
                )
            )
            tendance = 1
            haut_courant = None  # le niveau est consomme
        elif bas_courant is not None and reference_bas[i] < bas_courant.prix:
            type_cassure = "choch" if tendance == 1 else "bos"
            cassures.append(
                Cassure(
                    index=i,
                    type=type_cassure,
                    direction=-1,
                    niveau=bas_courant.prix,
                    index_swing=bas_courant.index,
                    connu_a=i,
                )
            )
            tendance = -1
            bas_courant = None

        # 2. Les swings confirmes PAR cette barre deviennent la reference pour
        #    les barres suivantes seulement.
        for swing in par_confirmation.get(i, ()):
            if swing.type == "haut":
                # Un swing plus recent remplace le precedent meme s'il est plus
                # bas : c'est lui que le marche doit franchir maintenant.
                if haut_courant is None or swing.index > haut_courant.index:
                    haut_courant = swing
            else:
                if bas_courant is None or swing.index > bas_courant.index:
                    bas_courant = swing

    return cassures


class EtatStructure:
    """Vue de la structure telle qu'elle est connue a chaque barre.

    Precalcule tout ce qui est deterministe puis expose un acces indexe qui
    ne revele jamais une information posterieure a la barre demandee.
    """

    def __init__(self, serie: Serie, params: ParamsSMC) -> None:
        self.serie = serie
        self.params = params
        self.swings = detecter_swings(serie, params)
        self.cassures = detecter_cassures(serie, self.swings, params)

        n = len(serie)
        # Tendance connue a la cloture de chaque barre.
        self.tendance = np.zeros(n, dtype=np.int8)
        courante = 0
        pointeur = 0
        for i in range(n):
            while pointeur < len(self.cassures) and self.cassures[pointeur].index <= i:
                courante = self.cassures[pointeur].direction
                pointeur += 1
            self.tendance[i] = courante

        # Derniers swings connus : utilises pour le dealing range.
        self._hauts = [s for s in self.swings if s.type == "haut"]
        self._bas = [s for s in self.swings if s.type == "bas"]
        self._conf_hauts = np.array([s.connu_a for s in self._hauts], dtype=np.int64)
        self._conf_bas = np.array([s.connu_a for s in self._bas], dtype=np.int64)

    def swings_connus(self, i: int, type_swing: TypeSwing, limite: int | None = None) -> list[Swing]:
        """Swings du type demande, confirmes au plus tard a la barre `i`."""
        source, confirmations = (
            (self._hauts, self._conf_hauts)
            if type_swing == "haut"
            else (self._bas, self._conf_bas)
        )
        if len(source) == 0:
            return []
        fin = int(np.searchsorted(confirmations, i, side="right"))
        debut = 0 if limite is None else max(0, fin - limite)
        return source[debut:fin]

    def dernier_swing(self, i: int, type_swing: TypeSwing) -> Swing | None:
        connus = self.swings_connus(i, type_swing, limite=1)
        return connus[-1] if connus else None

    def dealing_range(self, i: int) -> tuple[float, float] | None:
        """Fourchette de travail : dernier swing bas connu -> dernier swing haut.

        Sert a situer le prix en prime ou en decote. Retourne `None` tant que
        les deux bornes ne sont pas disponibles.
        """
        haut = self.dernier_swing(i, "haut")
        bas = self.dernier_swing(i, "bas")
        if haut is None or bas is None or haut.prix <= bas.prix:
            return None
        return (bas.prix, haut.prix)

    def position_relative(self, i: int, prix: float) -> float | None:
        """Position du prix dans le dealing range : 0 = bas, 1 = haut."""
        fourchette = self.dealing_range(i)
        if fourchette is None:
            return None
        bas, haut = fourchette
        if haut - bas <= 0:
            return None
        return (prix - bas) / (haut - bas)


def biais_htf(serie: Serie, params: ParamsSMC) -> np.ndarray:
    """Biais directionnel issu du timeframe superieur, aligne sur le M5.

    L'agregation ne retient que les bougies superieures deja closes, si bien
    que le biais utilise a la barre `i` ne doit rien a l'avenir.
    """
    from .data import agreger  # import local : evite un cycle a l'import

    superieure, derniere_close = agreger(serie, params.htf_minutes)
    etat_htf = EtatStructure(superieure, params)

    biais = np.zeros(len(serie), dtype=np.int8)
    for i in range(len(serie)):
        index_htf = derniere_close[i]
        if index_htf >= 0:
            biais[i] = etat_htf.tendance[index_htf]
    return biais
