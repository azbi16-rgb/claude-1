"""Tests de bout en bout du serveur, sur la source de démonstration hors ligne."""

import dataclasses

import pytest
from fastapi.testclient import TestClient

from app import sources
from app.config import charger
from app.main import creer_app


@pytest.fixture
def config(tmp_path, monkeypatch):
    for nom in ("TRADING_REEL", "CCXT_CLE", "CCXT_SECRET"):
        monkeypatch.delenv(nom, raising=False)
    sources.vider_cache()
    # Port 9 (discard) : aucun Ollama n'y répond, l'échec est immédiat.
    return dataclasses.replace(charger(), base_de_donnees=tmp_path / "api.db", frais_papier_pct=0,
                               ollama_url="http://127.0.0.1:9")


@pytest.fixture
def client(config):
    return TestClient(creer_app(config))


def test_page_d_accueil(client):
    r = client.get("/")
    assert r.status_code == 200
    assert "Station de trading" in r.text
    assert client.get("/static/app.js").status_code == 200


def test_liste_de_surveillance_initiale(client):
    favoris = client.get("/api/favoris").json()
    marches = {f["marche"] for f in favoris}
    assert marches == {"actions", "etf", "forex", "matieres", "crypto", "demo"}


def test_favoris_ajout_et_retrait(client):
    client.post("/api/favoris", json={"marche": "forex", "symbole": "aud/usd", "libelle": "Aussie"})
    assert any(f["symbole"] == "AUD/USD" for f in client.get("/api/favoris").json())
    client.delete("/api/favoris/forex/AUD/USD")
    assert not any(f["symbole"] == "AUD/USD" for f in client.get("/api/favoris").json())


def test_bougies_et_indicateurs(client):
    r = client.get("/api/bougies", params={"marche": "demo", "symbole": "DEMO-A", "unite": "1h"})
    assert r.status_code == 200
    d = r.json()
    assert len(d["bougies"]) == 500
    for nom in ("sma20", "sma50", "sma200", "ema21", "rsi", "macd", "macd_signal", "macd_histo", "boll_haut", "atr"):
        assert d["indicateurs"][nom], nom
    assert len(d["indicateurs"]["sma200"]) == 500 - 199
    temps = [b["time"] for b in d["bougies"]]
    assert temps == sorted(temps)


def test_parametres_invalides(client):
    assert client.get("/api/bougies", params={"marche": "demo", "symbole": "X", "unite": "3m"}).status_code == 400
    assert client.get("/api/bougies", params={"marche": "lune", "symbole": "X"}).status_code == 422


def test_source_en_erreur_renvoie_502(client, monkeypatch):
    def en_panne(*_):
        raise sources.ErreurDonnees("réseau coupé")
    monkeypatch.setattr(sources, "_source", en_panne)
    r = client.get("/api/bougies", params={"marche": "actions", "symbole": "AAPL"})
    assert r.status_code == 502
    assert "réseau coupé" in r.json()["detail"]


def test_cycle_complet_papier(client):
    prix = client.get("/api/prix", params={"marche": "demo", "symbole": "DEMO-A"}).json()["prix"]
    r = client.post("/api/ordres", json={
        "marche": "demo", "symbole": "DEMO-A", "sens": "achat", "quantite": 10,
        "stop": round(prix * 0.95, 4), "note": "test",
    })
    assert r.status_code == 200, r.text
    assert r.json()["prix"] == prix

    compte = client.get("/api/compte").json()
    (pos,) = compte["positions"]
    assert pos["quantite"] == 10 and pos["cours"] == prix and pos["pnl_latent"] == 0
    assert compte["valeur"] == pytest.approx(10_000)

    client.post("/api/ordres", json={"marche": "demo", "symbole": "DEMO-A", "sens": "vente", "quantite": 10})
    assert client.get("/api/compte").json()["positions"] == []
    assert len(client.get("/api/ordres").json()) == 2


def test_ordre_trop_gros_refuse(client):
    r = client.post("/api/ordres", json={"marche": "demo", "symbole": "DEMO-A", "sens": "achat", "quantite": 1e9})
    assert r.status_code == 400
    assert "exposition" in r.json()["detail"]


def test_signal_de_stop_sur_position(client):
    prix = client.get("/api/prix", params={"marche": "demo", "symbole": "DEMO-B"}).json()["prix"]
    # Stop placé au-dessus du cours : il est déjà « touché ».
    client.post("/api/ordres", json={"marche": "demo", "symbole": "DEMO-B", "sens": "achat",
                                     "quantite": 1, "stop": prix * 1.01})
    (pos,) = client.get("/api/compte").json()["positions"]
    assert pos["alerte"] == "stop atteint"
    # Le logiciel signale mais ne clôture pas : la position est toujours là.
    assert pos["quantite"] == 1


def test_calcul_de_risque(client):
    r = client.post("/api/risque", json={"capital": 10_000, "risque_pct": 1, "entree": 100, "stop": 98})
    assert r.json()["quantite"] == 50
    assert client.post("/api/risque", json={"capital": 10_000, "risque_pct": 1, "entree": 100, "stop": 102}).status_code == 400


def test_alertes(client):
    prix = client.get("/api/prix", params={"marche": "demo", "symbole": "DEMO-A"}).json()["prix"]
    client.post("/api/alertes", json={"marche": "demo", "symbole": "DEMO-A", "condition": ">=", "prix": prix * 0.5})
    client.post("/api/alertes", json={"marche": "demo", "symbole": "DEMO-A", "condition": ">=", "prix": prix * 2})
    declenchees = client.post("/api/alertes/verifier").json()
    assert len(declenchees) == 1
    assert client.post("/api/alertes/verifier").json() == []  # une seule fois
    alerte_id = client.get("/api/alertes").json()[0]["id"]
    client.delete(f"/api/alertes/{alerte_id}")
    assert len(client.get("/api/alertes").json()) == 1


# --- mode réel : garde-fous ----------------------------------------------------

def test_reel_desactive_par_defaut(client):
    assert client.get("/api/etat").json()["reel_disponible"] is False
    r = client.post("/api/ordres", json={"mode": "reel", "marche": "crypto", "symbole": "BTC/USDT",
                                         "sens": "achat", "quantite": 0.001, "confirmation": "CONFIRMER"})
    assert r.status_code == 400
    assert "désactivé" in r.json()["detail"]


def test_reel_exige_le_mot_de_confirmation(config):
    config = dataclasses.replace(config, reel_active=True, ccxt_cle="k", ccxt_secret="s")
    client = TestClient(creer_app(config))
    base = {"mode": "reel", "marche": "crypto", "symbole": "BTC/USDT", "sens": "achat", "quantite": 0.001}
    r = client.post("/api/ordres", json={**base, "confirmation": "oui"})
    assert r.status_code == 400 and "CONFIRMER" in r.json()["detail"]
    r = client.post("/api/ordres", json={**base, "marche": "actions", "symbole": "AAPL", "confirmation": "CONFIRMER"})
    assert r.status_code == 400 and "courtier" in r.json()["detail"]
    assert client.get("/api/ordres").json() == []


# --- IA locale -------------------------------------------------------------------

def test_analyse_ia_avec_ollama_simule():
    import httpx

    from app import analyse_ia

    appels = []

    def repondre(requete: httpx.Request):
        appels.append(requete.url.path)
        if requete.url.path == "/api/tags":
            return httpx.Response(200, json={"models": [{"name": "llama3:8b"}, {"name": "qwen3:4b"}]})
        corps = requete.read().decode()
        assert "rsi14" in corps and "DEMO-A" in corps
        return httpx.Response(200, json={"message": {"content": "<think>brouillon</think>Tendance haussière."}})

    bougies = sources.demo.bougies("DEMO-A", "1d")
    r = analyse_ia.analyser("demo", "DEMO-A", "1d", bougies, "http://ollama", transport=httpx.MockTransport(repondre))
    assert r["modele"] == "qwen3:4b"
    assert r["analyse"] == "Tendance haussière."
    assert appels == ["/api/tags", "/api/chat"]


def test_analyse_ia_ollama_absent(client):
    r = client.post("/api/analyse", json={"marche": "demo", "symbole": "DEMO-A", "unite": "1d"})
    # Ollama ne tourne pas dans l'environnement de test : erreur explicite, pas de plantage.
    assert r.status_code == 503
    assert "Ollama" in r.json()["detail"]
