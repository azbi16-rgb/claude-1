import pytest

from app.courtiers.papier import CourtierPapier, ErreurOrdre
from app.stockage import Stockage


@pytest.fixture
def courtier(tmp_path):
    return CourtierPapier(Stockage(tmp_path / "t.db", 10_000), frais_pct=0, levier_max=1)


def position(c, symbole="X"):
    return next((p for p in c.stockage.positions() if p["symbole"] == symbole), None)


def test_achat_puis_vente_totale(courtier):
    courtier.passer_ordre("demo", "X", "achat", 10, 100)
    assert courtier.stockage.compte()["especes"] == 9_000
    r = courtier.passer_ordre("demo", "X", "vente", 10, 110)
    assert r["pnl_realise"] == 100
    assert position(courtier) is None
    assert courtier.stockage.compte()["especes"] == 10_100
    assert courtier.stockage.pnl_realise_total() == 100


def test_prix_moyen_pondere(courtier):
    courtier.passer_ordre("demo", "X", "achat", 10, 100)
    courtier.passer_ordre("demo", "X", "achat", 30, 120)
    p = position(courtier)
    assert p["quantite"] == 40
    assert p["prix_moyen"] == pytest.approx(115)


def test_vente_partielle_garde_le_prix_moyen(courtier):
    courtier.passer_ordre("demo", "X", "achat", 10, 100)
    r = courtier.passer_ordre("demo", "X", "vente", 4, 90)
    assert r["pnl_realise"] == -40
    p = position(courtier)
    assert p["quantite"] == 6 and p["prix_moyen"] == 100


def test_vente_a_decouvert_et_rachat(courtier):
    courtier.passer_ordre("demo", "X", "vente", 10, 100)
    assert position(courtier)["quantite"] == -10
    r = courtier.passer_ordre("demo", "X", "achat", 10, 80)
    assert r["pnl_realise"] == 200
    assert courtier.stockage.compte()["especes"] == 10_200


def test_retournement_de_position(courtier):
    courtier.passer_ordre("demo", "X", "achat", 10, 100, stop=90)
    r = courtier.passer_ordre("demo", "X", "vente", 15, 110)
    assert r["pnl_realise"] == 100
    p = position(courtier)
    assert p["quantite"] == -5 and p["prix_moyen"] == 110
    assert p["stop"] is None  # l'ancien stop d'achat n'a plus de sens


def test_stop_conserve_si_non_modifie(courtier):
    courtier.passer_ordre("demo", "X", "achat", 5, 100, stop=95, objectif=120)
    courtier.passer_ordre("demo", "X", "achat", 5, 100)
    p = position(courtier)
    assert (p["stop"], p["objectif"]) == (95, 120)


def test_frais_deduits(tmp_path):
    c = CourtierPapier(Stockage(tmp_path / "f.db", 10_000), frais_pct=0.1)
    r = c.passer_ordre("demo", "X", "achat", 10, 100)
    assert r["frais"] == 1
    assert c.stockage.compte()["especes"] == pytest.approx(8_999)
    assert c.stockage.pnl_realise_total() == pytest.approx(-1)


def test_levier_refuse(courtier):
    with pytest.raises(ErreurOrdre, match="exposition"):
        courtier.passer_ordre("demo", "X", "achat", 101, 100)
    assert courtier.stockage.ordres() == []


def test_reduire_une_position_toujours_autorise(courtier):
    courtier.passer_ordre("demo", "X", "achat", 100, 100)
    # Le cours chute : le compte vaut moins, mais on doit pouvoir sortir.
    courtier.passer_ordre("demo", "X", "vente", 100, 60, valoriser=lambda m, s: 60)
    assert position(courtier) is None


@pytest.mark.parametrize("sens, quantite, prix", [("long", 1, 100), ("achat", 0, 100), ("achat", 1, 0)])
def test_ordres_invalides(courtier, sens, quantite, prix):
    with pytest.raises(ErreurOrdre):
        courtier.passer_ordre("demo", "X", sens, quantite, prix)


def test_journal(courtier):
    courtier.passer_ordre("demo", "x", "achat", 1, 100, note="cassure de résistance")
    (ordre,) = courtier.stockage.ordres()
    assert ordre["symbole"] == "X"
    assert ordre["mode"] == "papier"
    assert ordre["note"] == "cassure de résistance"
