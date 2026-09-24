"""Ordres réels sur une plateforme crypto, via ccxt.

Garde-fous, tous obligatoires :
1. TRADING_REEL=1 et les clés CCXT_CLE / CCXT_SECRET dans l'environnement ;
2. le mot CONFIRMER saisi par l'utilisateur pour chaque ordre ;
3. un ordre = un clic : aucune boucle, aucun ordre déclenché par le logiciel.

Utilisez une clé d'API SANS droit de retrait. Les actions, le forex et les
matières premières se négocient chez votre courtier habituel : ce module ne
couvre que les plateformes crypto prises en charge par ccxt.
"""

from ..config import Config
from ..stockage import Stockage

MOT_DE_CONFIRMATION = "CONFIRMER"


class ErreurReel(ValueError):
    pass


class CourtierReel:
    mode = "reel"

    def __init__(self, config: Config, stockage: Stockage):
        self.config = config
        self.stockage = stockage
        self._client = None

    def _plateforme(self):
        if not self.config.reel_configure:
            raise ErreurReel(
                "Mode réel désactivé. Définissez TRADING_REEL=1, CCXT_CLE et CCXT_SECRET "
                "avant de lancer le logiciel (voir trading/README.md)."
            )
        if self._client is None:
            import ccxt

            classe = getattr(ccxt, self.config.ccxt_plateforme, None)
            if classe is None:
                raise ErreurReel(f"Plateforme inconnue de ccxt : {self.config.ccxt_plateforme}.")
            self._client = classe({
                "apiKey": self.config.ccxt_cle,
                "secret": self.config.ccxt_secret,
                "enableRateLimit": True,
            })
        return self._client

    def soldes(self) -> dict:
        brut = self._plateforme().fetch_balance()
        return {devise: montant for devise, montant in (brut.get("total") or {}).items() if montant}

    def passer_ordre(self, marche: str, symbole: str, sens: str, quantite: float,
                     confirmation: str, stop=None, objectif=None, note: str = "") -> dict:
        if confirmation != MOT_DE_CONFIRMATION:
            raise ErreurReel(f"Ordre réel non envoyé : tapez {MOT_DE_CONFIRMATION} pour confirmer.")
        if marche != "crypto":
            raise ErreurReel(
                "Ordres réels disponibles uniquement pour la crypto. Pour les actions, ETF, "
                "forex et matières premières, passez l'ordre chez votre courtier."
            )
        if sens not in ("achat", "vente") or quantite <= 0:
            raise ErreurReel("Sens ou quantité invalide.")

        client = self._plateforme()
        symbole = symbole.strip().upper()
        client.load_markets()
        quantite = float(client.amount_to_precision(symbole, quantite))
        ordre = client.create_order(symbole, "market", "buy" if sens == "achat" else "sell", quantite)

        prix = float(ordre.get("average") or ordre.get("price") or 0)
        frais = float((ordre.get("fee") or {}).get("cost") or 0)
        with self.stockage.connexion() as cx:
            identifiant = self.stockage.journaliser(
                cx, mode=self.mode, marche=marche, symbole=symbole, sens=sens,
                quantite=float(ordre.get("filled") or quantite), prix=prix, frais=frais,
                stop=stop, objectif=objectif, note=note, reference=str(ordre.get("id", "")))
        return {"id": identifiant, "mode": self.mode, "reference": ordre.get("id"),
                "statut": ordre.get("status"), "prix": prix}
