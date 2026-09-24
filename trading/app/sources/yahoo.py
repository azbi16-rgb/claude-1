"""Actions, ETF, forex et matières premières via Yahoo Finance (yfinance).

Données gratuites, parfois différées de 15 minutes selon la place de cotation :
suffisantes pour l'analyse, pas pour du scalping.
"""

from .base import Bougie, ErreurDonnees

# Profondeur d'historique maximale acceptée par Yahoo pour chaque intervalle.
PERIODES = {"5m": "60d", "15m": "60d", "1h": "730d", "1d": "10y", "1wk": "max"}


def symbole_yahoo(marche: str, symbole: str) -> str:
    symbole = symbole.strip().upper()
    if marche == "forex":
        # « EUR/USD » ou « EURUSD » → « EURUSD=X »
        paire = symbole.replace("/", "").replace("=X", "")
        return f"{paire}=X"
    return symbole


def _agreger_4h(bougies: list[Bougie]) -> list[Bougie]:
    """Yahoo ne fournit pas de 4h : on regroupe les bougies horaires."""
    groupes: dict[int, list[Bougie]] = {}
    for b in bougies:
        groupes.setdefault(b.t // 14_400 * 14_400, []).append(b)
    return [
        Bougie(t, g[0].o, max(x.h for x in g), min(x.l for x in g), g[-1].c, sum(x.v for x in g))
        for t, g in sorted(groupes.items())
    ]


def bougies(marche: str, symbole: str, unite: str) -> list[Bougie]:
    import yfinance as yf  # import tardif : ralentit le démarrage

    intervalle = "1h" if unite == "4h" else unite
    code = symbole_yahoo(marche, symbole)
    try:
        df = yf.Ticker(code).history(
            period=PERIODES[intervalle], interval=intervalle, auto_adjust=False
        )
    except Exception as exc:  # yfinance lève des types d'exception variés
        raise ErreurDonnees(f"Yahoo Finance : échec pour {code} ({exc}).") from exc
    if df is None or df.empty:
        raise ErreurDonnees(
            f"Yahoo Finance ne renvoie aucun cours pour {code}. "
            "Vérifiez le symbole (ex. AAPL, MC.PA, EUR/USD, GC=F)."
        )
    resultat = [
        Bougie(
            int(index.timestamp()),
            float(ligne["Open"]),
            float(ligne["High"]),
            float(ligne["Low"]),
            float(ligne["Close"]),
            float(ligne.get("Volume", 0) or 0),
        )
        for index, ligne in df.iterrows()
        if ligne["Close"] == ligne["Close"]  # écarte les NaN
    ]
    return _agreger_4h(resultat) if unite == "4h" else resultat
