"""Paper trading : ordres simulés au dernier cours, avec argent fictif.

Comptabilité :
- une position est une quantité signée (négative = vendeuse) et un prix moyen ;
- renforcer une position recalcule le prix moyen pondéré ;
- réduire ou clôturer réalise le P&L sur la partie fermée ;
- retourner une position (passer d'acheteur à vendeur) ouvre la nouvelle
  partie au prix d'exécution.
"""

import time
from typing import Callable, Optional

from ..stockage import Stockage

EPSILON = 1e-9


def _signe(x: float) -> int:
    return (x > 0) - (x < 0)


class ErreurOrdre(ValueError):
    pass


class CourtierPapier:
    mode = "papier"

    def __init__(self, stockage: Stockage, frais_pct: float = 0.1, levier_max: float = 1.0):
        self.stockage = stockage
        self.frais_pct = frais_pct
        self.levier_max = levier_max

    def passer_ordre(
        self,
        marche: str,
        symbole: str,
        sens: str,
        quantite: float,
        prix: float,
        stop: Optional[float] = None,
        objectif: Optional[float] = None,
        note: str = "",
        valoriser: Optional[Callable[[str, str], Optional[float]]] = None,
    ) -> dict:
        """Exécute un ordre au marché au prix fourni (le dernier cours connu).

        `valoriser(marche, symbole)` donne le cours des autres positions pour le
        contrôle d'exposition ; s'il est inconnu, leur prix moyen sert d'approximation.
        """
        symbole = symbole.strip().upper()
        if sens not in ("achat", "vente"):
            raise ErreurOrdre("Le sens doit être « achat » ou « vente ».")
        if quantite <= 0:
            raise ErreurOrdre("La quantité doit être positive.")
        if prix <= 0:
            raise ErreurOrdre("Prix d'exécution invalide.")

        delta = quantite if sens == "achat" else -quantite
        frais = abs(delta) * prix * self.frais_pct / 100

        with self.stockage.connexion() as cx:
            especes = cx.execute("SELECT especes FROM compte WHERE id = 1").fetchone()[0]
            lignes = {(r["marche"], r["symbole"]): dict(r) for r in cx.execute("SELECT * FROM positions")}
            existante = lignes.get((marche, symbole))
            q0 = existante["quantite"] if existante else 0.0
            p0 = existante["prix_moyen"] if existante else 0.0

            pnl = 0.0
            q1 = q0 + delta
            if abs(q1) < EPSILON:
                q1 = 0.0
            if q0 == 0 or _signe(q0) == _signe(delta):
                p1 = (q0 * p0 + delta * prix) / q1
            else:
                fermee = min(abs(delta), abs(q0))
                pnl = fermee * (prix - p0) * _signe(q0)
                if q1 == 0:
                    p1 = 0.0
                elif _signe(q1) == _signe(q0):
                    p1 = p0
                else:
                    p1 = prix
            nouvelles_especes = especes - delta * prix - frais

            # Contrôle d'exposition : valeur brute des positions / valeur du compte.
            def cours(m: str, s: str, pm: float) -> float:
                if (m, s) == (marche, symbole):
                    return prix
                cours_connu = valoriser(m, s) if valoriser else None
                return cours_connu if cours_connu is not None else pm

            apres = {k: (v["quantite"], v["prix_moyen"]) for k, v in lignes.items()}
            apres[(marche, symbole)] = (q1, p1)
            exposition = sum(abs(q) * cours(m, s, pm) for (m, s), (q, pm) in apres.items())
            valeur_compte = nouvelles_especes + sum(q * cours(m, s, pm) for (m, s), (q, pm) in apres.items())
            if valeur_compte <= 0:
                raise ErreurOrdre("Ordre refusé : la valeur du compte deviendrait nulle ou négative.")
            reduit = abs(q1) < abs(q0) and _signe(q1) in (0, _signe(q0))
            if not reduit and exposition > valeur_compte * self.levier_max + EPSILON:
                raise ErreurOrdre(
                    f"Ordre refusé : exposition de {exposition:,.2f} pour un compte de "
                    f"{valeur_compte:,.2f} (levier maximal {self.levier_max:g}). "
                    "Réduisez la quantité ou relevez TRADING_LEVIER_MAX_PAPIER."
                )

            cx.execute("UPDATE compte SET especes = ? WHERE id = 1", (nouvelles_especes,))
            if q1 == 0:
                cx.execute("DELETE FROM positions WHERE marche = ? AND symbole = ?", (marche, symbole))
            elif existante and _signe(q1) != _signe(q0):
                # Position retournée : l'ancien stop est du mauvais côté du prix.
                cx.execute(
                    "UPDATE positions SET quantite = ?, prix_moyen = ?, stop = ?, objectif = ?, "
                    "ouverte_le = ? WHERE marche = ? AND symbole = ?",
                    (q1, p1, stop, objectif, int(time.time()), marche, symbole))
            elif existante:
                cx.execute(
                    "UPDATE positions SET quantite = ?, prix_moyen = ?, stop = COALESCE(?, stop), "
                    "objectif = COALESCE(?, objectif) WHERE marche = ? AND symbole = ?",
                    (q1, p1, stop, objectif, marche, symbole))
            else:
                cx.execute(
                    "INSERT INTO positions VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (marche, symbole, q1, p1, stop, objectif, int(time.time())))
            identifiant = self.stockage.journaliser(
                cx, mode=self.mode, marche=marche, symbole=symbole, sens=sens, quantite=quantite,
                prix=prix, frais=round(frais, 6), pnl_realise=round(pnl, 6), stop=stop,
                objectif=objectif, note=note)

        return {"id": identifiant, "mode": self.mode, "prix": prix, "frais": round(frais, 2),
                "pnl_realise": round(pnl, 2), "position": q1}
