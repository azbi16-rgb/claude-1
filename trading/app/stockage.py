"""Persistance SQLite : compte papier, positions, journal des ordres, alertes, favoris.

Un seul fichier, créé au premier lancement. Une connexion par opération : le
serveur traite les requêtes dans plusieurs fils d'exécution.
"""

import sqlite3
import time
from contextlib import contextmanager
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS compte (
    id              INTEGER PRIMARY KEY CHECK (id = 1),
    capital_initial REAL NOT NULL,
    especes         REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS positions (
    marche      TEXT NOT NULL,
    symbole     TEXT NOT NULL,
    quantite    REAL NOT NULL,          -- négative pour une position vendeuse
    prix_moyen  REAL NOT NULL,
    stop        REAL,
    objectif    REAL,
    ouverte_le  INTEGER NOT NULL,
    PRIMARY KEY (marche, symbole)
);
CREATE TABLE IF NOT EXISTS ordres (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    horodatage  INTEGER NOT NULL,
    mode        TEXT NOT NULL,          -- 'papier' ou 'reel'
    marche      TEXT NOT NULL,
    symbole     TEXT NOT NULL,
    sens        TEXT NOT NULL,          -- 'achat' ou 'vente'
    quantite    REAL NOT NULL,
    prix        REAL NOT NULL,
    frais       REAL NOT NULL DEFAULT 0,
    pnl_realise REAL NOT NULL DEFAULT 0,
    stop        REAL,
    objectif    REAL,
    note        TEXT NOT NULL DEFAULT '',
    reference   TEXT NOT NULL DEFAULT ''  -- identifiant chez le courtier, en réel
);
CREATE TABLE IF NOT EXISTS alertes (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    marche         TEXT NOT NULL,
    symbole        TEXT NOT NULL,
    condition      TEXT NOT NULL CHECK (condition IN ('>=', '<=')),
    prix           REAL NOT NULL,
    note           TEXT NOT NULL DEFAULT '',
    creee_le       INTEGER NOT NULL,
    declenchee_le  INTEGER
);
CREATE TABLE IF NOT EXISTS favoris (
    marche   TEXT NOT NULL,
    symbole  TEXT NOT NULL,
    libelle  TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (marche, symbole)
);
"""


class Stockage:
    def __init__(self, chemin: Path, capital_initial: float):
        self.chemin = Path(chemin)
        self.chemin.parent.mkdir(parents=True, exist_ok=True)
        with self.connexion() as cx:
            cx.executescript(SCHEMA)
            cx.execute(
                "INSERT OR IGNORE INTO compte (id, capital_initial, especes) VALUES (1, ?, ?)",
                (capital_initial, capital_initial),
            )

    @contextmanager
    def connexion(self):
        cx = sqlite3.connect(self.chemin, timeout=10)
        cx.row_factory = sqlite3.Row
        try:
            with cx:  # transaction : validée si tout passe, annulée sinon
                yield cx
        finally:
            cx.close()

    # --- lecture ---------------------------------------------------------

    def compte(self) -> dict:
        with self.connexion() as cx:
            return dict(cx.execute("SELECT capital_initial, especes FROM compte WHERE id = 1").fetchone())

    def positions(self) -> list[dict]:
        with self.connexion() as cx:
            return [dict(r) for r in cx.execute("SELECT * FROM positions ORDER BY ouverte_le")]

    def ordres(self, limite: int = 500) -> list[dict]:
        with self.connexion() as cx:
            return [dict(r) for r in cx.execute(
                "SELECT * FROM ordres ORDER BY id DESC LIMIT ?", (limite,))]

    def pnl_realise_total(self, mode: str = "papier") -> float:
        with self.connexion() as cx:
            ligne = cx.execute(
                "SELECT COALESCE(SUM(pnl_realise), 0) - COALESCE(SUM(frais), 0) FROM ordres WHERE mode = ?",
                (mode,)).fetchone()
            return float(ligne[0])

    # --- journal ---------------------------------------------------------

    @staticmethod
    def journaliser(cx, **ordre) -> int:
        ordre.setdefault("horodatage", int(time.time()))
        colonnes = ", ".join(ordre)
        marques = ", ".join("?" for _ in ordre)
        cur = cx.execute(f"INSERT INTO ordres ({colonnes}) VALUES ({marques})", tuple(ordre.values()))
        return int(cur.lastrowid)

    # --- alertes ---------------------------------------------------------

    def alertes(self) -> list[dict]:
        with self.connexion() as cx:
            return [dict(r) for r in cx.execute("SELECT * FROM alertes ORDER BY id DESC")]

    def ajouter_alerte(self, marche: str, symbole: str, condition: str, prix: float, note: str = "") -> int:
        if condition not in (">=", "<="):
            raise ValueError("Condition attendue : « >= » ou « <= ».")
        if prix <= 0:
            raise ValueError("Le prix d'alerte doit être positif.")
        with self.connexion() as cx:
            cur = cx.execute(
                "INSERT INTO alertes (marche, symbole, condition, prix, note, creee_le) VALUES (?, ?, ?, ?, ?, ?)",
                (marche, symbole.upper(), condition, prix, note, int(time.time())))
            return int(cur.lastrowid)

    def retirer_alerte(self, identifiant: int) -> None:
        with self.connexion() as cx:
            cx.execute("DELETE FROM alertes WHERE id = ?", (identifiant,))

    def marquer_alerte(self, identifiant: int) -> None:
        with self.connexion() as cx:
            cx.execute("UPDATE alertes SET declenchee_le = ? WHERE id = ?", (int(time.time()), identifiant))

    # --- favoris ---------------------------------------------------------

    def favoris(self) -> list[dict]:
        with self.connexion() as cx:
            return [dict(r) for r in cx.execute("SELECT * FROM favoris ORDER BY marche, symbole")]

    def ajouter_favori(self, marche: str, symbole: str, libelle: str = "") -> None:
        with self.connexion() as cx:
            cx.execute("INSERT OR REPLACE INTO favoris VALUES (?, ?, ?)", (marche, symbole.upper(), libelle))

    def retirer_favori(self, marche: str, symbole: str) -> None:
        with self.connexion() as cx:
            cx.execute("DELETE FROM favoris WHERE marche = ? AND symbole = ?", (marche, symbole.upper()))
