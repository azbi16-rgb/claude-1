"""Interface en ligne de commande.

    python -m smc.cli backtest --donnees XAUUSD_M5.csv
    python -m smc.cli backtest --donnees XAUUSD_M5.csv --m1 XAUUSD_M1.csv --intrabar
    python -m smc.cli balayage --donnees XAUUSD_M5.csv --parametre buffer_sl
    python -m smc.cli verifier --donnees XAUUSD_M5.csv
"""

from __future__ import annotations

import argparse
import sys
from dataclasses import replace
from pathlib import Path

from .config import ConfigBacktest, Couts, Instrument, ParamsSMC, Risque, Sessions
from .data import charger_ohlcv, vers_serie
from .engine import lancer_backtest
from .metrics import calculer_statistiques
from .report import exporter_json, exporter_trades, rapport_texte
from .robustness import analyser_robustesse, balayer_parametre


def construire_config(args: argparse.Namespace) -> ConfigBacktest:
    """Assemble la configuration a partir des options de la ligne de commande."""
    instrument = Instrument(symbole=args.symbole)
    couts = Couts(
        spread=args.spread,
        commission_par_lot_ar=args.commission,
        slippage_stop=args.slippage,
        swap_long_par_lot=args.swap_long,
        swap_short_par_lot=args.swap_court,
    )
    risque = Risque(
        capital_initial=args.capital,
        risque_par_trade_pct=args.risque,
        mode_taille=args.mode_taille,
    )
    sessions = Sessions(actif=not args.toutes_sessions)
    smc = ParamsSMC(
        fractal_gauche=args.fractale,
        fractal_droite=args.fractale,
        max_barres_sweep_choch=args.delai_choch,
        max_barres_zone_active=args.duree_ordre,
        type_zone=args.zone,
        mode_entree=args.entree,
        buffer_sl=args.buffer,
        sl_min=args.sl_min,
        sl_max=args.sl_max,
        ratio_rr=args.rr,
        filtre_htf=not args.sans_htf,
        filtre_premium_discount=not args.sans_prime_decote,
    )
    return ConfigBacktest(
        instrument=instrument,
        couts=couts,
        risque=risque,
        sessions=sessions,
        smc=smc,
        politique_ambigu="intrabar" if args.intrabar else args.ambigu,
    )


def charger(args: argparse.Namespace):
    """Charge la serie principale et, si fournie, la serie a la minute."""
    df, rapport = charger_ohlcv(
        args.donnees, pas_minutes=args.pas, debut=args.debut, fin=args.fin
    )
    serie = vers_serie(df, pas_minutes=rapport.pas_minutes)

    serie_m1 = None
    if args.m1:
        df_m1, _ = charger_ohlcv(args.m1, pas_minutes=1, debut=args.debut, fin=args.fin)
        serie_m1 = vers_serie(df_m1, pas_minutes=1)
    return serie, serie_m1, rapport


def commande_backtest(args: argparse.Namespace) -> int:
    serie, serie_m1, rapport_donnees = charger(args)
    config = construire_config(args)

    if config.politique_ambigu == "intrabar" and serie_m1 is None:
        print(
            "Attention : resolution intrabar demandee sans donnees M1. "
            "Bascule en mode pessimiste.",
            file=sys.stderr,
        )
        config = config.avec(politique_ambigu="pessimiste")

    resultat = lancer_backtest(serie, config, serie_m1=serie_m1)
    stats = calculer_statistiques(resultat)

    robustesse = None
    if not args.rapide:
        robustesse = analyser_robustesse(
            serie,
            config,
            resultat,
            stats,
            nb_segments=args.segments,
            nb_simulations=args.simulations,
            nb_tirages_temoin=args.tirages,
            serie_m1=serie_m1,
        )

    texte = rapport_texte(resultat, stats, rapport_donnees, robustesse)
    print(texte)

    if args.sortie:
        dossier = Path(args.sortie)
        dossier.mkdir(parents=True, exist_ok=True)
        (dossier / "rapport.txt").write_text(texte, encoding="utf-8")
        exporter_trades(resultat, dossier / "trades.csv")
        exporter_json(stats, dossier / "statistiques.json", robustesse)
        print(f"\nFichiers ecrits dans {dossier.resolve()}")

    # Code de retour exploitable par un script : 0 si le modele est
    # statistiquement exploitable, 1 sinon.
    exploitable = (
        stats.nb_trades >= 100
        and stats.esperance_r > 0
        and stats.p_value <= 0.05
        and stats.taux_reussite_ic[0] > stats.taux_equilibre
    )
    return 0 if exploitable else 1


def commande_balayage(args: argparse.Namespace) -> int:
    serie, serie_m1, _ = charger(args)
    config = construire_config(args)

    valeurs = [float(v) if "." in v else int(v) for v in args.valeurs.split(",")]
    resultats = balayer_parametre(serie, config, args.parametre, valeurs, serie_m1)

    print(f"\nSensibilite au parametre : {args.parametre}")
    print("-" * 72)
    print(f"{'valeur':>12} {'trades':>8} {'reussite':>10} {'esperance':>12} {'somme R':>10}")
    for valeur, nb, taux, esperance, somme in resultats:
        print(f"{valeur:>12} {nb:>8} {taux:>9.2f} % {esperance:>+11.4f} R {somme:>+9.2f}")
    print(
        "\nUn modele solide se degrade progressivement. Un pic isole entoure de "
        "valeurs mediocres\nindique un reglage taille sur le passe."
    )
    return 0


def commande_verifier(args: argparse.Namespace) -> int:
    _, rapport = charger_ohlcv(args.donnees, pas_minutes=args.pas, debut=args.debut, fin=args.fin)
    print(rapport.resume())
    if rapport.couverture_pct < 95:
        print(
            "\nAttention : plus de 5 % des barres manquent. Les resultats d'un "
            "backtest sur ces donnees seront optimistes.",
            file=sys.stderr,
        )
        return 1
    return 0


def construire_parseur() -> argparse.ArgumentParser:
    parseur = argparse.ArgumentParser(
        prog="smc",
        description="Backtest d'un modele Smart Money Concepts pur, ratio 1:1, en M5.",
    )
    sous = parseur.add_subparsers(dest="commande", required=True)

    def options_communes(p: argparse.ArgumentParser) -> None:
        p.add_argument("--donnees", required=True, help="CSV OHLCV du timeframe de travail")
        p.add_argument("--m1", help="CSV OHLCV a la minute, pour trancher les barres ambigues")
        p.add_argument("--pas", type=int, default=None, help="pas en minutes (detecte sinon)")
        p.add_argument("--debut", default=None, help="date de debut, format ISO")
        p.add_argument("--fin", default=None, help="date de fin, format ISO")
        p.add_argument("--symbole", default="XAUUSD")
        p.add_argument("--capital", type=float, default=10_000.0)
        p.add_argument("--risque", type=float, default=0.5, help="risque par trade, en %%")
        p.add_argument(
            "--mode-taille",
            default="pourcentage_compose",
            choices=("pourcentage_compose", "pourcentage_fixe", "lots_fixes"),
        )
        p.add_argument("--spread", type=float, default=0.25)
        p.add_argument("--commission", type=float, default=7.0, help="par lot, aller-retour")
        p.add_argument("--slippage", type=float, default=0.10)
        p.add_argument("--swap-long", type=float, default=-6.0)
        p.add_argument("--swap-court", type=float, default=2.0)
        p.add_argument("--fractale", type=int, default=2)
        p.add_argument("--delai-choch", type=int, default=12)
        p.add_argument("--duree-ordre", type=int, default=24)
        p.add_argument("--zone", default="ob+fvg", choices=("ob", "fvg", "ob+fvg"))
        p.add_argument("--entree", default="bord", choices=("bord", "50", "extreme"))
        p.add_argument("--buffer", type=float, default=0.20)
        p.add_argument("--sl-min", type=float, default=1.0)
        p.add_argument("--sl-max", type=float, default=8.0)
        p.add_argument("--rr", type=float, default=1.0)
        p.add_argument("--sans-htf", action="store_true", help="desactive le filtre H1")
        p.add_argument("--sans-prime-decote", action="store_true")
        p.add_argument("--toutes-sessions", action="store_true")
        p.add_argument(
            "--ambigu",
            default="pessimiste",
            choices=("pessimiste", "optimiste", "intrabar"),
            help="resolution des barres ou stop et objectif sont tous deux atteignables",
        )
        p.add_argument("--intrabar", action="store_true", help="raccourci pour --ambigu intrabar")

    p_backtest = sous.add_parser("backtest", help="lance une simulation complete")
    options_communes(p_backtest)
    p_backtest.add_argument("--sortie", help="dossier ou ecrire rapport, trades et statistiques")
    p_backtest.add_argument("--rapide", action="store_true", help="saute les controles de robustesse")
    p_backtest.add_argument("--segments", type=int, default=6)
    p_backtest.add_argument("--simulations", type=int, default=5000)
    p_backtest.add_argument("--tirages", type=int, default=40)
    p_backtest.set_defaults(fonction=commande_backtest)

    p_balayage = sous.add_parser("balayage", help="teste la sensibilite a un parametre")
    options_communes(p_balayage)
    p_balayage.add_argument("--parametre", required=True, help="nom du champ de ParamsSMC")
    p_balayage.add_argument("--valeurs", required=True, help="liste separee par des virgules")
    p_balayage.set_defaults(fonction=commande_balayage)

    p_verifier = sous.add_parser("verifier", help="controle la qualite d'un fichier de donnees")
    p_verifier.add_argument("--donnees", required=True)
    p_verifier.add_argument("--pas", type=int, default=None)
    p_verifier.add_argument("--debut", default=None)
    p_verifier.add_argument("--fin", default=None)
    p_verifier.set_defaults(fonction=commande_verifier)

    return parseur


def main(argv: list[str] | None = None) -> int:
    parseur = construire_parseur()
    args = parseur.parse_args(argv)
    return args.fonction(args)


if __name__ == "__main__":
    raise SystemExit(main())
