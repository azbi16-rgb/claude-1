#!/usr/bin/env python3
"""Banc de validation de la detection Wyckoff (v1.02 vs v1.03).

Il n'existe pas de compilateur MQL5 dans ce conteneur, et surtout : un code
qui compile ne prouve pas qu'un detecteur detecte la bonne chose. Ce banc
porte la logique des deux versions en Python et la confronte a des marches
de reference dont on connait la reponse :

  - une tendance pure          -> doit donner MARKUP, sans evenement de range
  - un range avec un vrai spring -> doit donner RANGE + spring + test
  - le meme range sans spring    -> ne doit PAS donner de spring
  - une marche aleatoire         -> ne doit rien donner du tout

Ce sont les chiffres produits ici qui justifient les seuils du fichier
MTF_Wyckoff_Exporter_v1.03.mq5 (notamment l'ecart de score entre un spring
teste et un spring non teste).

Usage :  python3 indicateurs/validation/valider-detection.py
Sortie :  code 0 si toutes les assertions passent, 1 sinon.
"""
import math
import random
import sys

# --- parametres, alignes sur les inputs du .mq5 -----------------------------
RANGE_W, EVENT_LB, ATR_P = 60, 40, 14
OUTLIER_PCT = 0.05
MAX_RANGE_ATR, MIN_TOUCHES, TOUCH_TOL, TREND_Z = 12.0, 2, 0.15, 1.50
EVENT_VOL, SPRING_MINPEN, SPRING_MAXPEN = 0.8, 0.25, 1.0
TEST_TOL, TEST_VOL, BREAK_VOL = 0.5, 0.8, 1.2
RANGE_ATR_MULT_V102 = 3.0          # le seul critere de range de la v1.02

N_BARS, N_CAS = 200, 200


# --- primitives communes ---------------------------------------------------
def atr(r, total, period):
    period = min(period, total - 2)
    return sum(max(r[i]['h'] - r[i]['l'],
                   abs(r[i]['h'] - r[i + 1]['c']),
                   abs(r[i]['l'] - r[i + 1]['c']))
               for i in range(1, period + 1)) / period


def avg_vol(r, total, period=20):
    n = min(total - 1, period)
    raw = sum(r[i]['v'] for i in range(1, n + 1)) / n
    kept = [r[i]['v'] for i in range(1, n + 1) if r[i]['v'] >= raw * 0.2]
    return (sum(kept) / len(kept) if len(kept) >= 3 else raw)


def realized_sigma(r, W):
    d = [r[i]['c'] - r[i + 1]['c'] for i in range(1, W + 1)]
    return math.sqrt(sum(x * x for x in d) / len(d))


def touches(r, W, level, tol, use_high):
    n, last = 0, -100
    for i in range(1, W + 1):
        v = r[i]['h'] if use_high else r[i]['l']
        near = (level - v) <= tol if use_high else (v - level) <= tol
        if near:
            if i - last > 2:
                n += 1
            last = i
    return n


# --- v1.02 : range deduit de l'absence de mouvement, reference asymetrique --
def analyse_v102(r):
    total = len(r)
    a, vA = atr(r, total, ATR_P), avg_vol(r, total)
    W = min(total - 2, RANGE_W)
    net = r[1]['c'] - r[W]['c']
    is_range = abs(net) <= RANGE_ATR_MULT_V102 * a
    state = 'RANGE' if is_range else ('MARKUP' if net > 0 else 'MARKDOWN')

    spring = ut = -1
    for i in range(1, min(W - 1, EVENT_LB) + 1):
        # reference = bougies PLUS ANCIENNES seulement : elle retrecit avec i
        ref_lo = min(r[j]['l'] for j in range(i + 1, W + 1))
        ref_hi = max(r[j]['h'] for j in range(i + 1, W + 1))
        if spring < 0 and r[i]['l'] < ref_lo and r[i]['c'] > ref_lo:
            spring = i
        if ut < 0 and r[i]['h'] > ref_hi and r[i]['c'] < ref_hi:
            ut = i
    return dict(state=state, spring=spring, ut=ut, test=-1)


# --- v1.03 : range valide, bornes robustes, spring distinctif + test --------
def analyse_v103(r):
    total = len(r)
    a, vA = atr(r, total, ATR_P), avg_vol(r, total)
    W = min(total - 2, RANGE_W)

    lows = sorted(r[i]['l'] for i in range(1, W + 1))
    highs = sorted((r[i]['h'] for i in range(1, W + 1)), reverse=True)
    k = min(max(1, int(W * OUTLIER_PCT)), W // 4)
    ice, creek = lows[k], highs[k]              # bornes ROBUSTES
    width = creek - ice

    net = r[1]['c'] - r[W]['c']
    sig = realized_sigma(r, W)
    z = net / (sig * math.sqrt(W)) if sig > 0 else 0.0
    tol = width * TOUCH_TOL
    t_hi, t_lo = touches(r, W, creek, tol, True), touches(r, W, ice, tol, False)
    # Pas de critere de deplacement net : il faisait doublon avec le z-test
    # tout en etant faux au sens de Wyckoff (un range parcouru de bas en haut
    # reste un range). L'absence de tendance, c'est |z| < TREND_Z, point.
    is_range = (0 < width <= MAX_RANGE_ATR * a
                and t_hi >= MIN_TOUCHES and t_lo >= MIN_TOUCHES
                and abs(z) < TREND_Z)
    state = ('RANGE' if is_range else
             'MARKUP' if z >= TREND_Z else
             'MARKDOWN' if z <= -TREND_Z else 'INDETERMINE')

    spring = ut = test = -1
    s_low = s_vol = 0.0
    if is_range:
        for i in range(1, min(W - 1, EVENT_LB) + 1):
            oth_lo = min(r[j]['l'] for j in range(1, W + 1) if j != i)
            oth_hi = max(r[j]['h'] for j in range(1, W + 1) if j != i)
            v = r[i]['v']
            if spring < 0:
                pen = ice - r[i]['l']
                if (r[i]['l'] < oth_lo
                        and SPRING_MINPEN * a <= pen <= SPRING_MAXPEN * a
                        and r[i]['c'] > ice and v >= vA * EVENT_VOL):
                    spring, s_low, s_vol = i, r[i]['l'], v
            if ut < 0:
                pen = r[i]['h'] - creek
                if (r[i]['h'] > oth_hi
                        and SPRING_MINPEN * a <= pen <= SPRING_MAXPEN * a
                        and r[i]['c'] < creek and v >= vA * EVENT_VOL):
                    ut = i
        if spring > 0 and ut > 0:           # exclusion mutuelle : le plus recent
            if spring < ut:
                ut = -1
            else:
                spring = -1
        if spring > 0:
            for j in range(1, spring):
                if (s_low <= r[j]['l'] <= s_low + TEST_TOL * a
                        and r[j]['c'] > ice and r[j]['v'] <= s_vol * TEST_VOL):
                    test = j
                    break
    # Sous-classification accumulation / distribution, puis RECONCILIATION.
    # Le mouvement anterieur n'est qu'un a priori : en Wyckoff ce sont les
    # evenements DANS le range qui tranchent. Un range qui suit une hausse
    # mais contient un spring est une RE-accumulation, pas une distribution.
    contexte = None
    if is_range:
        w_prev = min(total - 2, W * 2)
        prev_move = r[W]['c'] - r[w_prev]['c']
        prev_sigma = sig * math.sqrt(max(w_prev - W, 1))
        if prev_move < -prev_sigma:
            contexte = 'ACCUMULATION'
        elif prev_move > prev_sigma:
            contexte = 'DISTRIBUTION'
        else:
            contexte = 'NEUTRE'
        if spring > 0 and ut < 0 and contexte != 'ACCUMULATION':
            contexte = 'ACCUMULATION'          # reconciliation
        elif ut > 0 and spring < 0 and contexte != 'DISTRIBUTION':
            contexte = 'DISTRIBUTION'
    return dict(state=state, spring=spring, ut=ut, test=test, z=z,
                touches=(t_hi, t_lo), width_atr=width / a, contexte=contexte)


# --- marches de reference --------------------------------------------------
def build(closes, vols, rnd=None):
    """closes[0] = plus ancien. Renvoie en ordre serie (index 0 = recent)."""
    bars = []
    for i, c in enumerate(closes):
        o = closes[i - 1] if i else c
        hi, lo = max(o, c) + 0.2, min(o, c) - 0.2
        if rnd:                              # meches realistes
            hi += abs(rnd.gauss(0, 0.35))
            lo -= abs(rnd.gauss(0, 0.35))
        bars.append({'o': o, 'c': c, 'h': hi, 'l': lo, 'v': vols[i]})
    return list(reversed(bars))


def tendance_pure(seed):
    rnd = random.Random(seed)
    c, closes = 100.0, []
    for _ in range(N_BARS):
        c += 1.0 + rnd.gauss(0, 0.3)
        closes.append(c)
    return build(closes, [1000] * N_BARS, rnd)


def marche_aleatoire(seed):
    rnd = random.Random(seed)
    c, closes = 100.0, []
    for _ in range(N_BARS):
        c *= 1 + rnd.gauss(0, 0.008)
        closes.append(c)
    return build(closes, [1000 + rnd.randint(-100, 100) for _ in range(N_BARS)], rnd)


def range_wyckoff(seed, avec_spring, apres_hausse=False):
    """Mouvement prealable puis oscillation 98-102. avec_spring injecte un vrai
    spring (perce l'ice de ~0.9, cloture dedans, gros volume) et son test
    (revient sur le niveau, volume reduit). apres_hausse inverse le mouvement
    prealable : le range suit alors une HAUSSE, ce qui pousse l'a priori vers
    DISTRIBUTION alors que le spring impose une RE-ACCUMULATION."""
    rnd = random.Random(seed)
    closes, vols = [], []
    for i in range(N_BARS):
        pos = i - (N_BARS - 70)
        if pos < 0:
            closes.append(60 + 0.6 * i if apres_hausse else 140 - 0.6 * i)
            vols.append(1000)
        else:
            closes.append(100 + 2 * math.sin(pos / 3.0) + rnd.gauss(0, 0.3))
            vols.append(1000 + rnd.randint(-120, 120))
    r = build(closes, vols, rnd)
    if avec_spring:
        i_s, i_t = 14, 9
        ice = sorted(r[j]['l'] for j in range(1, 61) if j not in (i_s, i_t))[3]
        r[i_s].update(l=ice - 0.9, c=ice + 0.5, v=1600)
        r[i_t].update(l=ice - 0.05, c=ice + 0.8, v=950)
    return r


# --- execution -------------------------------------------------------------
def taux(fn_analyse, fn_marche, arg, cle, seed0):
    n = 0
    for s in range(N_CAS):
        o = fn_analyse(fn_marche(seed0 + s) if arg is None else fn_marche(seed0 + s, arg))
        if cle == 'RANGE' or cle in ('MARKUP', 'MARKDOWN'):
            n += o['state'] == cle
        elif cle == 'TENDANCE':
            n += o['state'] in ('MARKUP', 'MARKDOWN')
        else:
            n += o[cle] > 0
    return n


def main():
    echecs = []

    def verifie(libelle, valeur, borne, sens):
        ok = valeur <= borne if sens == 'max' else valeur >= borne
        print(f"  {'OK  ' if ok else 'ECHEC'} {libelle:<52} {valeur:3d}/{N_CAS}"
              f"  ({'<=' if sens == 'max' else '>='} {borne})")
        if not ok:
            echecs.append(libelle)

    print(f"\nBanc de validation Wyckoff - {N_CAS} cas par mesure\n" + "=" * 74)

    print("\n[1] Tendance haussiere pure")
    print(f"  reference v1.02 : springs {taux(analyse_v102, tendance_pure, None, 'spring', 100):3d}/{N_CAS}"
          f"  upthrusts {taux(analyse_v102, tendance_pure, None, 'ut', 100):3d}/{N_CAS}")
    verifie("v1.03 reconnait la tendance", taux(analyse_v103, tendance_pure, None, 'TENDANCE', 100), int(N_CAS * 0.95), 'min')
    verifie("v1.03 n'invente aucun spring en tendance", taux(analyse_v103, tendance_pure, None, 'spring', 100), 0, 'max')
    verifie("v1.03 n'invente aucun upthrust en tendance", taux(analyse_v103, tendance_pure, None, 'ut', 100), 0, 'max')

    print("\n[2] Range avec un VRAI spring (sensibilite : doit etre haut)")
    print(f"  reference v1.02 : springs {taux(analyse_v102, range_wyckoff, True, 'spring', 3000):3d}/{N_CAS}"
          f"  tests 0/{N_CAS} (la v1.02 ne cherche pas le test)")
    verifie("v1.03 valide le range malgre la penetration", taux(analyse_v103, range_wyckoff, True, 'RANGE', 3000), int(N_CAS * 0.95), 'min')
    verifie("v1.03 detecte le spring", taux(analyse_v103, range_wyckoff, True, 'spring', 3000), int(N_CAS * 0.80), 'min')
    verifie("v1.03 confirme le spring par son test", taux(analyse_v103, range_wyckoff, True, 'test', 3000), int(N_CAS * 0.80), 'min')

    print("\n[3] Meme range SANS spring (specificite : doit etre bas)")
    print(f"  reference v1.02 : springs {taux(analyse_v102, range_wyckoff, False, 'spring', 3000):3d}/{N_CAS}")
    verifie("v1.03 limite les faux springs", taux(analyse_v103, range_wyckoff, False, 'spring', 3000), int(N_CAS * 0.30), 'max')
    verifie("v1.03 ne confirme JAMAIS un faux spring", taux(analyse_v103, range_wyckoff, False, 'test', 3000), 0, 'max')

    print("\n[3bis] Range apres une HAUSSE contenant un spring (reconciliation)")
    n_reconcilie = n_range = 0
    for s_ in range(N_CAS):
        o = analyse_v103(range_wyckoff(5000 + s_, True, apres_hausse=True))
        if o['state'] == 'RANGE':
            n_range += 1
            if o['spring'] > 0 and o['contexte'] == 'ACCUMULATION':
                n_reconcilie += 1
    print(f"  ranges valides detectes : {n_range}/{N_CAS}")
    verifie("spring apres hausse -> RE-ACCUMULATION, pas distribution", n_reconcilie, int(N_CAS * 0.75), 'min')

    print("\n[4] Marche aleatoire (aucune structure : tout doit etre bas)")
    print(f"  reference v1.02 : tendance {taux(analyse_v102, marche_aleatoire, None, 'TENDANCE', 4000):3d}/{N_CAS}"
          f"  springs {taux(analyse_v102, marche_aleatoire, None, 'spring', 4000):3d}/{N_CAS}"
          f"  upthrusts {taux(analyse_v102, marche_aleatoire, None, 'ut', 4000):3d}/{N_CAS}")
    verifie("v1.03 declare rarement une tendance sur du bruit", taux(analyse_v103, marche_aleatoire, None, 'TENDANCE', 4000), int(N_CAS * 0.20), 'max')
    verifie("v1.03 declare rarement un spring sur du bruit", taux(analyse_v103, marche_aleatoire, None, 'spring', 4000), int(N_CAS * 0.15), 'max')
    verifie("v1.03 declare rarement un upthrust sur du bruit", taux(analyse_v103, marche_aleatoire, None, 'ut', 4000), int(N_CAS * 0.15), 'max')

    print("\n" + "=" * 74)
    if echecs:
        print(f"ECHEC : {len(echecs)} assertion(s) non tenue(s)")
        for e in echecs:
            print(f"  - {e}")
        return 1
    print("Toutes les assertions sont tenues.")
    return 0


if __name__ == '__main__':
    sys.exit(main())
