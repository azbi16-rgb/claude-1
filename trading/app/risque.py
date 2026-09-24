"""Calcul de la taille de position à partir du risque accepté.

Principe : on fixe d'abord ce qu'on accepte de perdre si le stop est touché
(par exemple 1 % du capital), et la quantité en découle. C'est le stop qui
détermine la taille, jamais l'inverse.
"""

import math
from typing import Optional


def taille_position(
    capital: float,
    risque_pct: float,
    entree: float,
    stop: float,
    sens: str = "achat",
    objectif: Optional[float] = None,
    pas_quantite: float = 0.0,
    taille_contrat: float = 1.0,
) -> dict:
    if capital <= 0:
        raise ValueError("Le capital doit être positif.")
    if not 0 < risque_pct <= 100:
        raise ValueError("Le risque doit être compris entre 0 et 100 %.")
    if entree <= 0 or stop <= 0:
        raise ValueError("Les prix d'entrée et de stop doivent être positifs.")
    if sens not in ("achat", "vente"):
        raise ValueError("Le sens doit être « achat » ou « vente ».")
    if sens == "achat" and stop >= entree:
        raise ValueError("À l'achat, le stop doit être sous le prix d'entrée.")
    if sens == "vente" and stop <= entree:
        raise ValueError("À la vente, le stop doit être au-dessus du prix d'entrée.")
    if objectif is not None:
        if sens == "achat" and objectif <= entree:
            raise ValueError("À l'achat, l'objectif doit être au-dessus du prix d'entrée.")
        if sens == "vente" and objectif >= entree:
            raise ValueError("À la vente, l'objectif doit être sous le prix d'entrée.")

    risque_montant = capital * risque_pct / 100
    ecart = abs(entree - stop)
    quantite = risque_montant / (ecart * taille_contrat)
    if pas_quantite > 0:
        # Arrondi vers le bas : on ne dépasse jamais le risque fixé.
        quantite = math.floor(quantite / pas_quantite + 1e-9) * pas_quantite
    valeur = quantite * entree * taille_contrat

    return {
        "quantite": round(quantite, 8),
        "risque_montant": round(quantite * ecart * taille_contrat, 2),
        "risque_max": round(risque_montant, 2),
        "valeur_position": round(valeur, 2),
        "levier": round(valeur / capital, 2),
        "ecart_stop_pct": round(ecart / entree * 100, 3),
        "ratio_rendement_risque": (
            round(abs(objectif - entree) / ecart, 2) if objectif is not None else None
        ),
        "gain_potentiel": (
            round(quantite * abs(objectif - entree) * taille_contrat, 2)
            if objectif is not None else None
        ),
    }
