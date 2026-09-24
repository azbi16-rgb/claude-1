import pytest

from app.risque import taille_position


def test_taille_a_l_achat():
    # 10 000 de capital, 1 % de risque = 100 ; stop à 2 du cours → 50 unités.
    r = taille_position(10_000, 1, entree=100, stop=98, objectif=106)
    assert r["quantite"] == 50
    assert r["risque_montant"] == 100
    assert r["valeur_position"] == 5_000
    assert r["levier"] == 0.5
    assert r["ratio_rendement_risque"] == 3
    assert r["gain_potentiel"] == 300


def test_taille_a_la_vente():
    r = taille_position(10_000, 2, entree=50, stop=55, sens="vente", objectif=40)
    assert r["quantite"] == 40
    assert r["ratio_rendement_risque"] == 2


def test_arrondi_vers_le_bas_au_pas():
    r = taille_position(10_000, 1, entree=100, stop=97, pas_quantite=1)
    assert r["quantite"] == 33  # 33,33 arrondi vers le bas
    assert r["risque_montant"] <= r["risque_max"]


def test_pas_decimal_crypto():
    r = taille_position(1_000, 1, entree=60_000, stop=59_000, pas_quantite=0.0001)
    assert r["quantite"] == pytest.approx(0.0100)


def test_taille_de_contrat():
    r = taille_position(10_000, 1, entree=2000, stop=1990, taille_contrat=100)
    assert r["quantite"] == pytest.approx(0.1)


@pytest.mark.parametrize("args, message", [
    (dict(entree=100, stop=101), "sous le prix"),
    (dict(entree=100, stop=99, sens="vente"), "au-dessus"),
    (dict(entree=100, stop=99, objectif=95), "objectif"),
    (dict(entree=100, stop=100), "sous le prix"),
])
def test_incoherences_refusees(args, message):
    with pytest.raises(ValueError, match=message):
        taille_position(10_000, 1, **args)


def test_parametres_invalides():
    with pytest.raises(ValueError):
        taille_position(0, 1, entree=100, stop=90)
    with pytest.raises(ValueError):
        taille_position(1000, 0, entree=100, stop=90)
    with pytest.raises(ValueError):
        taille_position(1000, 1, entree=100, stop=90, sens="long")
