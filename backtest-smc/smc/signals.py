"""Assemblage du setup SMC et generation des ordres.

Le modele teste est volontairement etroit et sans indicateur :

    1. BALAYAGE   le prix depasse un extremum anterieur puis cloture a
                  l'interieur : la liquidite a ete prise ;
    2. CHoCH      dans les barres qui suivent, la structure se retourne par
                  une cloture au-dela du swing oppose ;
    3. ZONE       on identifie l'origine de l'impulsion de retournement
                  (order block, a defaut fair value gap) ;
    4. ORDRE      ordre limite dans la zone, stop derriere l'extremum du
                  balayage, objectif a exactement 1 R.

Chaque etape ne consulte que des donnees closes. Un ordre genere a la cloture
de la barre `i` n'est eligible qu'a partir de la barre `i + 1`.
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .config import ConfigBacktest
from .data import Serie
from .liquidity import Sweep, detecter_sweeps
from .structure import Cassure, EtatStructure, biais_htf
from .zones import Zone, choisir_zone, zone_valide


@dataclass(frozen=True)
class OrdreProjete:
    """Ordre limite arme, en attente de remplissage."""

    direction: int  # +1 achat, -1 vente
    prix_limite: float
    stop: float
    objectif: float
    genere_a: int  # barre de cloture qui a produit l'ordre
    actif_de: int  # premiere barre ou le remplissage est possible
    expire_a: int  # derniere barre incluse
    # Tracabilite : on doit pouvoir rejouer chaque decision a la main.
    index_sweep: int
    index_choch: int
    type_zone: str
    zone_haut: float
    zone_bas: float
    extreme_sweep: float
    niveau_liquidite: float

    @property
    def risque_prix(self) -> float:
        return abs(self.prix_limite - self.stop)


@dataclass
class Rejet:
    """Setup ecarte, avec son motif. Sert a auditer le taux de filtrage."""

    index: int
    motif: str


class GenerateurSignaux:
    """Produit les ordres du modele pour une serie donnee.

    Le precalcul est integralement causal : chaque objet porte sa barre de
    confirmation et n'est utilise qu'a partir de celle-ci.
    """

    def __init__(self, serie: Serie, config: ConfigBacktest) -> None:
        self.serie = serie
        self.config = config
        self.params = config.smc
        self.etat = EtatStructure(serie, self.params)
        self.sweeps = detecter_sweeps(serie, self.etat, self.params)
        self.biais = (
            biais_htf(serie, self.params)
            if self.params.filtre_htf
            else np.zeros(len(serie), dtype=np.int8)
        )
        self.rejets: list[Rejet] = []

    # -- Construction ----------------------------------------------------

    def generer(self) -> list[OrdreProjete]:
        """Parcourt les balayages et tente de construire un ordre pour chacun."""
        ordres: list[OrdreProjete] = []
        cassures_par_index = self._indexer_cassures()

        for sweep in self.sweeps:
            ordre = self._traiter_sweep(sweep, cassures_par_index)
            if ordre is not None:
                ordres.append(ordre)

        ordres.sort(key=lambda o: o.actif_de)
        return ordres

    def _indexer_cassures(self) -> dict[int, list[Cassure]]:
        index: dict[int, list[Cassure]] = {}
        for cassure in self.etat.cassures:
            index.setdefault(cassure.index, []).append(cassure)
        return index

    def _traiter_sweep(
        self, sweep: Sweep, cassures_par_index: dict[int, list[Cassure]]
    ) -> OrdreProjete | None:
        params = self.params
        serie = self.serie

        # --- Filtre de session -------------------------------------------
        if not self.config.sessions.autorise(
            int(serie.heures[sweep.index]), int(serie.jours_semaine[sweep.index])
        ):
            self.rejets.append(Rejet(sweep.index, "hors session"))
            return None

        # --- Filtre de biais superieur -----------------------------------
        if params.filtre_htf:
            biais = int(self.biais[sweep.index])
            if biais != 0 and biais != sweep.direction:
                self.rejets.append(Rejet(sweep.index, "contre le biais H1"))
                return None

        # --- Recherche du CHoCH dans la fenetre --------------------------
        fin_fenetre = min(len(serie) - 1, sweep.index + params.max_barres_sweep_choch)
        choch: Cassure | None = None
        for i in range(sweep.index + 1, fin_fenetre + 1):
            for cassure in cassures_par_index.get(i, ()):
                if cassure.direction == sweep.direction:
                    choch = cassure
                    break
            if choch is not None:
                break
        if choch is None:
            self.rejets.append(Rejet(sweep.index, "aucun retournement de structure"))
            return None

        # Le retournement ne doit pas invalider le balayage : le prix ne doit
        # pas avoir depasse l'extreme entre le balayage et la cassure.
        tranche = slice(sweep.index + 1, choch.index + 1)
        if sweep.direction == -1 and serie.high[tranche].size:
            if float(serie.high[tranche].max()) > sweep.extreme:
                self.rejets.append(Rejet(sweep.index, "extreme du balayage depasse"))
                return None
        if sweep.direction == 1 and serie.low[tranche].size:
            if float(serie.low[tranche].min()) < sweep.extreme:
                self.rejets.append(Rejet(sweep.index, "extreme du balayage depasse"))
                return None

        # --- Zone d'entree -------------------------------------------------
        zone = choisir_zone(
            serie, choch.index, sweep.index, sweep.direction, params
        )
        if zone is None:
            self.rejets.append(Rejet(sweep.index, "aucune zone exploitable"))
            return None

        prix_reference = float(serie.close[choch.index])
        if not zone_valide(zone, prix_reference, sweep.direction):
            self.rejets.append(Rejet(sweep.index, "zone deja traversee"))
            return None

        # --- Prix, stop, objectif -----------------------------------------
        limite = self.config.instrument.arrondir_prix(zone.prix_entree(params.mode_entree))
        if sweep.direction == 1:
            stop = sweep.extreme - params.buffer_sl
            if limite <= stop:
                self.rejets.append(Rejet(sweep.index, "entree sous le stop"))
                return None
        else:
            stop = sweep.extreme + params.buffer_sl
            if limite >= stop:
                self.rejets.append(Rejet(sweep.index, "entree au-dessus du stop"))
                return None
        stop = self.config.instrument.arrondir_prix(stop)

        risque = abs(limite - stop)
        if risque < params.sl_min:
            self.rejets.append(Rejet(sweep.index, "stop trop serre"))
            return None
        if risque > params.sl_max:
            self.rejets.append(Rejet(sweep.index, "stop trop large"))
            return None

        objectif = self.config.instrument.arrondir_prix(
            limite + sweep.direction * risque * params.ratio_rr
        )

        # --- Prime / decote ------------------------------------------------
        if params.filtre_premium_discount:
            position = self.etat.position_relative(choch.index, limite)
            if position is not None:
                # On n'achete que sous l'equilibre, on ne vend qu'au-dessus.
                if sweep.direction == 1 and position > 0.5:
                    self.rejets.append(Rejet(sweep.index, "achat en prime"))
                    return None
                if sweep.direction == -1 and position < 0.5:
                    self.rejets.append(Rejet(sweep.index, "vente en decote"))
                    return None

        return OrdreProjete(
            direction=sweep.direction,
            prix_limite=limite,
            stop=stop,
            objectif=objectif,
            genere_a=choch.index,
            actif_de=choch.index + 1,  # jamais sur la barre qui a produit le signal
            expire_a=choch.index + params.max_barres_zone_active,
            index_sweep=sweep.index,
            index_choch=choch.index,
            type_zone=zone.type,
            zone_haut=zone.haut,
            zone_bas=zone.bas,
            extreme_sweep=sweep.extreme,
            niveau_liquidite=sweep.niveau,
        )

    # -- Diagnostic --------------------------------------------------------

    def compte_rejets(self) -> dict[str, int]:
        """Repartition des motifs de rejet, pour comprendre le filtrage."""
        compte: dict[str, int] = {}
        for rejet in self.rejets:
            compte[rejet.motif] = compte.get(rejet.motif, 0) + 1
        return dict(sorted(compte.items(), key=lambda kv: kv[1], reverse=True))
