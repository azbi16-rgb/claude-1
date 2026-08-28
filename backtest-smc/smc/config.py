"""Configuration du backtest : instrument, couts, risque, parametres SMC.

Tous les prix sont exprimes dans l'unite de cotation de l'instrument.
Pour XAUUSD, l'unite est le dollar par once : un mouvement de 1.00 correspond
a 100 USD pour 1 lot standard (100 onces).
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Literal

# Politiques de resolution d'une barre ou SL et TP sont tous deux atteignables.
PolitiqueAmbigu = Literal["pessimiste", "optimiste", "intrabar"]

# Regle d'entree dans la zone (order block ou FVG).
ModeEntree = Literal["bord", "50", "extreme"]

# Mode de dimensionnement de la position.
ModeTaille = Literal["pourcentage_compose", "pourcentage_fixe", "lots_fixes"]


@dataclass(frozen=True)
class Instrument:
    """Specification contractuelle du symbole traite.

    Les valeurs par defaut correspondent au XAUUSD tel que cote par la
    majorite des courtiers de detail : contrat de 100 onces, cotation a
    deux decimales.
    """

    symbole: str = "XAUUSD"
    taille_contrat: float = 100.0  # unites de l'actif par lot
    pas_de_prix: float = 0.01  # plus petite variation cotee
    lot_min: float = 0.01
    lot_max: float = 100.0
    pas_de_lot: float = 0.01
    devise: str = "USD"

    def valeur_mouvement(self, delta_prix: float, lots: float) -> float:
        """Convertit un mouvement de prix en resultat monetaire."""
        return delta_prix * self.taille_contrat * lots

    def arrondir_lots(self, lots: float) -> float:
        """Arrondit vers le bas au pas de lot du courtier.

        L'arrondi est toujours vers le bas : on prefere risquer un peu moins
        que le budget prevu plutot qu'un peu plus.
        """
        if self.pas_de_lot <= 0:
            return lots
        pas = round(lots / self.pas_de_lot - 1e-9)
        # `round` puis correction : evite les erreurs de flottant du type
        # 0.29999999 qui feraient perdre un pas entier.
        if pas * self.pas_de_lot > lots + 1e-9:
            pas -= 1
        return max(0.0, round(pas * self.pas_de_lot, 8))

    def arrondir_prix(self, prix: float) -> float:
        """Arrondit un prix au pas de cotation."""
        if self.pas_de_prix <= 0:
            return prix
        return round(round(prix / self.pas_de_prix) * self.pas_de_prix, 8)


@dataclass(frozen=True)
class Couts:
    """Frictions de marche.

    Le spread est exprime en unites de prix (0.25 = 25 cents sur l'once).
    Les donnees OHLC sont supposees etre des prix BID, ce qui est la
    convention MetaTrader : ask = bid + spread.
    """

    spread: float = 0.25
    # Si la source de donnees fournit une colonne `spread`, on l'utilise a la
    # place de la valeur fixe ci-dessus.
    utiliser_spread_donnees: bool = True
    commission_par_lot_ar: float = 7.0  # aller-retour, en devise du compte
    slippage_stop: float = 0.10  # subi sur les sorties au marche (SL)
    slippage_limite: float = 0.0  # normalement nul sur un ordre limite
    swap_long_par_lot: float = -6.0  # par nuit, en devise du compte
    swap_short_par_lot: float = 2.0
    # Jour du SOIR ou le portage du week-end est preleve en triple.
    # 0 = lundi ... 2 = mercredi, la convention de la plupart des courtiers.
    jour_swap_triple: int = 2

    def __post_init__(self) -> None:
        if self.spread < 0:
            raise ValueError("Le spread ne peut pas etre negatif.")
        if self.slippage_stop < 0 or self.slippage_limite < 0:
            raise ValueError("Le slippage ne peut pas etre negatif.")


@dataclass(frozen=True)
class Risque:
    """Gestion du capital."""

    capital_initial: float = 10_000.0
    mode_taille: ModeTaille = "pourcentage_compose"
    risque_par_trade_pct: float = 0.5
    lots_fixes: float = 0.01
    # Arrets de securite. `None` desactive le controle.
    perte_max_journaliere_pct: float | None = None
    drawdown_max_pct: float | None = None
    # Un trade a la fois : le comportement d'un trader discretionnaire.
    positions_simultanees: int = 1

    def __post_init__(self) -> None:
        if self.capital_initial <= 0:
            raise ValueError("Le capital initial doit etre strictement positif.")
        if self.risque_par_trade_pct <= 0:
            raise ValueError("Le risque par trade doit etre strictement positif.")
        if self.positions_simultanees < 1:
            raise ValueError("Il faut autoriser au moins une position.")


@dataclass(frozen=True)
class Sessions:
    """Filtre horaire, exprime en heures UTC.

    Les horaires par defaut couvrent la session de Londres et celle de
    New York, ou se concentre la liquidite du metal.
    """

    actif: bool = True
    plages: tuple[tuple[int, int], ...] = ((7, 16), (12, 21))
    # Jours de la semaine autorises (0 = lundi ... 6 = dimanche).
    jours: tuple[int, ...] = (0, 1, 2, 3, 4)

    def autorise(self, heure_utc: int, jour_semaine: int) -> bool:
        if not self.actif:
            return True
        if jour_semaine not in self.jours:
            return False
        return any(debut <= heure_utc < fin for debut, fin in self.plages)


@dataclass(frozen=True)
class ParamsSMC:
    """Parametres de la lecture Smart Money Concepts.

    Chaque valeur est un choix explicite : le but est qu'aucune regle du
    modele ne soit cachee dans le code du moteur.
    """

    # --- Structure -------------------------------------------------------
    # Un swing est valide s'il domine `fractal_gauche` barres a sa gauche et
    # `fractal_droite` barres a sa droite. Consequence directe : il n'est
    # CONNU que `fractal_droite` barres plus tard.
    fractal_gauche: int = 2
    fractal_droite: int = 2
    # Une cassure de structure exige une cloture au-dela du swing, pas une
    # simple meche : c'est la lecture la plus courante et la plus stricte.
    cassure_sur_cloture: bool = True

    # --- Liquidite -------------------------------------------------------
    lookback_liquidite: int = 80  # barres examinees pour les pools
    tolerance_egalite: float = 0.20  # ecart max entre deux sommets "egaux"
    exiger_pool_egal: bool = False  # True = ne trader que les egalites

    # --- Enchainement du setup ------------------------------------------
    max_barres_sweep_choch: int = 12  # delai max entre balayage et CHoCH
    max_barres_zone_active: int = 24  # duree de vie de l'ordre limite

    # --- Zones -----------------------------------------------------------
    type_zone: Literal["ob", "fvg", "ob+fvg"] = "ob+fvg"
    mode_entree: ModeEntree = "bord"
    recherche_ob_max: int = 8  # barres remontees pour trouver l'order block

    # --- Risque du setup -------------------------------------------------
    buffer_sl: float = 0.20  # marge au-dela de l'extreme balaye
    sl_min: float = 1.00  # en dessous, le bruit du marche mange le stop
    sl_max: float = 8.00  # au-dela, le setup n'est plus un setup M5
    ratio_rr: float = 1.0  # objectif : 1 pour 1

    # --- Filtres de contexte --------------------------------------------
    filtre_htf: bool = True  # biais donne par la structure superieure
    htf_minutes: int = 60  # timeframe du biais, agrege depuis le M5
    filtre_premium_discount: bool = True  # acheter bas, vendre haut

    def __post_init__(self) -> None:
        if self.fractal_gauche < 1 or self.fractal_droite < 1:
            raise ValueError("Les fractales exigent au moins une barre de chaque cote.")
        if self.sl_min <= 0 or self.sl_max <= self.sl_min:
            raise ValueError("Bornes de stop incoherentes.")
        if self.ratio_rr <= 0:
            raise ValueError("Le ratio risque/rendement doit etre positif.")
        if self.htf_minutes % 5 != 0:
            raise ValueError("Le timeframe superieur doit etre un multiple de 5 minutes.")


@dataclass(frozen=True)
class ConfigBacktest:
    """Configuration complete d'une simulation."""

    instrument: Instrument = field(default_factory=Instrument)
    couts: Couts = field(default_factory=Couts)
    risque: Risque = field(default_factory=Risque)
    sessions: Sessions = field(default_factory=Sessions)
    smc: ParamsSMC = field(default_factory=ParamsSMC)
    # Resolution des barres ou SL et TP sont tous deux touchables.
    # "pessimiste" : on suppose que le stop est parti en premier.
    politique_ambigu: PolitiqueAmbigu = "pessimiste"
    graine: int = 12345

    def avec(self, **kwargs) -> "ConfigBacktest":
        """Retourne une copie modifiee, pour balayer un parametre."""
        return replace(self, **kwargs)
