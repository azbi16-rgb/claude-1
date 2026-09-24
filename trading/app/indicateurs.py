"""Indicateurs techniques, en Python pur.

Chaque fonction renvoie une liste de même longueur que l'entrée ; les premières
valeurs, qui n'ont pas assez d'historique pour être calculées, valent None.
Les formules suivent les définitions de référence (Wilder pour RSI et ATR,
Appel pour le MACD, Bollinger avec écart-type de population).
"""

import math
from typing import Optional

Serie = list[Optional[float]]


def sma(valeurs: list[float], n: int) -> Serie:
    resultat: Serie = [None] * len(valeurs)
    somme = 0.0
    for i, v in enumerate(valeurs):
        somme += v
        if i >= n:
            somme -= valeurs[i - n]
        if i >= n - 1:
            resultat[i] = somme / n
    return resultat


def ema(valeurs: list[Optional[float]], n: int) -> Serie:
    """Moyenne exponentielle amorcée par la moyenne simple des n premières valeurs.

    Les None de tête (issus d'un autre indicateur) sont ignorés.
    """
    resultat: Serie = [None] * len(valeurs)
    debut = next((i for i, v in enumerate(valeurs) if v is not None), len(valeurs))
    if len(valeurs) - debut < n:
        return resultat
    k = 2 / (n + 1)
    courant = sum(valeurs[debut:debut + n]) / n
    resultat[debut + n - 1] = courant
    for i in range(debut + n, len(valeurs)):
        courant = valeurs[i] * k + courant * (1 - k)
        resultat[i] = courant
    return resultat


def _lissage_wilder(valeurs: list[float], n: int, depart: int) -> Serie:
    """Moyenne de Wilder à partir de valeurs[depart:] ; résultat aligné sur valeurs."""
    resultat: Serie = [None] * len(valeurs)
    if len(valeurs) - depart < n:
        return resultat
    courant = sum(valeurs[depart:depart + n]) / n
    resultat[depart + n - 1] = courant
    for i in range(depart + n, len(valeurs)):
        courant = (courant * (n - 1) + valeurs[i]) / n
        resultat[i] = courant
    return resultat


def rsi(clotures: list[float], n: int = 14) -> Serie:
    if len(clotures) < 2:
        return [None] * len(clotures)
    hausses = [0.0] + [max(clotures[i] - clotures[i - 1], 0.0) for i in range(1, len(clotures))]
    baisses = [0.0] + [max(clotures[i - 1] - clotures[i], 0.0) for i in range(1, len(clotures))]
    moy_h = _lissage_wilder(hausses, n, 1)
    moy_b = _lissage_wilder(baisses, n, 1)
    resultat: Serie = [None] * len(clotures)
    for i, (h, b) in enumerate(zip(moy_h, moy_b)):
        if h is None or b is None:
            continue
        if b == 0:
            resultat[i] = 100.0 if h > 0 else 50.0
        else:
            resultat[i] = 100 - 100 / (1 + h / b)
    return resultat


def macd(clotures: list[float], rapide: int = 12, lente: int = 26, signal: int = 9) -> tuple[Serie, Serie, Serie]:
    ema_r, ema_l = ema(clotures, rapide), ema(clotures, lente)
    ligne: Serie = [r - l if r is not None and l is not None else None for r, l in zip(ema_r, ema_l)]
    ligne_signal = ema(ligne, signal)
    histo: Serie = [m - s if m is not None and s is not None else None for m, s in zip(ligne, ligne_signal)]
    return ligne, ligne_signal, histo


def bollinger(clotures: list[float], n: int = 20, k: float = 2.0) -> tuple[Serie, Serie, Serie]:
    milieu = sma(clotures, n)
    haut: Serie = [None] * len(clotures)
    bas: Serie = [None] * len(clotures)
    for i, m in enumerate(milieu):
        if m is None:
            continue
        fenetre = clotures[i - n + 1:i + 1]
        ecart = math.sqrt(sum((x - m) ** 2 for x in fenetre) / n)
        haut[i], bas[i] = m + k * ecart, m - k * ecart
    return milieu, haut, bas


def atr(hauts: list[float], bas: list[float], clotures: list[float], n: int = 14) -> Serie:
    if not clotures:
        return []
    vrai_range = [hauts[0] - bas[0]] + [
        max(hauts[i] - bas[i], abs(hauts[i] - clotures[i - 1]), abs(bas[i] - clotures[i - 1]))
        for i in range(1, len(clotures))
    ]
    return _lissage_wilder(vrai_range, n, 1)
