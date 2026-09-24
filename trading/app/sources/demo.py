"""Source hors ligne : cours synthétiques, reproductibles d'un appel à l'autre.

Sert à découvrir le logiciel sans connexion et à exécuter les tests. Ces cours
n'ont aucun rapport avec un marché réel.
"""

import math
import random
import time
import zlib

from .base import SECONDES, Bougie

NOMBRE = 500


def bougies(symbole: str, unite: str, maintenant: float | None = None) -> list[Bougie]:
    pas = SECONDES[unite]
    fin = int((maintenant if maintenant is not None else time.time()) // pas * pas)
    # Même symbole et même unité : même série, quelle que soit l'heure.
    graine = zlib.crc32(f"{symbole}|{unite}".encode())
    rng = random.Random(graine)

    prix = 50 + graine % 200
    volatilite = 0.004 * math.sqrt(pas / 3600)
    resultat = []
    for i in range(NOMBRE):
        ouverture = prix
        derive = 0.0003 * math.sin(i / 40)
        cloture = max(0.01, ouverture * (1 + derive + rng.gauss(0, volatilite)))
        haut = max(ouverture, cloture) * (1 + abs(rng.gauss(0, volatilite / 2)))
        bas = min(ouverture, cloture) * (1 - abs(rng.gauss(0, volatilite / 2)))
        volume = round(1000 * (1 + abs(rng.gauss(0, 1))), 2)
        t = fin - (NOMBRE - 1 - i) * pas
        resultat.append((t, ouverture, haut, bas, cloture, volume))
        prix = cloture

    # Toutes les unités de temps finissent au même cours, propre au symbole :
    # le graphique et le prix d'exécution du ticket restent cohérents.
    ancre = 20 + zlib.crc32(symbole.encode()) % 300
    echelle = ancre / resultat[-1][4]
    return [Bougie(t, round(o * echelle, 4), round(h * echelle, 4), round(b * echelle, 4),
                   round(c * echelle, 4), v) for t, o, h, b, c, v in resultat]
