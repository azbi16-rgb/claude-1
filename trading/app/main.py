"""Serveur local de la station de trading.

Lancement : uvicorn app.main:creer_app --factory --host 127.0.0.1 --port 8765
(depuis le dossier trading/).
Le serveur n'écoute que sur la machine locale : les clés d'API éventuelles ne
sont jamais exposées au réseau.
"""

from pathlib import Path
from typing import Literal, Optional

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from . import analyse_ia, indicateurs as ind, risque, sources
from .config import Config, charger
from .courtiers.papier import CourtierPapier
from .courtiers.reel import MOT_DE_CONFIRMATION, CourtierReel
from .instruments import PAR_DEFAUT
from .stockage import Stockage

STATIQUE = Path(__file__).parent / "static"

Marche = Literal["actions", "etf", "forex", "matieres", "crypto", "demo"]
Sens = Literal["achat", "vente"]


class Ordre(BaseModel):
    mode: Literal["papier", "reel"] = "papier"
    marche: Marche
    symbole: str = Field(min_length=1, max_length=40)
    sens: Sens
    quantite: float = Field(gt=0)
    stop: Optional[float] = Field(default=None, gt=0)
    objectif: Optional[float] = Field(default=None, gt=0)
    note: str = Field(default="", max_length=2000)
    confirmation: str = ""


class DemandeRisque(BaseModel):
    capital: float
    risque_pct: float
    entree: float
    stop: float
    sens: Sens = "achat"
    objectif: Optional[float] = None
    pas_quantite: float = 0.0
    taille_contrat: float = 1.0


class Alerte(BaseModel):
    marche: Marche
    symbole: str = Field(min_length=1, max_length=40)
    condition: Literal[">=", "<="]
    prix: float = Field(gt=0)
    note: str = Field(default="", max_length=500)


class Favori(BaseModel):
    marche: Marche
    symbole: str = Field(min_length=1, max_length=40)
    libelle: str = Field(default="", max_length=80)


class DemandeAnalyse(BaseModel):
    marche: Marche
    symbole: str = Field(min_length=1, max_length=40)
    unite: str = "1d"


def _serie(temps: list[int], valeurs) -> list[dict]:
    return [{"time": t, "value": round(v, 6)} for t, v in zip(temps, valeurs) if v is not None]


def creer_app(config: Optional[Config] = None) -> FastAPI:
    config = config or charger()
    premier_lancement = not config.base_de_donnees.exists()
    stockage = Stockage(config.base_de_donnees, config.capital_papier)
    if premier_lancement:
        for marche, symbole, libelle in PAR_DEFAUT:
            stockage.ajouter_favori(marche, symbole, libelle)
    papier = CourtierPapier(stockage, config.frais_papier_pct, config.levier_max_papier)
    reel = CourtierReel(config, stockage)

    app = FastAPI(title="Station de trading", docs_url="/api/docs")

    def donnees(fonction, *args):
        """Traduit les erreurs métier en réponses HTTP lisibles."""
        try:
            return fonction(*args)
        except sources.ErreurDonnees as exc:
            raise HTTPException(502, str(exc)) from exc
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc

    def prix_ou_none(marche: str, symbole: str) -> Optional[float]:
        try:
            return sources.dernier_prix(marche, symbole)
        except (sources.ErreurDonnees, ValueError):
            return None

    # --- interface -----------------------------------------------------------

    @app.get("/", include_in_schema=False)
    def accueil():
        return FileResponse(STATIQUE / "index.html")

    app.mount("/static", StaticFiles(directory=STATIQUE), name="static")

    # --- marché ------------------------------------------------------------

    @app.get("/api/etat")
    def etat():
        return {
            "marches": sources.MARCHES,
            "unites": sources.UNITES,
            "reel_disponible": config.reel_configure,
            "plateforme_crypto": config.ccxt_plateforme,
            "mot_de_confirmation": MOT_DE_CONFIRMATION,
            "frais_papier_pct": config.frais_papier_pct,
            "levier_max_papier": config.levier_max_papier,
        }

    @app.get("/api/favoris")
    def lister_favoris():
        return stockage.favoris()

    @app.post("/api/favoris")
    def ajouter_favori(f: Favori):
        stockage.ajouter_favori(f.marche, f.symbole.strip(), f.libelle)
        return {"ok": True}

    @app.delete("/api/favoris/{marche}/{symbole:path}")
    def retirer_favori(marche: str, symbole: str):
        stockage.retirer_favori(marche, symbole)
        return {"ok": True}

    @app.get("/api/bougies")
    def bougies(marche: Marche, symbole: str, unite: str = "1d"):
        liste = donnees(sources.charger_bougies, marche, symbole, unite)
        t = [b.t for b in liste]
        c = [b.c for b in liste]
        macd, signal, histo = ind.macd(c)
        milieu, haut, bas = ind.bollinger(c)
        return {
            "symbole": symbole.upper(),
            "bougies": [{"time": b.t, "open": b.o, "high": b.h, "low": b.l, "close": b.c} for b in liste],
            "volumes": [{"time": b.t, "value": b.v, "hausse": b.c >= b.o} for b in liste],
            "indicateurs": {
                "sma20": _serie(t, ind.sma(c, 20)),
                "sma50": _serie(t, ind.sma(c, 50)),
                "sma200": _serie(t, ind.sma(c, 200)),
                "ema21": _serie(t, ind.ema(c, 21)),
                "boll_haut": _serie(t, haut),
                "boll_milieu": _serie(t, milieu),
                "boll_bas": _serie(t, bas),
                "rsi": _serie(t, ind.rsi(c)),
                "macd": _serie(t, macd),
                "macd_signal": _serie(t, signal),
                "macd_histo": _serie(t, histo),
                "atr": _serie(t, ind.atr([b.h for b in liste], [b.l for b in liste], c)),
            },
        }

    @app.get("/api/prix")
    def prix(marche: Marche, symbole: str):
        return {"prix": donnees(sources.dernier_prix, marche, symbole)}

    # --- compte et ordres --------------------------------------------------

    @app.get("/api/compte")
    def compte():
        base = stockage.compte()
        lignes, valeur_positions, latent_total = [], 0.0, 0.0
        for p in stockage.positions():
            cours = prix_ou_none(p["marche"], p["symbole"])
            reference = cours if cours is not None else p["prix_moyen"]
            latent = (reference - p["prix_moyen"]) * p["quantite"]
            valeur_positions += p["quantite"] * reference
            latent_total += latent
            alerte = None
            if cours is not None and p["stop"]:
                if (p["quantite"] > 0 and cours <= p["stop"]) or (p["quantite"] < 0 and cours >= p["stop"]):
                    alerte = "stop atteint"
            if cours is not None and p["objectif"] and alerte is None:
                if (p["quantite"] > 0 and cours >= p["objectif"]) or (p["quantite"] < 0 and cours <= p["objectif"]):
                    alerte = "objectif atteint"
            lignes.append({**p, "cours": cours, "pnl_latent": round(latent, 2),
                           "pnl_latent_pct": round((reference / p["prix_moyen"] - 1) * 100 * (1 if p["quantite"] > 0 else -1), 2),
                           "alerte": alerte})
        valeur = base["especes"] + valeur_positions
        return {
            "capital_initial": base["capital_initial"],
            "especes": round(base["especes"], 2),
            "valeur": round(valeur, 2),
            "performance_pct": round((valeur / base["capital_initial"] - 1) * 100, 2),
            "pnl_latent": round(latent_total, 2),
            "pnl_realise_net": round(stockage.pnl_realise_total("papier"), 2),
            "positions": lignes,
        }

    @app.get("/api/compte/reel")
    def compte_reel():
        return donnees(reel.soldes)

    @app.get("/api/ordres")
    def journal():
        return stockage.ordres()

    @app.post("/api/ordres")
    def passer_ordre(o: Ordre):
        if o.mode == "reel":
            return donnees(lambda: reel.passer_ordre(
                o.marche, o.symbole, o.sens, o.quantite, o.confirmation, o.stop, o.objectif, o.note))
        cours = donnees(sources.dernier_prix, o.marche, o.symbole)
        return donnees(lambda: papier.passer_ordre(
            o.marche, o.symbole, o.sens, o.quantite, cours, o.stop, o.objectif, o.note,
            valoriser=prix_ou_none))

    @app.post("/api/risque")
    def calcul_risque(d: DemandeRisque):
        return donnees(lambda: risque.taille_position(**d.model_dump()))

    # --- alertes -----------------------------------------------------------

    @app.get("/api/alertes")
    def lister_alertes():
        return stockage.alertes()

    @app.post("/api/alertes")
    def creer_alerte(a: Alerte):
        return {"id": donnees(stockage.ajouter_alerte, a.marche, a.symbole.strip(), a.condition, a.prix, a.note)}

    @app.delete("/api/alertes/{identifiant}")
    def supprimer_alerte(identifiant: int):
        stockage.retirer_alerte(identifiant)
        return {"ok": True}

    @app.post("/api/alertes/verifier")
    def verifier_alertes():
        """Compare les alertes actives au dernier cours. Signale, n'agit pas."""
        declenchees = []
        for a in stockage.alertes():
            if a["declenchee_le"]:
                continue
            cours = prix_ou_none(a["marche"], a["symbole"])
            if cours is None:
                continue
            if (a["condition"] == ">=" and cours >= a["prix"]) or (a["condition"] == "<=" and cours <= a["prix"]):
                stockage.marquer_alerte(a["id"])
                declenchees.append({**a, "cours": cours})
        return declenchees

    # --- IA locale ---------------------------------------------------------

    @app.post("/api/analyse")
    def analyse(d: DemandeAnalyse):
        liste = donnees(sources.charger_bougies, d.marche, d.symbole, d.unite)
        try:
            return analyse_ia.analyser(d.marche, d.symbole, d.unite, liste,
                                       config.ollama_url, config.ollama_modele)
        except analyse_ia.ErreurIA as exc:
            raise HTTPException(503, str(exc)) from exc
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc

    return app

