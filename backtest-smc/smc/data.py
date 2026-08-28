"""Chargement et controle qualite des donnees OHLCV.

Un backtest ne vaut pas mieux que ses donnees. Ce module refuse de laisser
passer silencieusement une serie trouee, desordonnee ou incoherente : chaque
defaut est compte et rapporte.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from functools import cached_property
from pathlib import Path

import numpy as np
import pandas as pd

COLONNES_REQUISES = ("open", "high", "low", "close")

# Synonymes rencontres dans les exports courants (MetaTrader, Dukascopy,
# TradingView, Darwinex...). La cle est le nom canonique.
_ALIAS = {
    "datetime": (
        "datetime", "date_time", "timestamp", "time", "date", "gmt time",
        "<date>", "local time", "openttime", "open_time",
    ),
    "open": ("open", "o", "<open>", "open_price", "bidopen"),
    "high": ("high", "h", "<high>", "high_price", "bidhigh"),
    "low": ("low", "l", "<low>", "low_price", "bidlow"),
    "close": ("close", "c", "<close>", "close_price", "bidclose"),
    "volume": ("volume", "v", "<vol>", "<tickvol>", "tickvol", "tick_volume", "real_volume"),
    "spread": ("spread", "<spread>"),
}


@dataclass
class RapportDonnees:
    """Diagnostic de la serie chargee."""

    fichier: str
    nb_barres: int
    debut: pd.Timestamp
    fin: pd.Timestamp
    pas_minutes: int
    nb_doublons_supprimes: int = 0
    nb_lignes_desordonnees: int = 0
    nb_ohlc_incoherents: int = 0
    nb_barres_nulles: int = 0
    trous: list[tuple[pd.Timestamp, pd.Timestamp, int]] = field(default_factory=list)
    barres_attendues: int = 0
    colonnes_source: tuple[str, ...] = ()

    @property
    def couverture_pct(self) -> float:
        """Part des barres reellement presentes hors week-end."""
        if self.barres_attendues <= 0:
            return 100.0
        return 100.0 * self.nb_barres / self.barres_attendues

    def resume(self) -> str:
        lignes = [
            f"Fichier          : {self.fichier}",
            f"Barres           : {self.nb_barres:,}".replace(",", " "),
            f"Periode          : {self.debut} -> {self.fin}",
            f"Pas detecte      : M{self.pas_minutes}",
            f"Couverture       : {self.couverture_pct:.2f} % des barres attendues (hors week-end)",
            f"Doublons retires : {self.nb_doublons_supprimes}",
            f"Lignes remises en ordre : {self.nb_lignes_desordonnees}",
            f"OHLC corriges    : {self.nb_ohlc_incoherents}",
            f"Barres plates    : {self.nb_barres_nulles}",
            f"Trous > 1 barre  : {len(self.trous)}",
        ]
        if self.trous:
            lignes.append("  Dix plus longs :")
            pires = sorted(self.trous, key=lambda t: t[2], reverse=True)[:10]
            for debut, fin, manquantes in pires:
                lignes.append(f"    {debut} -> {fin} : {manquantes} barres manquantes")
        return "\n".join(lignes)


def _nettoyer(nom: object) -> str:
    """Normalise un nom de colonne : minuscules, sans chevrons ni espaces."""
    return str(nom).strip().lower().replace(" ", "_").strip("<>")


def _fusionner_date_et_heure(df: pd.DataFrame) -> pd.DataFrame:
    """Reunit les colonnes date et heure des exports MetaTrader.

    Le format `<DATE>,<TIME>` est le plus repandu. Sans cette fusion, toutes
    les barres d'une meme journee porteraient le meme horodatage et seraient
    ecrasees comme des doublons.
    """
    premiere_occurrence: dict[str, object] = {}
    for colonne in df.columns:
        premiere_occurrence.setdefault(_nettoyer(colonne), colonne)

    colonne_date = premiere_occurrence.get("date")
    colonne_heure = premiere_occurrence.get("time") or premiere_occurrence.get("heure")
    if colonne_date is None or colonne_heure is None or colonne_date == colonne_heure:
        return df

    fusion = (
        df[colonne_date].astype(str).str.strip()
        + " "
        + df[colonne_heure].astype(str).str.strip()
    )
    return df.drop(columns=[colonne_date, colonne_heure]).assign(datetime=fusion)


def _normaliser_colonnes(df: pd.DataFrame) -> pd.DataFrame:
    """Renomme les colonnes vers les noms canoniques."""
    correspondance: dict[object, str] = {}
    for colonne in df.columns:
        cle = _nettoyer(colonne)
        for canonique, alias in _ALIAS.items():
            if cle in alias:
                # La premiere colonne trouvee gagne : un export contenant a la
                # fois `tickvol` et `real_volume` garde le premier.
                if canonique not in correspondance.values():
                    correspondance[colonne] = canonique
                break
    return df.rename(columns=correspondance)


def _construire_index(df: pd.DataFrame) -> pd.DataFrame:
    """Fabrique un index temporel a partir des colonnes disponibles."""
    if "datetime" not in df.columns:
        raise ValueError(
            "Aucune colonne temporelle reconnue. Colonnes vues : "
            + ", ".join(map(str, df.columns))
        )
    brut = df["datetime"].astype(str).str.strip()
    # MetaTrader ecrit les dates avec des points : 2024.01.05 08:00:00.
    brut = brut.str.replace(r"^(\d{4})\.(\d{2})\.(\d{2})", r"\1-\2-\3", regex=True)
    horodatage = pd.to_datetime(brut, utc=False, format="mixed", errors="coerce")
    if horodatage.isna().all():
        raise ValueError("La colonne temporelle n'a pas pu etre interpretee.")
    df = df.assign(datetime=horodatage).dropna(subset=["datetime"])
    if isinstance(df["datetime"].dtype, pd.DatetimeTZDtype):
        df["datetime"] = df["datetime"].dt.tz_convert("UTC").dt.tz_localize(None)
    return df.set_index("datetime")


def _detecter_pas(index: pd.DatetimeIndex) -> int:
    """Deduit le pas de la serie, en minutes, par le mode des ecarts."""
    if len(index) < 3:
        return 5
    ecarts = pd.Series(index[1:] - index[:-1]).dt.total_seconds() / 60.0
    ecarts = ecarts[ecarts > 0]
    if ecarts.empty:
        return 5
    return int(round(float(ecarts.mode().iloc[0])))


def charger_ohlcv(
    chemin: str | Path,
    *,
    pas_minutes: int | None = None,
    debut: str | None = None,
    fin: str | None = None,
    corriger: bool = True,
) -> tuple[pd.DataFrame, RapportDonnees]:
    """Charge un CSV OHLCV et retourne la serie nettoyee plus son diagnostic.

    La serie retournee est indexee par horodatage croissant et strictement
    unique. Les corrections appliquees sont toutes comptees dans le rapport :
    rien n'est repare en silence.
    """
    chemin = Path(chemin)
    if not chemin.exists():
        raise FileNotFoundError(f"Fichier introuvable : {chemin}")

    df = pd.read_csv(chemin, sep=None, engine="python", skipinitialspace=True)
    colonnes_source = tuple(str(c) for c in df.columns)
    df = _fusionner_date_et_heure(df)
    df = _normaliser_colonnes(df)
    df = _construire_index(df)

    manquantes = [c for c in COLONNES_REQUISES if c not in df.columns]
    if manquantes:
        raise ValueError(f"Colonnes OHLC absentes : {', '.join(manquantes)}")

    for colonne in (*COLONNES_REQUISES, "volume", "spread"):
        if colonne in df.columns:
            df[colonne] = pd.to_numeric(df[colonne], errors="coerce")

    df = df[[c for c in (*COLONNES_REQUISES, "volume", "spread") if c in df.columns]]
    df = df.dropna(subset=list(COLONNES_REQUISES))

    # Ordre chronologique.
    desordonnees = int((df.index.to_series().diff().dt.total_seconds() < 0).sum())
    if desordonnees:
        df = df.sort_index(kind="stable")

    # Doublons d'horodatage : on garde la derniere cotation recue.
    avant = len(df)
    df = df[~df.index.duplicated(keep="last")]
    doublons = avant - len(df)

    if debut is not None:
        df = df[df.index >= pd.Timestamp(debut)]
    if fin is not None:
        df = df[df.index <= pd.Timestamp(fin)]

    if df.empty:
        raise ValueError("Aucune barre exploitable apres nettoyage.")

    # Coherence OHLC : le haut doit dominer, le bas doit etre domine.
    haut_theorique = df[["open", "close", "high"]].max(axis=1)
    bas_theorique = df[["open", "close", "low"]].min(axis=1)
    incoherents = int(((df["high"] < haut_theorique) | (df["low"] > bas_theorique)).sum())
    if incoherents and corriger:
        df["high"] = haut_theorique
        df["low"] = bas_theorique

    plates = int((df["high"] == df["low"]).sum())

    pas = pas_minutes if pas_minutes is not None else _detecter_pas(df.index)

    trous, attendues = _analyser_trous(df.index, pas)

    rapport = RapportDonnees(
        fichier=str(chemin),
        nb_barres=len(df),
        debut=df.index[0],
        fin=df.index[-1],
        pas_minutes=pas,
        nb_doublons_supprimes=doublons,
        nb_lignes_desordonnees=desordonnees,
        nb_ohlc_incoherents=incoherents,
        nb_barres_nulles=plates,
        trous=trous,
        barres_attendues=attendues,
        colonnes_source=colonnes_source,
    )
    return df, rapport


def _analyser_trous(
    index: pd.DatetimeIndex, pas_minutes: int
) -> tuple[list[tuple[pd.Timestamp, pd.Timestamp, int]], int]:
    """Recense les interruptions de la serie en dehors du week-end.

    Le marche de l'or ferme du vendredi soir au dimanche soir : un ecart qui
    tombe dans cette fenetre n'est pas un defaut de donnees.
    """
    if len(index) < 2:
        return [], len(index)

    ecarts = (index[1:] - index[:-1]).total_seconds() / 60.0
    trous: list[tuple[pd.Timestamp, pd.Timestamp, int]] = []
    manquantes_totales = 0
    for position, ecart in enumerate(ecarts):
        if ecart <= pas_minutes:
            continue
        debut, fin = index[position], index[position + 1]
        # Fenetre de fermeture hebdomadaire : vendredi apres 20h UTC jusqu'au
        # dimanche 21h UTC. On la considere comme normale.
        if debut.dayofweek == 4 and fin.dayofweek in (0, 6):
            continue
        manquantes = int(ecart // pas_minutes) - 1
        if manquantes <= 0:
            continue
        manquantes_totales += manquantes
        trous.append((debut, fin, manquantes))
    return trous, len(index) + manquantes_totales


@dataclass(frozen=True)
class Serie:
    """Vue immuable et vectorisee d'une serie OHLCV.

    Le moteur travaille sur des tableaux NumPy plutot que sur un DataFrame :
    l'acces indexe est direct, et l'absence de colonnes nommees interdit de
    lire par megarde une donnee future.
    """

    horodatage: np.ndarray  # datetime64[ns]
    open: np.ndarray
    high: np.ndarray
    low: np.ndarray
    close: np.ndarray
    volume: np.ndarray
    spread: np.ndarray | None
    pas_minutes: int

    def __len__(self) -> int:
        return len(self.close)

    # Ces trois vues sont consultees a chaque barre par les filtres. Les
    # recalculer a chaque acces couterait plus cher que tout le reste du
    # modele, d'ou la mise en cache.
    @cached_property
    def heures(self) -> np.ndarray:
        heures = self.horodatage.astype("datetime64[h]").astype(np.int64)
        return (heures % 24).astype(np.int8)

    @cached_property
    def jours_semaine(self) -> np.ndarray:
        # 1970-01-01 etait un jeudi : on decale pour obtenir 0 = lundi.
        jours = self.horodatage.astype("datetime64[D]").astype(np.int64)
        return ((jours + 3) % 7).astype(np.int8)

    @cached_property
    def dates(self) -> np.ndarray:
        return self.horodatage.astype("datetime64[D]")

    def sous_serie(self, debut: int, fin: int) -> "Serie":
        """Extrait [debut, fin) en conservant le typage."""
        tranche = slice(debut, fin)
        return Serie(
            horodatage=self.horodatage[tranche],
            open=self.open[tranche],
            high=self.high[tranche],
            low=self.low[tranche],
            close=self.close[tranche],
            volume=self.volume[tranche],
            spread=None if self.spread is None else self.spread[tranche],
            pas_minutes=self.pas_minutes,
        )


def vers_serie(df: pd.DataFrame, pas_minutes: int = 5) -> Serie:
    """Convertit un DataFrame valide en `Serie` exploitable par le moteur."""
    for colonne in COLONNES_REQUISES:
        if colonne not in df.columns:
            raise ValueError(f"Colonne manquante : {colonne}")
    volume = (
        df["volume"].to_numpy(dtype=np.float64)
        if "volume" in df.columns
        else np.zeros(len(df), dtype=np.float64)
    )
    spread = df["spread"].to_numpy(dtype=np.float64) if "spread" in df.columns else None
    return Serie(
        horodatage=df.index.to_numpy(dtype="datetime64[ns]"),
        open=df["open"].to_numpy(dtype=np.float64),
        high=df["high"].to_numpy(dtype=np.float64),
        low=df["low"].to_numpy(dtype=np.float64),
        close=df["close"].to_numpy(dtype=np.float64),
        volume=volume,
        spread=spread,
        pas_minutes=pas_minutes,
    )


def agreger(serie: Serie, minutes: int) -> tuple[Serie, np.ndarray]:
    """Agrege la serie vers un timeframe superieur, sans fuite d'information.

    Retourne la serie agregee et, pour chaque barre de la serie d'origine,
    l'indice de la DERNIERE bougie superieure entierement CLOTUREE a cet
    instant (-1 si aucune). C'est ce decalage qui empeche de consulter une
    bougie H1 avant sa cloture.
    """
    if minutes % serie.pas_minutes != 0:
        raise ValueError("Le timeframe cible doit etre un multiple du timeframe source.")
    facteur = minutes // serie.pas_minutes
    if facteur < 1:
        raise ValueError("Le timeframe cible doit etre superieur au timeframe source.")

    # Regroupement par seau temporel absolu : deux barres appartiennent a la
    # meme bougie superieure si elles tombent dans le meme intervalle.
    minutes_absolues = serie.horodatage.astype("datetime64[m]").astype(np.int64)
    seaux = minutes_absolues // minutes
    changements = np.flatnonzero(np.diff(seaux)) + 1
    debuts = np.concatenate(([0], changements))
    fins = np.concatenate((changements, [len(serie)]))

    n = len(debuts)
    o = np.empty(n)
    h = np.empty(n)
    b = np.empty(n)
    c = np.empty(n)
    v = np.empty(n)
    t = np.empty(n, dtype="datetime64[ns]")
    for k in range(n):
        i, j = debuts[k], fins[k]
        o[k] = serie.open[i]
        h[k] = serie.high[i:j].max()
        b[k] = serie.low[i:j].min()
        c[k] = serie.close[j - 1]
        v[k] = serie.volume[i:j].sum()
        t[k] = serie.horodatage[i]

    agregee = Serie(
        horodatage=t, open=o, high=h, low=b, close=c, volume=v,
        spread=None, pas_minutes=minutes,
    )

    # Correspondance : a la barre M5 d'indice `i`, la derniere bougie
    # superieure close est celle qui precede le seau courant.
    index_seau = np.searchsorted(debuts, np.arange(len(serie)), side="right") - 1
    derniere_close = index_seau - 1
    return agregee, derniere_close.astype(np.int64)
