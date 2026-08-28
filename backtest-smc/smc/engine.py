"""Moteur de backtest evenementiel.

Modele d'execution retenu, calque sur MetaTrader :

  * les donnees OHLC sont des prix BID, et ask = bid + spread ;
  * un achat s'ouvre a l'ask et se ferme au bid, une vente l'inverse ;
  * un ordre BUY LIMIT a P se declenche quand ask <= P, soit bid <= P - spread ;
  * le stop d'un achat se declenche quand bid <= stop ; celui d'une vente
    quand ask >= stop, soit bid >= stop - spread.

Consequence importante et voulue : avec un objectif place a exactement 1 R,
le resultat monetaire d'un gain et celui d'une perte sont symetriques, mais
le marche doit parcourir une distance PLUS GRANDE pour atteindre l'objectif
que pour atteindre le stop. Le spread ne se paie pas en dollars sur le
resultat, il se paie en probabilite. C'est la mecanique reelle, et c'est ce
qui rend un ratio 1:1 plus exigeant qu'un simple 50 % de reussite.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .config import ConfigBacktest
from .data import Serie
from .signals import GenerateurSignaux, OrdreProjete

# Raisons possibles de fermeture d'une position.
RAISONS = ("tp", "sl", "expiration_donnees", "arret_risque")


@dataclass
class Trade:
    """Une operation complete, de l'ordre limite a la fermeture."""

    identifiant: int
    direction: int
    index_entree: int
    index_sortie: int
    date_entree: np.datetime64
    date_sortie: np.datetime64
    prix_entree: float  # ask pour un achat, bid pour une vente
    prix_sortie: float
    stop: float
    objectif: float
    lots: float
    risque_prix: float
    risque_monetaire: float  # perte theorique si le stop est touche net de frais
    pnl_brut: float
    commission: float
    swap: float
    pnl_net: float
    r_multiple: float
    raison_sortie: str
    mfe_r: float  # excursion favorable maximale, en R
    mae_r: float  # excursion defavorable maximale, en R
    barre_ambigue: bool  # SL et TP tous deux atteignables sur la meme barre
    spread_entree: float  # spread constate a la barre d'entree
    duree_barres: int
    capital_avant: float
    capital_apres: float
    # Tracabilite du setup
    index_sweep: int
    index_choch: int
    type_zone: str
    heure_entree: int


@dataclass
class ResultatBacktest:
    """Sortie brute d'une simulation."""

    trades: list[Trade]
    config: ConfigBacktest
    capital_final: float
    nb_ordres_generes: int
    nb_ordres_remplis: int
    nb_ordres_expires: int
    nb_ordres_annules_taille: int
    nb_barres_ambigues: int
    rejets: dict[str, int] = field(default_factory=dict)
    debut: np.datetime64 | None = None
    fin: np.datetime64 | None = None
    arret_anticipe: str | None = None

    @property
    def taux_remplissage(self) -> float:
        if self.nb_ordres_generes == 0:
            return 0.0
        return 100.0 * self.nb_ordres_remplis / self.nb_ordres_generes

    def r_multiples(self) -> np.ndarray:
        return np.array([t.r_multiple for t in self.trades], dtype=np.float64)

    def courbe_capital(self) -> np.ndarray:
        """Capital apres chaque trade, precede du capital initial."""
        depart = self.config.risque.capital_initial
        if not self.trades:
            return np.array([depart])
        return np.concatenate(([depart], [t.capital_apres for t in self.trades]))


class MoteurBacktest:
    """Simulateur barre par barre.

    Le moteur ne connait rien du modele SMC : il recoit des ordres deja
    dates et se contente de les executer avec les frictions du marche. Cette
    separation garantit qu'aucune decision ne peut consulter le futur.
    """

    def __init__(
        self,
        serie: Serie,
        config: ConfigBacktest,
        serie_m1: Serie | None = None,
    ) -> None:
        self.serie = serie
        self.config = config
        self.serie_m1 = serie_m1
        self._index_m1 = self._construire_index_m1() if serie_m1 is not None else None
        self._spreads = self._preparer_spreads()

    # -- Preparation -------------------------------------------------------

    def _preparer_spreads(self) -> np.ndarray:
        """Spread applicable a chaque barre, en unites de prix.

        Les exports MetaTrader expriment le spread en points entiers. On le
        detecte par l'ordre de grandeur : une mediane superieure a 5 ne peut
        pas etre un spread en dollars sur l'once.
        """
        couts = self.config.couts
        n = len(self.serie)
        if not couts.utiliser_spread_donnees or self.serie.spread is None:
            return np.full(n, couts.spread, dtype=np.float64)

        brut = np.asarray(self.serie.spread, dtype=np.float64)
        valides = brut[np.isfinite(brut) & (brut > 0)]
        if valides.size == 0:
            return np.full(n, couts.spread, dtype=np.float64)
        if float(np.median(valides)) > 5.0:
            brut = brut * self.config.instrument.pas_de_prix
        brut = np.where(np.isfinite(brut) & (brut > 0), brut, couts.spread)
        return brut.astype(np.float64)

    def _construire_index_m1(self) -> np.ndarray:
        """Pour chaque barre M5, les bornes [debut, fin) dans la serie M1."""
        assert self.serie_m1 is not None
        bornes = np.empty((len(self.serie), 2), dtype=np.int64)
        pas_ns = np.timedelta64(self.serie.pas_minutes, "m").astype("timedelta64[ns]")
        temps_m1 = self.serie_m1.horodatage
        for i, debut in enumerate(self.serie.horodatage):
            fin = debut + pas_ns
            bornes[i, 0] = int(np.searchsorted(temps_m1, debut, side="left"))
            bornes[i, 1] = int(np.searchsorted(temps_m1, fin, side="left"))
        return bornes

    # -- Execution ---------------------------------------------------------

    def executer(self, ordres: list[OrdreProjete]) -> ResultatBacktest:
        """Deroule la simulation sur toute la serie."""
        config = self.config
        risque_cfg = config.risque
        serie = self.serie
        n = len(serie)

        # Les ordres sont mis en carnet a la cloture de la barre qui les a
        # produits ; leur eligibilite reelle est verifiee au remplissage.
        par_barre: dict[int, list[OrdreProjete]] = {}
        for ordre in ordres:
            par_barre.setdefault(ordre.genere_a, []).append(ordre)

        capital = risque_cfg.capital_initial
        pic_capital = capital
        trades: list[Trade] = []
        en_attente: list[OrdreProjete] = []
        position: dict | None = None
        derniere_sortie = -1  # barre de la derniere fermeture

        nb_remplis = 0
        nb_expires = 0
        nb_annules_taille = 0
        nb_ambigues = 0
        arret: str | None = None

        # Suivi de la perte journaliere.
        dates = serie.dates
        jour_courant = dates[0] if n else None
        capital_debut_jour = capital
        jour_bloque = False

        for i in range(n):
            if dates[i] != jour_courant:
                jour_courant = dates[i]
                capital_debut_jour = capital
                jour_bloque = False

            # --- 1. Gestion de la position ouverte sur cette barre ---------
            if position is not None:
                sortie = self._resoudre_sortie(position, i)
                if sortie is not None:
                    trade, capital = self._cloturer(position, sortie, i, capital)
                    if trade.barre_ambigue:
                        nb_ambigues += 1
                    trades.append(trade)
                    position = None
                    derniere_sortie = i
                    pic_capital = max(pic_capital, capital)

                    if risque_cfg.drawdown_max_pct is not None:
                        chute = 100.0 * (pic_capital - capital) / pic_capital
                        if chute >= risque_cfg.drawdown_max_pct:
                            arret = (
                                f"drawdown maximal atteint ({chute:.2f} %) "
                                f"a la barre {i}"
                            )
                            break
                    if risque_cfg.perte_max_journaliere_pct is not None:
                        perte = 100.0 * (capital_debut_jour - capital) / capital_debut_jour
                        if perte >= risque_cfg.perte_max_journaliere_pct:
                            jour_bloque = True

            # --- 2. Remplissage des ordres en attente ----------------------
            if en_attente:
                restants: list[OrdreProjete] = []
                for ordre in en_attente:
                    if i > ordre.expire_a:
                        nb_expires += 1
                        continue
                    # Garde-fou central : un ordre ne peut jamais s'executer
                    # sur la barre qui l'a fait naitre.
                    if i < ordre.actif_de:
                        restants.append(ordre)
                        continue
                    # Le modele ne porte qu'une position a la fois. On
                    # s'interdit aussi de rouvrir sur la barre qui vient de
                    # fermer la precedente : sans le detail intrabar, rien
                    # ne prouve que le prix est repasse par la zone apres la
                    # sortie.
                    if position is not None or jour_bloque or i <= derniere_sortie:
                        restants.append(ordre)
                        continue

                    prix_fill = self._prix_remplissage(ordre, i)
                    if prix_fill is None:
                        restants.append(ordre)
                        continue

                    lots = self._dimensionner(ordre, capital)
                    if lots <= 0:
                        nb_annules_taille += 1
                        continue

                    position = self._ouvrir(ordre, i, prix_fill, lots, capital)
                    nb_remplis += 1

                    # La position peut deja mourir sur sa barre d'ouverture.
                    sortie = self._resoudre_sortie(position, i, depuis_ouverture=True)
                    if sortie is not None:
                        trade, capital = self._cloturer(position, sortie, i, capital)
                        if trade.barre_ambigue:
                            nb_ambigues += 1
                        trades.append(trade)
                        position = None
                        derniere_sortie = i
                        pic_capital = max(pic_capital, capital)
                en_attente = restants

            # --- 3. Armement des ordres nes de cette barre -----------------
            nouveaux = par_barre.get(i)
            if nouveaux:
                en_attente.extend(nouveaux)

            if arret is not None:
                break

        # Fermeture forcee en fin de serie : on ne laisse aucun trade ouvert
        # dont le sort serait inconnu.
        if position is not None and n > 0:
            derniere = n - 1
            prix = self._prix_sortie_marche(position, derniere)
            sortie = {"prix": prix, "raison": "expiration_donnees", "ambigu": False}
            trade, capital = self._cloturer(position, sortie, derniere, capital)
            trades.append(trade)

        return ResultatBacktest(
            trades=trades,
            config=config,
            capital_final=capital,
            nb_ordres_generes=len(ordres),
            nb_ordres_remplis=nb_remplis,
            nb_ordres_expires=nb_expires,
            nb_ordres_annules_taille=nb_annules_taille,
            nb_barres_ambigues=nb_ambigues,
            debut=serie.horodatage[0] if n else None,
            fin=serie.horodatage[-1] if n else None,
            arret_anticipe=arret,
        )

    # -- Mecanique d'execution --------------------------------------------

    def _prix_remplissage(self, ordre: OrdreProjete, i: int) -> float | None:
        """Prix d'execution de l'ordre limite sur la barre `i`, ou None.

        Le prix retourne est le prix COMPTABLE : ask pour un achat, bid pour
        une vente.
        """
        serie = self.serie
        spread = float(self._spreads[i])
        glissement = self.config.couts.slippage_limite

        if ordre.direction == 1:
            # BUY LIMIT : declenche quand ask <= limite, donc bid <= limite - spread.
            seuil_bid = ordre.prix_limite - spread
            if serie.low[i] > seuil_bid:
                return None
            # Ouverture deja sous le seuil : on est servi a l'ouverture.
            bid_fill = min(seuil_bid, float(serie.open[i]))
            return bid_fill + spread + glissement

        # SELL LIMIT : declenche quand bid >= limite.
        seuil_bid = ordre.prix_limite
        if serie.high[i] < seuil_bid:
            return None
        bid_fill = max(seuil_bid, float(serie.open[i]))
        return bid_fill - glissement

    def _seuils_bid(self, position: dict, i: int) -> tuple[float, float]:
        """Niveaux de stop et d'objectif exprimes en prix BID pour la barre `i`."""
        spread = float(self._spreads[i])
        if position["direction"] == 1:
            # Achat : sortie au bid, les niveaux sont deja en bid.
            return position["stop"], position["objectif"]
        # Vente : sortie a l'ask, il faut retrancher le spread pour comparer
        # aux donnees bid.
        return position["stop"] - spread, position["objectif"] - spread

    def _resoudre_sortie(
        self, position: dict, i: int, depuis_ouverture: bool = False
    ) -> dict | None:
        """Determine si la position se ferme sur la barre `i`, et a quel prix."""
        serie = self.serie
        direction = position["direction"]
        stop_bid, objectif_bid = self._seuils_bid(position, i)
        haut, bas, ouverture = (
            float(serie.high[i]),
            float(serie.low[i]),
            float(serie.open[i]),
        )

        if direction == 1:
            touche_stop = bas <= stop_bid
            touche_objectif = haut >= objectif_bid
        else:
            touche_stop = haut >= stop_bid
            touche_objectif = bas <= objectif_bid

        if not touche_stop and not touche_objectif:
            self._mettre_a_jour_excursions(position, i)
            return None

        ambigu = touche_stop and touche_objectif
        if ambigu:
            gagnant = self._trancher_ambiguite(position, i, depuis_ouverture)
        else:
            gagnant = "sl" if touche_stop else "tp"

        prix = self._prix_sortie(position, i, gagnant, ouverture)
        # Sur la barre de sortie, l'excursion s'arrete au prix de sortie : ce
        # que fait le marche apres la fermeture n'appartient plus au trade.
        self._borner_excursions(position, prix)
        return {"prix": prix, "raison": gagnant, "ambigu": ambigu}

    def _trancher_ambiguite(
        self, position: dict, i: int, depuis_ouverture: bool
    ) -> str:
        """Choisit entre stop et objectif quand les deux sont atteignables.

        La resolution en M1 est la seule honnete ; a defaut, le mode
        pessimiste suppose que le stop est parti en premier. Le mode
        optimiste n'existe que pour mesurer l'ecart entre les deux bornes :
        il ne doit jamais servir de resultat de reference.
        """
        politique = self.config.politique_ambigu
        if politique == "intrabar" and self._index_m1 is not None:
            resolu = self._resoudre_en_m1(position, i)
            if resolu is not None:
                return resolu
        if politique == "optimiste":
            return "tp"
        return "sl"

    def _resoudre_en_m1(self, position: dict, i: int) -> str | None:
        """Rejoue la barre a la minute pour savoir quel niveau est touche en premier."""
        assert self.serie_m1 is not None and self._index_m1 is not None
        debut, fin = self._index_m1[i]
        if fin <= debut:
            return None
        stop_bid, objectif_bid = self._seuils_bid(position, i)
        direction = position["direction"]
        hauts = self.serie_m1.high[debut:fin]
        bas = self.serie_m1.low[debut:fin]
        for k in range(fin - debut):
            if direction == 1:
                if bas[k] <= stop_bid:
                    return "sl"
                if hauts[k] >= objectif_bid:
                    return "tp"
            else:
                if hauts[k] >= stop_bid:
                    return "sl"
                if bas[k] <= objectif_bid:
                    return "tp"
        return None

    def _prix_sortie(
        self, position: dict, i: int, raison: str, ouverture: float
    ) -> float:
        """Prix comptable de sortie, gaps et slippage inclus."""
        couts = self.config.couts
        spread = float(self._spreads[i])
        direction = position["direction"]
        stop_bid, objectif_bid = self._seuils_bid(position, i)

        if raison == "sl":
            # Sortie au marche : le gap emporte le stop au-dela du niveau.
            if direction == 1:
                bid = min(stop_bid, ouverture)
                return bid - couts.slippage_stop
            bid = max(stop_bid, ouverture)
            return bid + spread + couts.slippage_stop

        # Objectif : ordre limite, servi au niveau ou mieux en cas de gap.
        if direction == 1:
            bid = max(objectif_bid, ouverture)
            return bid
        bid = min(objectif_bid, ouverture)
        return bid + spread

    def _prix_sortie_marche(self, position: dict, i: int) -> float:
        """Fermeture au prix de cloture, pour la fin de serie."""
        spread = float(self._spreads[i])
        cloture = float(self.serie.close[i])
        if position["direction"] == 1:
            return cloture - self.config.couts.slippage_stop
        return cloture + spread + self.config.couts.slippage_stop

    def _borner_excursions(self, position: dict, prix_sortie: float) -> None:
        """Integre le seul prix atteint avant la fermeture sur la barre finale."""
        if position["direction"] == 1:
            position["max_favorable"] = max(position["max_favorable"], prix_sortie)
            position["max_defavorable"] = min(position["max_defavorable"], prix_sortie)
        else:
            position["max_favorable"] = min(position["max_favorable"], prix_sortie)
            position["max_defavorable"] = max(position["max_defavorable"], prix_sortie)

    def _mettre_a_jour_excursions(self, position: dict, i: int) -> None:
        """Suit les extremes atteints pendant la vie de la position."""
        haut, bas = float(self.serie.high[i]), float(self.serie.low[i])
        if position["direction"] == 1:
            position["max_favorable"] = max(position["max_favorable"], haut)
            position["max_defavorable"] = min(position["max_defavorable"], bas)
        else:
            position["max_favorable"] = min(position["max_favorable"], bas)
            position["max_defavorable"] = max(position["max_defavorable"], haut)

    # -- Position ----------------------------------------------------------

    def _dimensionner(self, ordre: OrdreProjete, capital: float) -> float:
        """Calcule la taille en lots selon le mode de risque choisi."""
        risque_cfg = self.config.risque
        instrument = self.config.instrument

        if risque_cfg.mode_taille == "lots_fixes":
            lots = risque_cfg.lots_fixes
        else:
            base = (
                capital
                if risque_cfg.mode_taille == "pourcentage_compose"
                else risque_cfg.capital_initial
            )
            budget = base * risque_cfg.risque_par_trade_pct / 100.0
            distance = abs(ordre.prix_limite - ordre.stop)
            if distance <= 0:
                return 0.0
            lots = budget / (distance * instrument.taille_contrat)

        lots = instrument.arrondir_lots(min(lots, instrument.lot_max))
        if lots < instrument.lot_min - 1e-9:
            return 0.0
        return lots

    def _ouvrir(
        self, ordre: OrdreProjete, i: int, prix: float, lots: float, capital: float
    ) -> dict:
        return {
            "direction": ordre.direction,
            "index_entree": i,
            "prix_entree": prix,
            "stop": ordre.stop,
            "objectif": ordre.objectif,
            "lots": lots,
            "capital_avant": capital,
            "max_favorable": prix,
            "max_defavorable": prix,
            # Le R se mesure sur le risque PLANIFIE, celui qui a servi a
            # dimensionner la position. Si un gap sert l'ordre a meilleur
            # prix, le risque reel est plus faible, mais rapporter les gains
            # a ce risque reduit gonflerait artificiellement les multiples.
            "risque_planifie": abs(ordre.prix_limite - ordre.stop),
            "ordre": ordre,
        }

    def _cloturer(
        self, position: dict, sortie: dict, i: int, capital: float
    ) -> tuple[Trade, float]:
        instrument = self.config.instrument
        couts = self.config.couts
        direction = position["direction"]
        lots = position["lots"]
        prix_entree = position["prix_entree"]
        prix_sortie = sortie["prix"]

        delta = (prix_sortie - prix_entree) * direction
        pnl_brut = instrument.valeur_mouvement(delta, lots)
        commission = couts.commission_par_lot_ar * lots
        swap = self._calculer_swap(position, i)
        pnl_net = pnl_brut - commission + swap

        risque_prix = position["risque_planifie"]
        risque_monetaire = instrument.valeur_mouvement(risque_prix, lots)
        r_multiple = pnl_net / risque_monetaire if risque_monetaire > 0 else 0.0

        if risque_prix > 0:
            # Les excursions sont signees dans le sens du trade : le MFE est
            # positif ou nul, le MAE negatif ou nul.
            favorable = (position["max_favorable"] - prix_entree) * direction
            defavorable = (position["max_defavorable"] - prix_entree) * direction
            mfe = max(0.0, favorable / risque_prix)
            mae = min(0.0, defavorable / risque_prix)
        else:
            mfe = mae = 0.0

        capital_apres = capital + pnl_net
        trade = Trade(
            identifiant=position["index_entree"],
            direction=direction,
            index_entree=position["index_entree"],
            index_sortie=i,
            date_entree=self.serie.horodatage[position["index_entree"]],
            date_sortie=self.serie.horodatage[i],
            prix_entree=prix_entree,
            prix_sortie=prix_sortie,
            stop=position["stop"],
            objectif=position["objectif"],
            lots=lots,
            risque_prix=risque_prix,
            risque_monetaire=risque_monetaire,
            pnl_brut=pnl_brut,
            commission=commission,
            swap=swap,
            pnl_net=pnl_net,
            r_multiple=r_multiple,
            raison_sortie=sortie["raison"],
            mfe_r=mfe,
            mae_r=mae,
            barre_ambigue=bool(sortie.get("ambigu", False)),
            spread_entree=float(self._spreads[position["index_entree"]]),
            duree_barres=i - position["index_entree"],
            capital_avant=capital,
            capital_apres=capital_apres,
            index_sweep=position["ordre"].index_sweep,
            index_choch=position["ordre"].index_choch,
            type_zone=position["ordre"].type_zone,
            heure_entree=int(self.serie.heures[position["index_entree"]]),
        )
        return trade, capital_apres

    def _calculer_swap(self, position: dict, i: int) -> float:
        """Frais de portage pour chaque nuit traversee.

        Convention MetaTrader : le portage du week-end est preleve le
        mercredi, d'ou le triplement ce jour-la.
        """
        couts = self.config.couts
        taux = (
            couts.swap_long_par_lot
            if position["direction"] == 1
            else couts.swap_short_par_lot
        )
        if taux == 0:
            return 0.0

        entree = self.serie.horodatage[position["index_entree"]]
        sortie = self.serie.horodatage[i]
        jour_entree = entree.astype("datetime64[D]")
        jour_sortie = sortie.astype("datetime64[D]")
        nb_jours = int((jour_sortie - jour_entree).astype(int))
        if nb_jours <= 0:
            return 0.0

        total = 0.0
        for k in range(1, nb_jours + 1):
            # La nuit numero k va du soir de `veille` au matin du lendemain.
            # C'est le soir qui porte le prelevement, d'ou le decalage.
            veille = jour_entree + np.timedelta64(k - 1, "D")
            # 1970-01-01 etait un jeudi : +3 ramene lundi a 0.
            jour_semaine = int((veille.astype(int) + 3) % 7)
            facteur = 3.0 if jour_semaine == couts.jour_swap_triple else 1.0
            total += taux * position["lots"] * facteur
        return total


def lancer_backtest(
    serie: Serie,
    config: ConfigBacktest,
    serie_m1: Serie | None = None,
) -> ResultatBacktest:
    """Enchaine generation des signaux et execution."""
    generateur = GenerateurSignaux(serie, config)
    ordres = generateur.generer()
    moteur = MoteurBacktest(serie, config, serie_m1=serie_m1)
    resultat = moteur.executer(ordres)
    resultat.rejets = generateur.compte_rejets()
    return resultat
