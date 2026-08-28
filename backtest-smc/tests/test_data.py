"""Tests du chargement et du controle qualite des donnees."""

from __future__ import annotations

import numpy as np
import pandas as pd
import pytest

from smc.data import charger_ohlcv, vers_serie


def ecrire_csv(chemin, lignes: str) -> str:
    chemin.write_text(lignes.strip() + "\n", encoding="utf-8")
    return str(chemin)


class TestChargement:
    def test_colonnes_standard(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "d.csv",
            """
datetime,open,high,low,close,volume
2024-01-01 08:00:00,2000.0,2001.0,1999.0,2000.5,100
2024-01-01 08:05:00,2000.5,2002.0,2000.0,2001.5,120
2024-01-01 08:10:00,2001.5,2003.0,2001.0,2002.5,90
            """,
        )
        df, rapport = charger_ohlcv(fichier)
        assert len(df) == 3
        assert rapport.pas_minutes == 5
        assert list(df.columns) == ["open", "high", "low", "close", "volume"]

    def test_alias_metatrader(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "mt5.csv",
            """
<DATE>,<TIME>,<OPEN>,<HIGH>,<LOW>,<CLOSE>,<TICKVOL>,<SPREAD>
2024.01.01,08:00:00,2000.0,2001.0,1999.0,2000.5,100,25
2024.01.01,08:05:00,2000.5,2002.0,2000.0,2001.5,120,28
2024.01.01,08:10:00,2001.5,2003.0,2001.0,2002.5,90,22
            """,
        )
        df, rapport = charger_ohlcv(fichier)
        assert len(df) == 3
        assert "spread" in df.columns
        assert df["open"].iloc[0] == pytest.approx(2000.0)

    def test_lignes_desordonnees_remises_en_ordre(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "desordre.csv",
            """
datetime,open,high,low,close
2024-01-01 08:10:00,2001.5,2003.0,2001.0,2002.5
2024-01-01 08:00:00,2000.0,2001.0,1999.0,2000.5
2024-01-01 08:05:00,2000.5,2002.0,2000.0,2001.5
            """,
        )
        df, rapport = charger_ohlcv(fichier)
        assert rapport.nb_lignes_desordonnees > 0
        assert df.index.is_monotonic_increasing

    def test_doublons_supprimes(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "doublons.csv",
            """
datetime,open,high,low,close
2024-01-01 08:00:00,2000.0,2001.0,1999.0,2000.5
2024-01-01 08:00:00,2000.0,2001.0,1999.0,2000.9
2024-01-01 08:05:00,2000.5,2002.0,2000.0,2001.5
            """,
        )
        df, rapport = charger_ohlcv(fichier)
        assert rapport.nb_doublons_supprimes == 1
        assert len(df) == 2
        # La derniere cotation recue fait foi.
        assert df["close"].iloc[0] == pytest.approx(2000.9)

    def test_ohlc_incoherents_corriges_et_comptes(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "incoherent.csv",
            """
datetime,open,high,low,close
2024-01-01 08:00:00,2000.0,1999.0,1999.0,2000.5
2024-01-01 08:05:00,2000.5,2002.0,2001.0,2001.5
            """,
        )
        df, rapport = charger_ohlcv(fichier)
        assert rapport.nb_ohlc_incoherents == 2
        assert df["high"].iloc[0] >= df["close"].iloc[0]
        assert df["low"].iloc[1] <= df["open"].iloc[1]

    def test_colonne_manquante_rejetee(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "partiel.csv",
            """
datetime,open,high,close
2024-01-01 08:00:00,2000.0,2001.0,2000.5
            """,
        )
        with pytest.raises(ValueError, match="Colonnes OHLC absentes"):
            charger_ohlcv(fichier)

    def test_fichier_absent(self, tmp_path):
        with pytest.raises(FileNotFoundError):
            charger_ohlcv(tmp_path / "inexistant.csv")

    def test_filtre_de_periode(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "periode.csv",
            """
datetime,open,high,low,close
2024-01-01 08:00:00,2000.0,2001.0,1999.0,2000.5
2024-01-02 08:00:00,2000.5,2002.0,2000.0,2001.5
2024-01-03 08:00:00,2001.5,2003.0,2001.0,2002.5
            """,
        )
        df, _ = charger_ohlcv(fichier, debut="2024-01-02", fin="2024-01-02 23:59")
        assert len(df) == 1


class TestQualite:
    def test_trou_en_semaine_signale(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "trou.csv",
            """
datetime,open,high,low,close
2024-01-02 08:00:00,2000.0,2001.0,1999.0,2000.5
2024-01-02 08:05:00,2000.5,2002.0,2000.0,2001.5
2024-01-02 09:00:00,2001.5,2003.0,2001.0,2002.5
            """,
        )
        _, rapport = charger_ohlcv(fichier, pas_minutes=5)
        assert len(rapport.trous) == 1
        assert rapport.trous[0][2] == 10  # dix barres manquantes
        assert rapport.couverture_pct < 100

    def test_fermeture_du_week_end_non_comptee_comme_trou(self, tmp_path):
        # Vendredi 21h -> lundi 00h : fermeture normale du marche.
        fichier = ecrire_csv(
            tmp_path / "weekend.csv",
            """
datetime,open,high,low,close
2024-01-05 20:55:00,2000.0,2001.0,1999.0,2000.5
2024-01-05 21:00:00,2000.5,2002.0,2000.0,2001.5
2024-01-08 00:00:00,2001.5,2003.0,2001.0,2002.5
            """,
        )
        _, rapport = charger_ohlcv(fichier, pas_minutes=5)
        assert rapport.trous == []
        assert rapport.couverture_pct == pytest.approx(100.0)

    def test_resume_lisible(self, tmp_path):
        fichier = ecrire_csv(
            tmp_path / "resume.csv",
            """
datetime,open,high,low,close
2024-01-02 08:00:00,2000.0,2001.0,1999.0,2000.5
2024-01-02 08:05:00,2000.5,2002.0,2000.0,2001.5
            """,
        )
        _, rapport = charger_ohlcv(fichier)
        texte = rapport.resume()
        assert "Barres" in texte and "Couverture" in texte


class TestConversion:
    def test_serie_expose_des_tableaux_numpy(self):
        index = pd.date_range("2024-01-01 08:00", periods=4, freq="5min")
        df = pd.DataFrame(
            {
                "open": [1.0, 2.0, 3.0, 4.0],
                "high": [1.5, 2.5, 3.5, 4.5],
                "low": [0.5, 1.5, 2.5, 3.5],
                "close": [1.2, 2.2, 3.2, 4.2],
            },
            index=index,
        )
        serie = vers_serie(df, pas_minutes=5)
        assert len(serie) == 4
        assert isinstance(serie.close, np.ndarray)
        assert serie.spread is None
        assert list(serie.heures) == [8, 8, 8, 8]
        assert list(serie.jours_semaine) == [0, 0, 0, 0]  # 2024-01-01 est un lundi

    def test_sous_serie_conserve_le_typage(self):
        index = pd.date_range("2024-01-01 08:00", periods=10, freq="5min")
        df = pd.DataFrame(
            {
                "open": np.arange(10, dtype=float),
                "high": np.arange(10, dtype=float) + 0.5,
                "low": np.arange(10, dtype=float) - 0.5,
                "close": np.arange(10, dtype=float) + 0.2,
                "spread": np.full(10, 0.25),
            },
            index=index,
        )
        serie = vers_serie(df, pas_minutes=5)
        morceau = serie.sous_serie(2, 6)
        assert len(morceau) == 4
        assert morceau.open[0] == pytest.approx(2.0)
        assert morceau.spread is not None and len(morceau.spread) == 4

    def test_colonne_manquante_refusee(self):
        df = pd.DataFrame({"open": [1.0], "high": [1.0], "low": [1.0]})
        with pytest.raises(ValueError, match="Colonne manquante"):
            vers_serie(df)
