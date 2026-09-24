import math

import pytest

from app import indicateurs as ind


def test_sma_simple():
    assert ind.sma([1, 2, 3, 4, 5], 3) == [None, None, 2, 3, 4]


def test_ema_sur_serie_constante_reste_constante():
    assert ind.ema([7.0] * 30, 10)[9:] == pytest.approx([7.0] * 21)


def test_ema_amorcee_par_la_moyenne_simple():
    # n = 3, k = 0,5 : amorce = moyenne(1, 2, 3) = 2 ; puis 4*0,5 + 2*0,5 = 3
    assert ind.ema([1, 2, 3, 4], 3) == [None, None, 2, 3]


def test_ema_ignore_les_none_de_tete():
    assert ind.ema([None, None, 1, 2, 3, 4], 3) == [None, None, None, None, 2, 3]


def test_rsi_extremes():
    assert ind.rsi(list(range(1, 40)))[-1] == 100.0
    assert ind.rsi(list(range(40, 1, -1)))[-1] == 0.0
    assert ind.rsi([5.0] * 30)[-1] == 50.0


def test_rsi_valeur_de_reference():
    # Hausses et baisses égales en alternance : RSI proche de 50.
    serie = [10 + (i % 2) for i in range(60)]
    assert ind.rsi(serie)[-1] == pytest.approx(50, abs=4)
    # Les 14 premières valeurs n'ont pas assez d'historique.
    assert ind.rsi(serie)[:14] == [None] * 14
    assert ind.rsi(serie)[14] is not None


def test_macd_nul_sur_serie_constante():
    ligne, signal, histo = ind.macd([3.0] * 60)
    assert ligne[-1] == pytest.approx(0)
    assert signal[-1] == pytest.approx(0)
    assert histo[-1] == pytest.approx(0)
    # Première valeur du signal : 26 + 9 - 2 = index 33.
    assert signal[32] is None and signal[33] is not None


def test_bollinger():
    milieu, haut, bas = ind.bollinger([2.0] * 25, 20, 2)
    assert milieu[-1] == haut[-1] == bas[-1] == 2.0
    valeurs = [1, 2, 3, 4, 5]
    milieu, haut, bas = ind.bollinger(valeurs, 5, 2)
    ecart = math.sqrt(2)  # écart-type de population de 1..5
    assert milieu[-1] == 3
    assert haut[-1] == pytest.approx(3 + 2 * ecart)
    assert bas[-1] == pytest.approx(3 - 2 * ecart)


def test_atr_range_constant():
    n = 30
    hauts, bas, clotures = [11.0] * n, [9.0] * n, [10.0] * n
    assert ind.atr(hauts, bas, clotures, 14)[-1] == pytest.approx(2.0)


def test_longueurs_preservees():
    serie = [float(i) for i in range(100)]
    assert len(ind.sma(serie, 20)) == len(ind.ema(serie, 20)) == len(ind.rsi(serie)) == 100
    assert all(len(s) == 100 for s in ind.macd(serie))
    assert all(len(s) == 100 for s in ind.bollinger(serie))


def test_series_trop_courtes():
    assert ind.ema([1, 2], 5) == [None, None]
    assert ind.rsi([1]) == [None]
    assert ind.atr([], [], []) == []
