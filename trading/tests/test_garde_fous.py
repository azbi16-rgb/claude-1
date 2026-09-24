"""Garde-fous structurels : le logiciel reste un outil manuel, jamais un robot.

Ces tests lisent le code source. Ils échouent si quelqu'un ajoute un
déclenchement d'ordre ailleurs que dans la route qui reçoit le clic de
l'utilisateur, ou une tâche de fond capable d'agir seule.
"""

import re
from pathlib import Path

APP = Path(__file__).resolve().parent.parent / "app"
SOURCES_PY = sorted(APP.rglob("*.py"))
SOURCES_JS = sorted(APP.rglob("*.js"))


def _lire(chemin: Path) -> str:
    return chemin.read_text(encoding="utf-8")


def test_ordres_uniquement_depuis_la_route_utilisateur():
    appels = {}
    for f in SOURCES_PY:
        n = len(re.findall(r"\.passer_ordre\(", _lire(f)))
        if n:
            appels[f.relative_to(APP).as_posix()] = n
    # Un appel pour le papier, un pour le réel, tous deux dans POST /api/ordres.
    assert appels == {"main.py": 2}

    main = _lire(APP / "main.py")
    route = main[main.index('@app.post("/api/ordres")'):]
    route = route[:route.index("@app.", 1)]
    assert route.count(".passer_ordre(") == 2


def test_aucune_tache_de_fond_cote_serveur():
    interdits = ["BackgroundTasks", "create_task", "threading.Thread", "threading.Timer",
                 "import sched", "apscheduler", "while True", "on_event(\"startup\")", "lifespan"]
    for f in SOURCES_PY:
        texte = _lire(f)
        for motif in interdits:
            assert motif not in texte, f"{motif} trouvé dans {f.name}"


def test_interface_n_envoie_d_ordre_qu_apres_confirmation():
    js = _lire(APP / "static" / "app.js")
    envois = [m.start() for m in re.finditer(r'api\("/api/ordres", \{ method: "POST"', js)]
    assert len(envois) == 1, "un seul point d'envoi d'ordre attendu dans l'interface"
    # Cet envoi se trouve dans le gestionnaire de fermeture de la boîte de confirmation,
    # après la vérification du bouton « valider ».
    avant = js[:envois[0]]
    assert avant.rfind('addEventListener("close"') > avant.rfind("function ")
    assert avant.rfind('returnValue !== "valider"') > avant.rfind('addEventListener("close"')


def test_minuteries_de_l_interface_ne_font_que_rafraichir():
    js = _lire(APP / "static" / "app.js")
    minuteries = re.findall(r"setInterval\(([^,]+),", js)
    assert minuteries, "rafraîchissement attendu"
    autorises = {"() => chargerGraphique(false)", "chargerCompte", "verifierAlertes"}
    assert set(m.strip() for m in minuteries) <= autorises


def test_serveur_local_uniquement():
    lanceur = (APP.parent / "lancer.ps1").read_text(encoding="utf-8")
    assert "--host 127.0.0.1" in lanceur
    assert "0.0.0.0" not in lanceur
