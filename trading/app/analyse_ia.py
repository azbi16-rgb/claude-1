"""Lecture technique commentée par l'IA locale (Ollama + Qwen3).

L'IA reçoit un résumé chiffré calculé ici, pas les cours bruts : le modèle
local dispose d'un contexte limité (4096 à 8192 jetons selon la VRAM), et un
résumé exact vaut mieux qu'un long tableau qu'il lirait mal. Son avis est
consultatif ; il ne déclenche jamais d'ordre.
"""

import re

import httpx

from . import indicateurs as ind
from .sources import Bougie

SYSTEME = (
    "Tu es un analyste de marchés financiers expérimenté et rigoureux. "
    "Tu réponds en français, de façon structurée et concise. "
    "À partir des données chiffrées fournies, et d'elles seules, donne :\n"
    "1. La tendance (court et moyen terme) et sa force.\n"
    "2. Les niveaux clés (supports, résistances) tirés des chiffres.\n"
    "3. Un scénario haussier et un scénario baissier, chacun avec son niveau d'invalidation.\n"
    "4. Les risques et ce qui manque pour conclure.\n"
    "N'invente aucune donnée, n'affirme aucune certitude, ne donne aucun ordre d'achat ou de vente. "
    "Termine par : « Analyse technique indicative, pas un conseil en investissement. »"
)


class ErreurIA(Exception):
    pass


def _dernier(serie):
    return next((v for v in reversed(serie) if v is not None), None)


def _variation(clotures: list[float], n: int):
    if len(clotures) <= n:
        return None
    return (clotures[-1] / clotures[-1 - n] - 1) * 100


def resume_technique(bougies: list[Bougie]) -> dict:
    if len(bougies) < 30:
        raise ValueError("Historique insuffisant pour une analyse (30 bougies minimum).")
    c = [b.c for b in bougies]
    h = [b.h for b in bougies]
    l = [b.l for b in bougies]  # noqa: E741
    _, macd_signal, macd_histo = ind.macd(c)
    milieu, haut, bas = ind.bollinger(c)
    atr = _dernier(ind.atr(h, l, c))
    recent = bougies[-50:]
    arrondi = lambda v, n=4: round(v, n) if v is not None else None  # noqa: E731
    haut_b, bas_b = _dernier(haut), _dernier(bas)
    return {
        "cours": c[-1],
        "variation_1_pct": arrondi(_variation(c, 1), 2),
        "variation_20_pct": arrondi(_variation(c, 20), 2),
        "sma20": arrondi(_dernier(ind.sma(c, 20))),
        "sma50": arrondi(_dernier(ind.sma(c, 50))),
        "sma200": arrondi(_dernier(ind.sma(c, 200))),
        "rsi14": arrondi(_dernier(ind.rsi(c)), 1),
        "macd_histogramme": arrondi(_dernier(macd_histo)),
        "macd_signal": arrondi(_dernier(macd_signal)),
        "bollinger_haut": arrondi(haut_b),
        "bollinger_milieu": arrondi(_dernier(milieu)),
        "bollinger_bas": arrondi(bas_b),
        "position_dans_bollinger_pct": (
            arrondi((c[-1] - bas_b) / (haut_b - bas_b) * 100, 1)
            if haut_b is not None and haut_b != bas_b else None
        ),
        "atr14": arrondi(atr),
        "atr14_pct": arrondi(atr / c[-1] * 100, 2) if atr else None,
        "plus_haut_50": max(b.h for b in recent),
        "plus_bas_50": min(b.l for b in recent),
        "nombre_bougies": len(bougies),
    }


def _choisir_modele(client: httpx.Client, url: str, impose: str) -> str:
    if impose:
        return impose
    try:
        modeles = [m["name"] for m in client.get(f"{url}/api/tags").json().get("models", [])]
    except httpx.HTTPError as exc:
        raise ErreurIA(f"Ollama injoignable sur {url}. Est-il lancé ? ({exc})") from exc
    if not modeles:
        raise ErreurIA("Aucun modèle installé dans Ollama. Lancez d'abord scripts/install-ia-locale.ps1.")
    # Le modèle retenu par le script d'installation est un qwen3 : on le privilégie.
    return next((m for m in modeles if m.startswith("qwen3")), modeles[0])


def analyser(marche: str, symbole: str, unite: str, bougies: list[Bougie],
             url: str, modele: str = "", delai: float = 300,
             transport: httpx.BaseTransport | None = None) -> dict:
    resume = resume_technique(bougies)
    donnees = "\n".join(f"- {k} : {v}" for k, v in resume.items())
    question = f"Instrument : {symbole} (marché : {marche}), unité de temps : {unite}.\n{donnees}"
    with httpx.Client(timeout=delai, transport=transport) as client:
        choisi = _choisir_modele(client, url, modele)
        try:
            reponse = client.post(f"{url}/api/chat", json={
                "model": choisi,
                "stream": False,
                "think": False,  # réponse directe : plus rapide sur un GPU de 4 à 6 Go
                "options": {"temperature": 0.3},
                "messages": [{"role": "system", "content": SYSTEME},
                             {"role": "user", "content": question}],
            })
            reponse.raise_for_status()
        except httpx.HTTPError as exc:
            raise ErreurIA(f"Échec de l'appel à Ollama ({choisi}) : {exc}") from exc
    texte = reponse.json().get("message", {}).get("content", "")
    texte = re.sub(r"<think>.*?</think>", "", texte, flags=re.S).strip()
    return {"modele": choisi, "resume": resume, "analyse": texte}
