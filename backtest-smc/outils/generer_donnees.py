"""Generateur de series XAUUSD M5 synthetiques.

Ces donnees ne servent PAS a evaluer la strategie : une marche aleatoire ne
contient aucune structure de marche, donc aucun avantage a decouvrir. Elles
servent a deux choses precises :

  1. faire tourner et verifier le moteur sans dependre d'un fichier externe ;
  2. servir de temoin negatif. Sur du bruit pur, l'esperance du modele doit
     etre negative, a hauteur des frais. Si un backtest y trouve du profit,
     c'est qu'une information future fuit quelque part dans le code.

    python outils/generer_donnees.py --sortie donnees/synthetique_M5.csv --jours 180
"""

from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import pandas as pd

# Volatilite relative par heure UTC : creux asiatique, pic a l'ouverture de
# Londres puis a celle de New York. Sert uniquement a donner une allure
# plausible a la serie.
PROFIL_HORAIRE = np.array(
    [
        0.45, 0.40, 0.38, 0.40, 0.45, 0.55, 0.70, 1.00,  # 00h - 07h
        1.15, 1.10, 0.95, 0.85, 1.20, 1.35, 1.30, 1.10,  # 08h - 15h
        0.95, 0.80, 0.70, 0.60, 0.55, 0.50, 0.48, 0.46,  # 16h - 23h
    ]
)


def generer(
    jours: int = 180,
    prix_depart: float = 2000.0,
    volatilite_annuelle: float = 0.16,
    graine: int = 12345,
    sous_pas: int = 20,
    derive_annuelle: float = 0.0,
) -> pd.DataFrame:
    """Construit une serie M5 par agregation d'un chemin fin.

    Chaque barre de cinq minutes est le resume de `sous_pas` micro-mouvements,
    ce qui produit des relations entre ouverture, extremes et cloture
    comparables a celles d'une vraie serie - condition necessaire pour que
    les tests de remplissage aient un sens.
    """
    generateur = np.random.default_rng(graine)

    # Calendrier : du lundi au vendredi, 24 heures sur 24.
    debut = pd.Timestamp("2023-01-02 00:00:00")
    horodatage = pd.date_range(debut, periods=jours * 288, freq="5min")
    horodatage = horodatage[horodatage.dayofweek < 5]
    n = len(horodatage)
    if n == 0:
        raise ValueError("Duree trop courte : aucune barre generee.")

    heures = horodatage.hour.to_numpy()
    echelle = PROFIL_HORAIRE[heures]

    # Volatilite par barre de 5 minutes, deduite de la volatilite annuelle.
    barres_par_an = 288 * 252
    sigma_barre = volatilite_annuelle / np.sqrt(barres_par_an)
    derive_barre = derive_annuelle / barres_par_an

    # Chemin fin : `sous_pas` increments par barre.
    sigma_micro = sigma_barre / np.sqrt(sous_pas)
    increments = generateur.normal(
        loc=derive_barre / sous_pas,
        scale=sigma_micro * np.repeat(echelle, sous_pas),
        size=n * sous_pas,
    )
    chemin = prix_depart * np.exp(np.cumsum(increments))
    chemin = chemin.reshape(n, sous_pas)

    ouverture = np.empty(n)
    ouverture[0] = prix_depart
    ouverture[1:] = chemin[:-1, -1]
    haut = np.maximum(chemin.max(axis=1), ouverture)
    bas = np.minimum(chemin.min(axis=1), ouverture)
    cloture = chemin[:, -1]

    # Spread : plus large la nuit et a l'ouverture, plus serre en pleine
    # session. Exprime en dollars sur l'once.
    spread = 0.12 + 0.30 / echelle + generateur.gamma(2.0, 0.03, size=n)
    spread = np.clip(spread, 0.10, 1.50)

    volume = (echelle * generateur.gamma(4.0, 60.0, size=n)).astype(int)

    df = pd.DataFrame(
        {
            "datetime": horodatage,
            "open": np.round(ouverture, 2),
            "high": np.round(haut, 2),
            "low": np.round(bas, 2),
            "close": np.round(cloture, 2),
            "volume": volume,
            "spread": np.round(spread, 2),
        }
    )
    # L'arrondi peut violer la coherence OHLC : on la retablit.
    df["high"] = df[["open", "high", "close"]].max(axis=1)
    df["low"] = df[["open", "low", "close"]].min(axis=1)
    return df


def generer_m1(df_m5: pd.DataFrame, graine: int = 999) -> pd.DataFrame:
    """Derive une serie M1 compatible avec une serie M5 donnee.

    Chaque barre M5 est decoupee en cinq barres d'une minute dont les
    extremes respectent ceux de la barre mere. Utile pour verifier le mode de
    resolution intrabar.
    """
    generateur = np.random.default_rng(graine)
    lignes = []
    for ligne in df_m5.itertuples(index=False):
        chemin = np.sort(generateur.uniform(ligne.low, ligne.high, size=6))
        generateur.shuffle(chemin)
        chemin[0] = ligne.open
        chemin[-1] = ligne.close
        for k in range(5):
            debut_seg, fin_seg = chemin[k], chemin[k + 1]
            haut = max(debut_seg, fin_seg)
            bas = min(debut_seg, fin_seg)
            if k == 0:
                haut = max(haut, ligne.high) if ligne.high > haut else haut
            lignes.append(
                {
                    "datetime": ligne.datetime + pd.Timedelta(minutes=k),
                    "open": debut_seg,
                    "high": haut,
                    "low": bas,
                    "close": fin_seg,
                    "volume": ligne.volume / 5,
                }
            )
    df = pd.DataFrame(lignes)
    for colonne in ("open", "high", "low", "close"):
        df[colonne] = df[colonne].round(2)
    df["high"] = df[["open", "high", "close"]].max(axis=1)
    df["low"] = df[["open", "low", "close"]].min(axis=1)
    return df


def main() -> int:
    parseur = argparse.ArgumentParser(description=__doc__)
    parseur.add_argument("--sortie", default="donnees/synthetique_M5.csv")
    parseur.add_argument("--jours", type=int, default=180)
    parseur.add_argument("--prix", type=float, default=2000.0)
    parseur.add_argument("--volatilite", type=float, default=0.16)
    parseur.add_argument("--graine", type=int, default=12345)
    parseur.add_argument("--m1", help="ecrit aussi une serie a la minute a ce chemin")
    args = parseur.parse_args()

    df = generer(
        jours=args.jours,
        prix_depart=args.prix,
        volatilite_annuelle=args.volatilite,
        graine=args.graine,
    )
    chemin = Path(args.sortie)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(chemin, index=False)
    print(f"{len(df)} barres M5 ecrites dans {chemin.resolve()}")
    print(f"Periode : {df['datetime'].iloc[0]} -> {df['datetime'].iloc[-1]}")

    if args.m1:
        df_m1 = generer_m1(df, graine=args.graine + 1)
        chemin_m1 = Path(args.m1)
        chemin_m1.parent.mkdir(parents=True, exist_ok=True)
        df_m1.to_csv(chemin_m1, index=False)
        print(f"{len(df_m1)} barres M1 ecrites dans {chemin_m1.resolve()}")

    print(
        "\nRappel : ces donnees sont du bruit. Elles valident le moteur, "
        "jamais la strategie."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
