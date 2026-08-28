"""Mise en forme des resultats : rapport texte, export CSV et JSON.

Le rapport est ecrit pour etre lu par quelqu'un qui va risquer de l'argent
dessus. Il affiche donc les chiffres qui derangent - taux d'equilibre,
barres ambigues, taux de remplissage - avec le meme relief que le rendement.
"""

from __future__ import annotations

import json
from dataclasses import asdict
from pathlib import Path

import numpy as np

from .data import RapportDonnees
from .engine import ResultatBacktest
from .metrics import Statistiques
from .robustness import RapportRobustesse

LARGEUR = 78


def _titre(texte: str) -> str:
    return f"\n{'=' * LARGEUR}\n{texte.upper()}\n{'=' * LARGEUR}"


def _section(texte: str) -> str:
    return f"\n{texte}\n{'-' * LARGEUR}"


def _ligne(libelle: str, valeur: str, largeur: int = 34) -> str:
    return f"  {libelle:<{largeur}} {valeur}"


def _nombre(valeur: float, decimales: int = 2) -> str:
    return f"{valeur:,.{decimales}f}".replace(",", " ")


def verdict(stats: Statistiques, robustesse: RapportRobustesse | None) -> list[str]:
    """Conclusion argumentee, favorable ou non.

    Chaque critere est un couperet : il ne s'agit pas de noter le modele mais
    de dire s'il est exploitable en l'etat.
    """
    lignes: list[str] = []
    verrous: list[str] = []

    if stats.nb_trades < 100:
        verrous.append(
            f"Effectif insuffisant : {stats.nb_trades} trades. En dessous de 100, "
            "l'intervalle de confiance est trop large pour conclure."
        )
    if stats.esperance_r <= 0:
        verrous.append(
            f"Esperance negative : {stats.esperance_r:+.4f} R par trade. "
            "Le modele perd de l'argent une fois les frais payes."
        )
    if stats.marge_sur_equilibre <= 0:
        verrous.append(
            f"Taux de reussite ({stats.taux_reussite:.2f} %) sous le seuil "
            f"d'equilibre ({stats.taux_equilibre:.2f} %)."
        )
    if stats.p_value > 0.05:
        verrous.append(
            f"Resultat non significatif : p = {stats.p_value:.4f}. Une telle "
            "serie peut sortir du hasard plus d'une fois sur vingt."
        )
    if stats.taux_reussite_ic[0] < stats.taux_equilibre:
        verrous.append(
            f"La borne basse de l'intervalle de confiance "
            f"({stats.taux_reussite_ic[0]:.2f} %) passe sous le seuil d'equilibre : "
            "la rentabilite n'est pas acquise."
        )
    if stats.part_ambigue_pct > 25:
        verrous.append(
            f"{stats.part_ambigue_pct:.1f} % des sorties viennent de barres ou stop "
            "et objectif etaient tous deux atteignables. Sans donnees a la minute, "
            "ce resultat depend surtout d'une convention."
        )
    if robustesse and robustesse.temoin:
        temoin = robustesse.temoin
        if temoin.taux_reussite_modele <= temoin.taux_reussite_p95:
            verrous.append(
                f"Le temoin aleatoire atteint {temoin.taux_reussite_p95:.2f} % au 95e "
                f"centile contre {temoin.taux_reussite_modele:.2f} % pour le modele : "
                "la lecture SMC n'apporte pas d'avantage mesurable."
            )
    if robustesse and robustesse.segments:
        perdants = sum(1 for s in robustesse.segments if s.esperance_r <= 0)
        if perdants > len(robustesse.segments) / 2:
            verrous.append(
                f"{perdants} segments sur {len(robustesse.segments)} sont perdants : "
                "l'avantage n'est pas stable dans le temps."
            )

    if verrous:
        lignes.append("  MODELE NON EXPLOITABLE EN L'ETAT")
        lignes.append("")
        for verrou in verrous:
            lignes.append(f"  - {verrou}")
    else:
        lignes.append("  LES CRITERES STATISTIQUES SONT FRANCHIS")
        lignes.append("")
        lignes.append(
            f"  Esperance {stats.esperance_r:+.4f} R sur {stats.nb_trades} trades, "
            f"p = {stats.p_value:.4f},"
        )
        lignes.append(
            f"  marge de {stats.marge_sur_equilibre:+.2f} points au-dessus du seuil "
            "d'equilibre."
        )
        lignes.append("")
        lignes.append(
            "  Cela reste un resultat historique. Rien ne garantit qu'il se "
            "reproduise :"
        )
        lignes.append(
            "  a verifier en avant sur donnees non utilisees, puis en compte de "
            "demonstration."
        )
    return lignes


def rapport_texte(
    resultat: ResultatBacktest,
    stats: Statistiques,
    donnees: RapportDonnees | None = None,
    robustesse: RapportRobustesse | None = None,
) -> str:
    """Compose le rapport complet."""
    config = resultat.config
    lignes: list[str] = []

    lignes.append(_titre(f"backtest smc pur - {config.instrument.symbole} - M5 - ratio 1:1"))

    if donnees is not None:
        lignes.append(_section("Donnees"))
        for ligne in donnees.resume().splitlines():
            lignes.append(f"  {ligne}")

    # --- Parametres --------------------------------------------------------
    smc = config.smc
    lignes.append(_section("Modele teste"))
    lignes.append(_ligne("Sequence", "balayage -> CHoCH -> zone -> limite"))
    lignes.append(_ligne("Fractales (gauche/droite)", f"{smc.fractal_gauche} / {smc.fractal_droite}"))
    lignes.append(_ligne("Cassure validee par", "cloture" if smc.cassure_sur_cloture else "meche"))
    lignes.append(_ligne("Delai balayage -> CHoCH", f"{smc.max_barres_sweep_choch} barres"))
    lignes.append(_ligne("Duree de vie de l'ordre", f"{smc.max_barres_zone_active} barres"))
    lignes.append(_ligne("Zone d'entree", f"{smc.type_zone} ({smc.mode_entree})"))
    lignes.append(_ligne("Stop", f"extreme du balayage +/- {smc.buffer_sl}"))
    lignes.append(_ligne("Bornes de stop", f"{smc.sl_min} a {smc.sl_max}"))
    lignes.append(_ligne("Ratio vise", f"{smc.ratio_rr}:1"))
    lignes.append(_ligne("Filtre H1", "actif" if smc.filtre_htf else "inactif"))
    lignes.append(_ligne("Filtre prime/decote", "actif" if smc.filtre_premium_discount else "inactif"))
    lignes.append(_ligne("Sessions", str(config.sessions.plages) if config.sessions.actif else "toutes"))

    couts = config.couts
    lignes.append(_section("Frictions appliquees"))
    lignes.append(_ligne("Spread", f"{couts.spread} (donnees utilisees si presentes)"))
    lignes.append(_ligne("Commission aller-retour", f"{couts.commission_par_lot_ar} / lot"))
    lignes.append(_ligne("Slippage sur stop", str(couts.slippage_stop)))
    lignes.append(_ligne("Portage nuit (long/court)", f"{couts.swap_long_par_lot} / {couts.swap_short_par_lot}"))
    lignes.append(_ligne("Barres ambigues", f"resolution {config.politique_ambigu}"))
    lignes.append(_ligne("Risque par trade", f"{config.risque.risque_par_trade_pct} % ({config.risque.mode_taille})"))

    # --- Flux d'ordres -----------------------------------------------------
    lignes.append(_section("Flux d'ordres"))
    lignes.append(_ligne("Setups generes", str(resultat.nb_ordres_generes)))
    lignes.append(_ligne("Ordres remplis", f"{resultat.nb_ordres_remplis} ({resultat.taux_remplissage:.1f} %)"))
    lignes.append(_ligne("Ordres expires sans remplissage", str(resultat.nb_ordres_expires)))
    lignes.append(_ligne("Annules faute de taille minimale", str(resultat.nb_ordres_annules_taille)))
    if resultat.rejets:
        lignes.append("")
        lignes.append("  Setups ecartes avant l'ordre :")
        for motif, nombre in resultat.rejets.items():
            lignes.append(f"    {motif:<44} {nombre}")

    if stats.nb_trades == 0:
        lignes.append(_section("Resultat"))
        lignes.append("  Aucun trade. Le modele n'a rien trouve a faire sur cette periode.")
        return "\n".join(lignes)

    # --- Performance -------------------------------------------------------
    lignes.append(_section("Performance"))
    lignes.append(_ligne("Trades", str(stats.nb_trades)))
    lignes.append(_ligne("Gagnants / perdants", f"{stats.nb_gagnants} / {stats.nb_perdants}"))
    lignes.append(_ligne("Capital initial", _nombre(stats.capital_initial)))
    lignes.append(_ligne("Capital final", _nombre(stats.capital_final)))
    lignes.append(_ligne("Rendement", f"{stats.rendement_pct:+.2f} %"))
    lignes.append(_ligne("Resultat net", _nombre(stats.pnl_net)))
    lignes.append(_ligne("  dont commissions", _nombre(-stats.total_commissions)))
    lignes.append(_ligne("  dont portage", _nombre(stats.total_swaps)))
    lignes.append(_ligne("Somme des R", f"{np.sum([t.r_multiple for t in resultat.trades]):+.2f} R"))

    lignes.append(_section("Le chiffre qui decide"))
    lignes.append(_ligne("Taux de reussite", f"{stats.taux_reussite:.2f} %"))
    lignes.append(
        _ligne(
            "  intervalle de confiance 95 %",
            f"[{stats.taux_reussite_ic[0]:.2f} % ; {stats.taux_reussite_ic[1]:.2f} %]",
        )
    )
    lignes.append(_ligne("Taux d'equilibre (frais inclus)", f"{stats.taux_equilibre:.2f} %"))
    lignes.append(_ligne("Marge", f"{stats.marge_sur_equilibre:+.2f} points"))
    lignes.append(_ligne("p-value", f"{stats.p_value:.4f}"))
    lignes.append("")
    lignes.append(_ligne("Taux d'une entree sans information", f"{stats.taux_neutre:.2f} %"))
    lignes.append(_ligne("Apport de la lecture SMC", f"{stats.apport_lecture:+.2f} points"))
    lignes.append("")
    lignes.append(
        "  Un ratio 1:1 n'est pas un pari a pile ou face. Le spread eloigne"
    )
    lignes.append(
        "  l'objectif et rapproche le stop : avec une distance de stop de"
    )
    lignes.append(
        f"  {stats.risque_prix_moyen:.2f} et un spread moyen, une entree prise au hasard ne gagne"
    )
    lignes.append(
        f"  que {stats.taux_neutre:.2f} % du temps. Il en faut {stats.taux_equilibre:.2f} % pour ne rien perdre."
    )
    lignes.append(
        f"  Toute la valeur du modele tient donc dans ces "
        f"{stats.taux_equilibre - stats.taux_neutre:.2f} points a combler ;"
    )
    lignes.append(
        f"  il en apporte {stats.apport_lecture:+.2f}."
    )

    lignes.append(_section("Esperance et dispersion"))
    lignes.append(_ligne("Esperance par trade", f"{stats.esperance_r:+.4f} R  ({_nombre(stats.esperance_monetaire)})"))
    lignes.append(_ligne("Gain moyen", f"{stats.gain_moyen_r:+.4f} R"))
    lignes.append(_ligne("Perte moyenne", f"{stats.perte_moyenne_r:+.4f} R"))
    lignes.append(_ligne("Poids des frais", f"{stats.cout_moyen_en_r:.4f} R par trade"))
    lignes.append(_ligne("Facteur de profit", f"{stats.facteur_profit:.3f}"))
    lignes.append(_ligne("SQN / t-statistique", f"{stats.sqn:.3f}"))
    lignes.append(_ligne("Sharpe annualise", f"{stats.sharpe_annualise:.3f}"))
    lignes.append(_ligne("Sortino annualise", f"{stats.sortino_annualise:.3f}"))

    lignes.append(_section("Risque"))
    lignes.append(_ligne("Drawdown maximal", f"{stats.drawdown_max_pct:.2f} %  ({_nombre(stats.drawdown_max_monetaire)})"))
    lignes.append(_ligne("Drawdown maximal en R", f"{stats.drawdown_max_r:.2f} R"))
    lignes.append(_ligne("Duree du pire drawdown", f"{stats.duree_drawdown_max} trades"))
    lignes.append(_ligne("Plus longue serie de pertes", str(stats.plus_longue_serie_pertes)))
    lignes.append(_ligne("Plus longue serie de gains", str(stats.plus_longue_serie_gains)))
    if resultat.arret_anticipe:
        lignes.append(_ligne("Arret anticipe", resultat.arret_anticipe))

    lignes.append(_section("Execution"))
    lignes.append(_ligne("Duree moyenne d'un trade", f"{stats.duree_moyenne_barres:.1f} barres"))
    lignes.append(_ligne("Distance de stop moyenne", f"{stats.risque_prix_moyen:.2f}"))
    lignes.append(_ligne("MFE moyen", f"{stats.mfe_moyen_r:.3f} R"))
    lignes.append(_ligne("MAE moyen", f"{stats.mae_moyen_r:.3f} R"))
    lignes.append(_ligne("MAE moyen des gagnants", f"{stats.mae_moyen_gagnants_r:.3f} R"))
    lignes.append(
        _ligne("Sorties sur barre ambigue", f"{stats.nb_barres_ambigues} ({stats.part_ambigue_pct:.1f} %)")
    )
    lignes.append(_ligne("Raisons de sortie", str(stats.raisons_sortie)))

    # --- Repartitions ------------------------------------------------------
    lignes.append(_section("Repartitions"))
    lignes.append("  Par sens :")
    for sens, valeurs in stats.par_direction.items():
        if valeurs["nb"]:
            lignes.append(
                f"    {sens:<10} {valeurs['nb']:>5} trades   "
                f"{valeurs['reussite']:>6.2f} %   {valeurs['somme_r']:+8.2f} R"
            )
    lignes.append("")
    lignes.append("  Par heure d'entree (UTC) :")
    for heure, valeurs in stats.par_heure.items():
        if valeurs["nb"] >= 5:
            lignes.append(
                f"    {heure:02d}h        {valeurs['nb']:>5} trades   "
                f"{valeurs['reussite']:>6.2f} %   {valeurs['somme_r']:+8.2f} R"
            )
    lignes.append("")
    lignes.append("  Par type de zone :")
    for zone, valeurs in stats.par_zone.items():
        lignes.append(
            f"    {zone:<10} {valeurs['nb']:>5} trades   "
            f"{valeurs['reussite']:>6.2f} %   {valeurs['somme_r']:+8.2f} R"
        )

    # --- Robustesse --------------------------------------------------------
    if robustesse is not None:
        if robustesse.segments:
            lignes.append(_section("Stabilite dans le temps"))
            lignes.append(
                "    seg  periode                                trades  reussite   somme R"
            )
            for segment in robustesse.segments:
                debut = str(segment.debut)[:10]
                fin = str(segment.fin)[:10]
                lignes.append(
                    f"    {segment.numero:>3}  {debut} -> {fin}   "
                    f"{segment.nb_trades:>6}  {segment.taux_reussite:>7.2f} %  "
                    f"{segment.somme_r:+8.2f}"
                )

        if robustesse.monte_carlo is not None:
            mc = robustesse.monte_carlo
            lignes.append(_section("Monte-Carlo (ordre des trades reechantillonne)"))
            lignes.append(_ligne("Simulations", str(mc.nb_simulations)))
            lignes.append(
                _ligne("Resultat final", f"p05 {mc.r_final_p05:+.1f} R | median {mc.r_final_median:+.1f} R | p95 {mc.r_final_p95:+.1f} R")
            )
            lignes.append(_ligne("Drawdown median", f"{mc.drawdown_p50:.1f} R"))
            lignes.append(_ligne("Drawdown 95e centile", f"{mc.drawdown_p95:.1f} R"))
            lignes.append(_ligne("Drawdown 99e centile", f"{mc.drawdown_p99:.1f} R"))
            lignes.append(_ligne("Pire drawdown observe", f"{mc.pire_drawdown:.1f} R"))
            lignes.append(_ligne("Trajectoires perdantes", f"{100 * mc.proba_perte:.1f} %"))
            lignes.append(
                _ligne("Serie de pertes a prevoir", f"{mc.plus_longue_serie_pertes_p95} consecutives (95e centile)")
            )
            lignes.append("")
            lignes.append(
                f"  A {config.risque.risque_par_trade_pct} % par trade, un drawdown de "
                f"{mc.drawdown_p95:.1f} R represente environ "
                f"{mc.drawdown_p95 * config.risque.risque_par_trade_pct:.1f} % du capital."
            )

        if robustesse.temoin is not None:
            t = robustesse.temoin
            lignes.append(_section("Temoin : entrees tirees au sort"))
            lignes.append(_ligne("Tirages", str(t.nb_tirages)))
            lignes.append(_ligne("Reussite du hasard (moyenne)", f"{t.taux_reussite_moyen:.2f} %"))
            lignes.append(_ligne("Reussite du hasard (95e centile)", f"{t.taux_reussite_p95:.2f} %"))
            lignes.append(_ligne("Reussite du modele", f"{t.taux_reussite_modele:.2f} %"))
            lignes.append(_ligne("Esperance du hasard", f"{t.esperance_r_moyenne:+.4f} R"))
            lignes.append(_ligne("Esperance du modele", f"{t.esperance_r_modele:+.4f} R"))
            lignes.append("")
            lignes.append(f"  {t.verdict}")

    lignes.append(_titre("verdict"))
    lignes.extend(verdict(stats, robustesse))
    lignes.append("")
    return "\n".join(lignes)


def exporter_trades(resultat: ResultatBacktest, chemin: str | Path) -> Path:
    """Ecrit le journal des trades au format CSV."""
    import csv

    chemin = Path(chemin)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    colonnes = [
        "identifiant", "direction", "date_entree", "date_sortie", "index_entree",
        "index_sortie", "prix_entree", "prix_sortie", "stop", "objectif", "lots",
        "risque_prix", "risque_monetaire", "pnl_brut", "commission", "swap",
        "pnl_net", "r_multiple", "raison_sortie", "mfe_r", "mae_r",
        "barre_ambigue", "spread_entree", "duree_barres", "capital_apres",
        "index_sweep", "index_choch", "type_zone", "heure_entree",
    ]
    with chemin.open("w", newline="", encoding="utf-8") as fichier:
        redacteur = csv.writer(fichier)
        redacteur.writerow(colonnes)
        for trade in resultat.trades:
            donnees = asdict(trade)
            redacteur.writerow([donnees[c] for c in colonnes])
    return chemin


def exporter_json(
    stats: Statistiques, chemin: str | Path, robustesse: RapportRobustesse | None = None
) -> Path:
    """Ecrit les statistiques au format JSON, pour comparaison automatisee."""
    chemin = Path(chemin)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    charge = {"statistiques": asdict(stats)}
    if robustesse is not None:
        charge["robustesse"] = {
            "segments": [asdict(s) for s in robustesse.segments],
            "monte_carlo": asdict(robustesse.monte_carlo) if robustesse.monte_carlo else None,
            "temoin": asdict(robustesse.temoin) if robustesse.temoin else None,
        }

    def convertir(objet):
        if isinstance(objet, (np.integer,)):
            return int(objet)
        if isinstance(objet, (np.floating,)):
            return float(objet)
        if isinstance(objet, np.datetime64):
            return str(objet)
        if isinstance(objet, float) and (objet != objet or objet in (float("inf"), float("-inf"))):
            return None
        return str(objet)

    chemin.write_text(
        json.dumps(charge, indent=2, ensure_ascii=False, default=convertir),
        encoding="utf-8",
    )
    return chemin
