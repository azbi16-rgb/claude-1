//+------------------------------------------------------------------+
//|                                                        contrariant.mq5 |
//|      PLAN DAYTRADING PRICE ACTION PURE EN 5 ETAPES               |
//|      1 BIAIS -> 2 ZONE -> 3 DECLENCHEUR -> 4 PLAN -> 5 INVALIDATION |
//|      VERSION 2.10 - 20/09/2026                                   |
//+------------------------------------------------------------------+
//
//  v2.10 (20/09/2026) - MODE CONTRARIAN (InpMode) :
//   - TENDANCE   : comportement v2.01, dans le sens du biais uniquement ;
//   - CONTRARIAN : contre le biais, UNIQUEMENT au bord de la fourchette du
//                  biais (tiers haut -> SHORT, tiers bas -> LONG). Range :
//                  on vend le haut, on achete le bas. Tendance : on ne
//                  contre que le bord atteint par la tendance, jamais en
//                  EXPANSION (aucun niveau intact a contrer = pas de trade).
//                  Au milieu de la fourchette : pas de bord, pas de trade ;
//   - AUTO       : tendance si le biais est directionnel, contrarian si le
//                  biais est NEUTRE / range (la v2.01 refusait tout trade).
//   Regles propres au contrarian, toutes parametrables :
//   - zone : les zones habituelles (origine, cassure-retest, rejet) plus le
//     BORD lui-meme (type EXTREME) ; une zone au-dela du bord n'est plus un
//     contrarian et n'est pas retenue ;
//   - declencheur : cassure de structure sur le TF declencheur comme
//     toujours, PLUS bougie de rejet obligatoire (InpContraNeedRej) et,
//     en option, fausse cassure de la zone en meche (InpContraNeedSweep) ;
//   - plan : R:R minimum propre (InpContraMinRR, defaut 1:2.5), risque
//     propre (InpContraRiskPercent, defaut 0.5 %), milieu de la fourchette
//     du biais ajoute aux cibles candidates (InpContraMidTarget) ;
//   - invalidation : cloture TF zone au-dela de la zone = bord cede ;
//     cloture TF biais au-dela du bord = EXPANSION, contrarian interdit,
//     retour a la tendance.
//   La fausse cassure de la zone (meche au-dela sans cloture) est desormais
//   detectee et affichee dans les deux modes.
//
//  v2.01 (16/09/2026) - LISIBILITE ET PRECISION (retour Azbi sur XAUUSD
//   H4 / M30 / M5 : lignes coupees a droite du panneau) :
//   - panneau : retour a la ligne AUTOMATIQUE selon la largeur du
//     graphique (InpPanelWrap = 0) ou plafonne a N caracteres ; les suites
//     de ligne sont indentees, sans "|" en tete ; largeur du panneau
//     mesuree sur la ligne la plus longue APRES coupure ;
//   - distances affichees en PRIX (ex. "a 9.53") et non en points ;
//   - plan : type d'ordre explicite (BUY/SELL LIMIT au retest ou au bord
//     de zone), distance du prix a l'entree, R:R de la cible 2 rappele
//     dans le motif de refus ;
//   - declencheur : age en bougies de la cassure et du retest ;
//   - InpRRBasis : le R:R minimum se juge sur la CIBLE 1 (defaut) ou sur
//     la CIBLE 2 ;
//   - verdict : raison principale + raisons secondaires (ex. "ATTENDRE :
//     milieu 51% | plan REFUSE R:R 1:1.1").
//
//  v2.00 (16/09/2026) - REECRITURE COMPLETE sur la regle Azbi :
//   "Daytrader professionnel en price action pure. Aucun indicateur,
//    aucune moyenne mobile : uniquement le prix, la structure
//    (sommets/creux), les zones et les bougies. Pour chaque actif,
//    ce plan, dans cet ordre, sans en sauter une etape :
//      1. BIAIS DAILY   : structure (haussiere, baissiere, range), dernier
//                         sommet et creux majeurs, position du prix dans la
//                         fourchette. Verdict LONG, SHORT ou NEUTRE.
//      2. ZONE H1       : la zone precise (haut/bas chiffres) ou attendre le
//                         prix dans le sens du biais : rejet, cassure-retest,
//                         dernier creux/sommet avant l'impulsion. Une seule
//                         zone prioritaire, une alternative maximum.
//      3. DECLENCHEUR M15 : ce qu'il faut VOIR dans la zone avant d'entrer :
//                         cassure de structure M15, bougie de rejet, retest.
//                         Pas de declencheur = pas d'entree.
//      4. PLAN CHIFFRE  : entree, stop, cible 1, cible 2, R:R. Sous 1:2,
//                         le trade est refuse.
//      5. INVALIDATION  : le niveau exact qui annule le scenario et le
//                         scenario inverse en une ligne.
//    Regles : jamais de prediction, uniquement SI le prix fait X ALORS.
//    Contre le biais Daily = pas de trade. Prix au milieu de la fourchette
//    Daily = attendre. Dire pas de setup est une reponse pro. 12 lignes
//    max, chiffres exacts, aucun blabla."
//
//   Les TROIS ECHELLES sont PARAMETRABLES : InpTFBiais (D1), InpTFZone
//   (H1), InpTFTrig (M15). Toute combinaison decroissante est acceptee
//   (ex. H4 / M15 / M1 pour du scalping, W1 / H4 / H1 pour du swing).
//
//   Briques conservees de PRICE v1.31 (sauvegarde : PROTO_v1.31_sauvegarde
//   .mq5.bak) : swings par pullback valide, cassure = CLOTURE DE CORPS,
//   machine Dow (CONTINUATION / AVERTISSEMENT / RENVERSEMENT), fausses
//   cassures (meche), fourchette structurelle, figures de bougies, calcul
//   des lots. Tout le reste (9 echelles, classes, portes, journal) est
//   retire : un seul plan, une seule sortie, douze lignes.
//
//   L'AMPLITUDE MOYENNE des bougies (true range lisse) n'est PAS un
//   indicateur de decision : elle sert d'UNITE DE MESURE pour regrouper
//   les swings, epaissir une zone et poser le tampon du stop.
//
//   LECTURE SEULE : aucun ordre n'est jamais envoye.
//
#property copyright "PROTO - AZBI"
#property version   "2.10"
#property description "Plan daytrading price action pure en 5 etapes : BIAIS (D1) -> ZONE (H1) -> DECLENCHEUR (M15) -> PLAN CHIFFRE -> INVALIDATION. Modes TENDANCE / CONTRARIAN (contre le biais, aux bords de la fourchette uniquement) / AUTO. Echelles parametrables. Structure Dow (sommets/creux, cassure en cloture de corps), zones par amas de swings, bougies de rejet. Aucun indicateur. Sortie 12 lignes max : panneau, Comment, fichier TXT, alerte sur GO. Lecture seule."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#define PROTO_VER "2.10"
#define PFX       "PROTO_"

//+------------------------------------------------------------------+
//| PARAMETRES                                                        |
//+------------------------------------------------------------------+
//--- LES TROIS ECHELLES DU PLAN
input ENUM_TIMEFRAMES InpTFBiais = PERIOD_D1;   // ETAPE 1 - timeframe du BIAIS
input ENUM_TIMEFRAMES InpTFZone  = PERIOD_H1;   // ETAPE 2 - timeframe de la ZONE
input ENUM_TIMEFRAMES InpTFTrig  = PERIOD_M15;  // ETAPE 3 - timeframe du DECLENCHEUR
input int    InpBars         = 400;   // Bougies analysees par timeframe
input int    InpRangePeriod  = 14;    // Amplitude moyenne des bougies : periode (unite de mesure)
//--- MODE DU PLAN
enum ENUM_PLAN_MODE
  {
   MODE_TENDANCE   = 0,   // TENDANCE : dans le sens du biais uniquement
   MODE_CONTRARIAN = 1,   // CONTRARIAN : contre le biais, aux bords de la fourchette uniquement
   MODE_AUTO       = 2    // AUTO : tendance si biais directionnel, contrarian si biais neutre / range
  };
input ENUM_PLAN_MODE InpMode = MODE_AUTO;      // Mode du plan
input bool   InpContraNeedRej     = true;  // Contrarian : bougie de rejet OBLIGATOIRE dans la zone
input bool   InpContraNeedSweep   = false; // Contrarian : fausse cassure (meche) de la zone OBLIGATOIRE
input double InpContraMinRR       = 2.5;   // Contrarian : R:R minimum (en dessous : REFUSE)
input double InpContraRiskPercent = 0.5;   // Contrarian : risque par trade (% du solde)
input bool   InpContraMidTarget   = true;  // Contrarian : milieu de la fourchette du biais comme cible candidate
//--- ETAPE 1 : BIAIS
input double InpSigBiais     = 3.0;   // Biais : amplitude min d'un swing structurel (x amplitude moyenne)
input double InpMidLo        = 40.0;  // Milieu de la fourchette : de x % ...
input double InpMidHi        = 60.0;  // ... a y % -> ATTENDRE
//--- ETAPE 2 : ZONE
input double InpSigZone      = 2.5;   // Zone : amplitude min d'un swing structurel (x amplitude moyenne)
input double InpZoneTolAmp   = 0.15;  // Regroupement des swings en zone (x amplitude moyenne zone)
input int    InpZoneMinTouch = 2;     // Touches minimum pour une zone de REJET
input double InpZoneMaxDist  = 5.0;   // Zone HORS DE PORTEE au-dela de (x amplitude moyenne zone)
//--- ETAPE 3 : DECLENCHEUR
input double InpSigTrig      = 2.0;   // Declencheur : amplitude min d'un swing structurel (x amplitude moyenne)
input int    InpTrigLookback = 300;   // Bougies du declencheur scannees pour la touche de la zone
input int    InpTrigMaxAge   = 8;     // Age maximum du declencheur (bougies du declencheur)
input int    InpVisitGap     = 2;     // Bougies hors zone tolerees dans une meme visite
input double InpSigMinAmp    = 0.50;  // Bougie de rejet : taille minimum (x amplitude moyenne declencheur)
input double InpPinWickPct   = 0.66;  // Pin bar : meche minimum (fraction du range)
input double InpPinBodyPct   = 0.33;  // Pin bar : corps maximum (fraction du range)
//--- ETAPE 4 : PLAN CHIFFRE
enum ENUM_RR_BASIS
  {
   RR_CIBLE1 = 0,   // R:R juge sur la CIBLE 1 (plus proche)
   RR_CIBLE2 = 1    // R:R juge sur la CIBLE 2 (plus lointaine)
  };
input double InpSLBufferAmp  = 0.15;  // Tampon du stop (x amplitude moyenne zone)
input double InpMinRR        = 2.0;   // R:R minimum (en dessous : REFUSE)
input ENUM_RR_BASIS InpRRBasis = RR_CIBLE1; // Cible sur laquelle le R:R minimum est juge
input double InpRiskPercent  = 1.0;   // Risque par trade (% du solde)
input double InpBalance      = 0.0;   // Solde de reference pour les lots (0 = solde du compte)
//--- SORTIE
input bool   InpPanel        = true;  // Panneau sur le graphique
input int    InpPanelX       = 10;    // Panneau : decalage X (pixels)
input int    InpPanelY       = 22;    // Panneau : decalage Y (pixels)
input int    InpPanelFont    = 9;     // Panneau : taille de police
input int    InpPanelWrap    = 0;     // Panneau : caracteres max par ligne (0 = auto ; plafond MT5 = 63)
input bool   InpDrawObjects  = true;  // Tracer zone, stop, cibles et fourchette sur le graphique
input bool   InpShowComment  = false; // Afficher aussi les 12 lignes en Comment
input string InpFileName     = "PLAN.txt"; // Fichier de sortie (dossier Files)
input bool   InpFilePerSymbol= true;  // Un fichier par symbole : PLAN_<SYMBOLE>.txt
input bool   InpUseCommonFolder = false; // Enregistrer dans le dossier commun
input int    InpUpdateSeconds= 15;    // Frequence de mise a jour (secondes)
//--- ALERTES
input bool   InpAlertEnable  = true;  // Alerte quand le verdict passe a GO
input bool   InpAlertPopup   = true;  // Alerte : fenetre MT5
input bool   InpAlertSound   = true;  // Alerte : son
input string InpAlertSoundFile = "alert.wav"; // Alerte : fichier son
input bool   InpAlertPush    = false; // Alerte : notification push
input bool   InpAlertEmail   = false; // Alerte : e-mail

//+------------------------------------------------------------------+
//| STRUCTURES                                                        |
//+------------------------------------------------------------------+
//--- fenetre (bougies) pendant laquelle une fausse cassure reste recente
#define FAKE_WINDOW 10
//--- densite cible des swings structurels (bougies par swing)
#define DENS_MIN 15.0
#define DENS_MAX 25.0
#define DENS_TRIG_MIN 12.0
#define DENS_TRIG_MAX 30.0
#define DENS_STEP_UP   1.12
#define DENS_STEP_DOWN 0.90

struct Swing
{
   int    idx;        // index serie de la bougie du swing
   double price;      // extreme du swing
   double effPrice;   // extreme effectif (deplace par une fausse cassure)
   bool   isHigh;
   bool   broken;     // casse en cloture de corps
   bool   swept;      // fausse cassure (meche) sans reprise
   bool   strong;     // a produit une cassure de structure -> origine d'impulsion
   int    brkIdx;
};

struct SBreak
{
   int    idx;
   int    dir;        // +1 haussier, -1 baissier
   double level;
   bool   afterSweep;
   string label;      // CONTINUATION / AVERTISSEMENT / RENVERSEMENT
};

//--- une echelle analysee (jamais copiee : contient des tableaux dynamiques)
struct TFData
{
   bool            ok;
   ENUM_TIMEFRAMES tf;
   string          name;
   MqlRates        r[];
   int             total;
   double          amp;       // amplitude moyenne des bougies (unite de mesure)
   double          sig;       // seuil structurel calibre
   Swing           fr[];      // swings fins (pullbacks valides)
   Swing           st[];      // swings structurels
   SBreak          ev[];      // cassures en cloture de corps (chronologiques)
   int             trend;     // +1 / -1 / 0 (machine Dow)
   int             pending;   // avertissement en cours (sens), 0 sinon
   double          rHi, rLo;  // fourchette structurelle (niveaux intacts autour du prix)
   bool            expansion; // pas de niveau intact d'un cote
   string          why;       // raison d'un echec de chargement
};

struct Zone
{
   bool     valid;
   int      dir;       // +1 zone d'achat (sous le prix), -1 zone de vente
   double   lo, hi;
   string   type;      // ORIGINE / RETEST / REJET (combinables)
   int      touches;
   int      idx;       // index serie (TF zone) de la formation
   datetime t0;        // heure de formation
   double   dist;      // distance du prix a la zone (0 = dedans)
   bool     inside;
   bool     extreme;   // bord de la fourchette du biais (contrarian) : intact selon le TF biais
};

struct Trig
{
   bool   touched;
   int    visitStart;   // index serie (TF declencheur) du debut de la visite
   double visitExt;     // extreme de la visite (plus bas pour un LONG)
   bool   closedBeyond; // une cloture du declencheur est passee au-dela de la zone
   bool   sweep;        // fausse cassure : meche au-dela de la zone sans cloture au-dela
   int    rejIdx;       // bougie de rejet (-1 = aucune)
   string rejName;
   bool   brk;          // cassure de structure dans le sens
   double brkLevel;
   int    brkIdx;
   double toBreak;      // niveau a casser si aucune cassure encore vue
   bool   retest;
   int    retIdx;
   int    state;        // 0 rien, 1 touche, 2 rejet, 3 cassure, 4 cassure+retest, -1 perime
};

struct Plan
{
   bool   valid;        // un plan chiffre a pu etre construit
   bool   projected;    // entree projetee (declencheur non vu)
   bool   refused;
   string refusal;
   double entry, sl, tp1, tp2, risk, rr1, rr2;
   string tp1Tag, tp2Tag;
   double obstacle;     // niveau intact plus proche que 1R (0 = aucun)
   double lots, riskReal;
   int    volDigits;
   string lotWarn;
};

TFData g_B, g_Z, g_T;      // BIAIS, ZONE, DECLENCHEUR
Zone   g_z1, g_z2;
Trig   g_trig;
Plan   g_plan;
int    g_dir = 0;
bool   g_mid = false;
bool   g_contra = false;      // le plan courant est un CONTRARIAN (contre le biais)
string g_contraWhy = "";      // pourquoi aucun sens contrarian (vide si un sens existe)
bool   g_trigMissing = false; // declencheur vu mais exigence contrarian manquante (rejet, fausse cassure)
string g_lines[];
string g_verdict = "";
string g_lastAlertKey = "";

//+------------------------------------------------------------------+
//| UTILITAIRES                                                       |
//+------------------------------------------------------------------+
string P(double v){ return(DoubleToString(v, _Digits)); }
string Pts(double d){ return(DoubleToString(MathAbs(d)/_Point, 0) + " pts"); }
string Dist(double d){ return(DoubleToString(MathAbs(d), _Digits)); }   // distance en prix
ENUM_TIMEFRAMES RealTF(ENUM_TIMEFRAMES t){ return(t == PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : t); }
string TFName(ENUM_TIMEFRAMES tf){ string s = EnumToString(tf); StringReplace(s, "PERIOD_", ""); return(s); }
string ShortDate(datetime t, bool withTime)
{
   MqlDateTime d; TimeToStruct(t, d);
   if(withTime) return(StringFormat("%02d.%02d %02d:%02d", d.day, d.mon, d.hour, d.min));
   return(StringFormat("%02d.%02d", d.day, d.mon));
}
string ModeName(){ return(InpMode == MODE_TENDANCE ? "TENDANCE" : (InpMode == MODE_CONTRARIAN ? "CONTRARIAN" : "AUTO")); }
//--- seuils effectifs du plan courant : le contrarian a les siens
double EffMinRR(){ return(g_contra ? InpContraMinRR : InpMinRR); }
double EffRisk() { return(g_contra ? InpContraRiskPercent : InpRiskPercent); }

//+------------------------------------------------------------------+
//| AMPLITUDE MOYENNE (true range lisse de Wilder) - unite de mesure  |
//+------------------------------------------------------------------+
double AvgRange(const MqlRates &r[], int total, int period)
{
   if(period < 2 || total < period+3) return(0.0);
   int i = total-2;
   double sum = 0.0; int cnt = 0;
   for(; i >= 1 && cnt < period; i--)
   {
      double tr = MathMax(r[i].high-r[i].low,
                  MathMax(MathAbs(r[i].high-r[i+1].close), MathAbs(r[i].low-r[i+1].close)));
      sum += tr; cnt++;
   }
   if(cnt < period) return(0.0);
   double a = sum/period;
   for(; i >= 1; i--)
   {
      double tr = MathMax(r[i].high-r[i].low,
                  MathMax(MathAbs(r[i].high-r[i+1].close), MathAbs(r[i].low-r[i+1].close)));
      a = (a*(period-1) + tr)/period;
   }
   return(a);
}

//+------------------------------------------------------------------+
//| SWINGS PAR PULLBACK VALIDE (une correction n'existe que si une    |
//| bougie prend la liquidite de la precedente ; la couleur ne compte |
//| jamais ; la prolongation de l'extreme prime sur le declenchement) |
//+------------------------------------------------------------------+
void PushSwing(Swing &arr[], int idx, double price, bool isHigh)
{
   int n = ArraySize(arr);
   ArrayResize(arr, n+1);
   arr[n].idx = idx; arr[n].price = price; arr[n].effPrice = price;
   arr[n].isHigh = isHigh; arr[n].broken = false; arr[n].swept = false;
   arr[n].strong = false; arr[n].brkIdx = -1;
}

void FindPullbackSwings(const MqlRates &r[], int total, Swing &sw[])
{
   ArrayResize(sw, 0);
   if(total < 8) return;
   int start = total-1;
   int ext   = start;
   int state = 1;
   for(int i = start-1; i >= 1; i--)
   {
      if(state > 0)
      {
         if(r[i].high >= r[ext].high){ ext = i; continue; }
         if(r[i].low  <  r[i+1].low)
         { PushSwing(sw, ext, r[ext].high, true);  state = -1; ext = i; }
      }
      else
      {
         if(r[i].low <= r[ext].low){ ext = i; continue; }
         if(r[i].high > r[i+1].high)
         { PushSwing(sw, ext, r[ext].low, false); state = 1;  ext = i; }
      }
   }
   int ns = ArraySize(sw);
   if(ns > 1){ for(int q = 0; q < ns-1; q++) sw[q] = sw[q+1]; ArrayResize(sw, ns-1); }
   else ArrayResize(sw, 0);
}

//--- un swing est STRUCTUREL si son amplitude atteint sig x amplitude moyenne
void AggregateSwings(const Swing &fr[], double thr, Swing &st[])
{
   ArrayResize(st, 0);
   int n = ArraySize(fr);
   for(int k = 0; k < n; k++)
   {
      int m = ArraySize(st);
      if(m == 0){ PushSwing(st, fr[k].idx, fr[k].price, fr[k].isHigh); continue; }
      if(fr[k].isHigh == st[m-1].isHigh)
      {
         bool plusExtreme = (fr[k].isHigh ? (fr[k].price > st[m-1].price) : (fr[k].price < st[m-1].price));
         if(plusExtreme){ st[m-1].idx = fr[k].idx; st[m-1].price = fr[k].price; st[m-1].effPrice = fr[k].price; }
      }
      else if(thr <= 0.0 || MathAbs(fr[k].price - st[m-1].price) >= thr)
         PushSwing(st, fr[k].idx, fr[k].price, fr[k].isHigh);
   }
}

//+------------------------------------------------------------------+
//| CASSURES : cloture de CORPS au-dela du swing. Une meche ne casse   |
//| rien : elle deplace le niveau a franchir sur son extremite.       |
//| Machine Dow : CONTINUATION / AVERTISSEMENT (n'inverse pas) /      |
//| RENVERSEMENT (acte l'inversion).                                  |
//+------------------------------------------------------------------+
void PushBreak(SBreak &arr[], int idx, int dir, double level, bool afterSweep)
{
   int n = ArraySize(arr);
   ArrayResize(arr, n+1);
   arr[n].idx = idx; arr[n].dir = dir; arr[n].level = level;
   arr[n].afterSweep = afterSweep; arr[n].label = "";
}

void ScanStructure(const MqlRates &r[], int total, Swing &st[], SBreak &ev[], int &trend, int &pending)
{
   ArrayResize(ev, 0);
   trend = 0; pending = 0;
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      double L = st[s].price;
      double sweepExt = L;
      double Lbrk = L;
      int    lastSweep = -1;
      st[s].broken = false; st[s].brkIdx = -1; st[s].strong = false;
      st[s].swept  = false; st[s].effPrice = L;
      for(int j = st[s].idx-1; j >= 1; j--)
      {
         bool wickBeyond = st[s].isHigh ? (r[j].high  > L)    : (r[j].low   < L);
         bool bodyBeyond = st[s].isHigh ? (r[j].close > Lbrk) : (r[j].close < Lbrk);
         if(bodyBeyond)
         {
            bool after = (lastSweep >= 0 && (lastSweep - j) <= FAKE_WINDOW);
            PushBreak(ev, j, (st[s].isHigh ? 1 : -1), L, after);
            st[s].broken = true; st[s].brkIdx = j;
            st[s].effPrice = (after ? sweepExt : L);
            break;
         }
         if(wickBeyond)
         {
            if(lastSweep < 0 || (lastSweep - j) > FAKE_WINDOW)
               sweepExt = (st[s].isHigh ? r[j].high : r[j].low);
            else
               sweepExt = st[s].isHigh ? MathMax(sweepExt, r[j].high) : MathMin(sweepExt, r[j].low);
            lastSweep = j; st[s].swept = true; Lbrk = sweepExt;
         }
      }
      if(st[s].broken) st[s].swept = false;
      else if(st[s].swept) st[s].effPrice = sweepExt;
   }
   int m = ArraySize(ev);
   for(int a = 0; a < m-1; a++)
      for(int b = a+1; b < m; b++)
         if(ev[b].idx > ev[a].idx){ SBreak t = ev[a]; ev[a] = ev[b]; ev[b] = t; }
   int pend = 0;
   for(int e = 0; e < m; e++)
   {
      int d = ev[e].dir;
      if(trend == 0)     { ev[e].label = "CONTINUATION";  trend = d; pend = 0; }
      else if(d == trend){ ev[e].label = "CONTINUATION";  pend = 0; }
      else if(pend == d) { ev[e].label = "RENVERSEMENT";  trend = d; pend = 0; }
      else               { ev[e].label = "AVERTISSEMENT"; pend = d; }
      int best = -1;
      for(int s = 0; s < n; s++)
      {
         if(st[s].isHigh == (d > 0)) continue;
         if(st[s].idx <= ev[e].idx)  continue;
         if(best < 0 || st[s].idx < st[best].idx) best = s;
      }
      if(best >= 0) st[best].strong = true;
   }
   pending = pend;
}

//--- fourchette structurelle : plus bas des sommets intacts au-dessus du
//    prix, plus haut des creux intacts en dessous
void StructRange(const Swing &st[], double price, double &rHi, double &rLo, bool &expansion)
{
   rHi = 0.0; rLo = 0.0;
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      if(st[s].broken) continue;
      if(st[s].isHigh  && st[s].price > price){ if(rHi == 0.0 || st[s].price < rHi) rHi = st[s].price; }
      if(!st[s].isHigh && st[s].price < price){ if(rLo == 0.0 || st[s].price > rLo) rLo = st[s].price; }
   }
   expansion = (rHi <= 0.0 || rLo <= 0.0);
}

//--- swing structurel du TF biais qui fait le BORD de la fourchette dans
//    le sens contrarian dir (-1 : sommet intact rHi, +1 : creux intact rLo)
int BordSwing(int dir)
{
   double level = (dir < 0 ? g_B.rHi : g_B.rLo);
   if(level <= 0) return(-1);
   for(int s = 0; s < ArraySize(g_B.st); s++)
      if(!g_B.st[s].broken && g_B.st[s].isHigh == (dir < 0) && MathAbs(g_B.st[s].price - level) < _Point) return(s);
   return(-1);
}

//--- n-ieme swing structurel le plus recent d'un cote (rank 0 = dernier)
int NthSwing(const Swing &st[], bool isHigh, int rank)
{
   int n = ArraySize(st), last = -1;
   for(int r = 0; r <= rank; r++)
   {
      int best = -1;
      for(int i = 0; i < n; i++)
      {
         if(st[i].isHigh != isHigh) continue;
         if(last >= 0 && st[i].idx <= st[last].idx) continue;
         if(best < 0 || st[i].idx < st[best].idx) best = i;
      }
      if(best < 0) return(-1);
      if(r == rank) return(best);
      last = best;
   }
   return(-1);
}

//+------------------------------------------------------------------+
//| FIGURES DE BOUGIES (pin bar, avalement, englobante, inside bar)   |
//+------------------------------------------------------------------+
int CandleSignal(const MqlRates &r[], int j, int total, double amp, string &name)
{
   name = "";
   if(j < 1 || j+2 >= total) return(0);
   double hi = r[j].high, lo = r[j].low, op = r[j].open, cl = r[j].close;
   double rng = hi - lo;
   if(rng <= 0) return(0);
   if(amp > 0 && rng < InpSigMinAmp*amp) return(0);
   double body = MathAbs(cl - op);
   double upW  = hi - MathMax(op, cl);
   double dnW  = MathMin(op, cl) - lo;
   if(dnW >= InpPinWickPct*rng && body <= InpPinBodyPct*rng){ name = "pin bar haussier"; return(1); }
   if(upW >= InpPinWickPct*rng && body <= InpPinBodyPct*rng){ name = "pin bar baissier"; return(-1); }
   double pOp = r[j+1].open, pCl = r[j+1].close;
   double pBodyHi = MathMax(pOp, pCl), pBodyLo = MathMin(pOp, pCl);
   double pBody   = MathAbs(pCl - pOp);
   if(cl > op && pCl < pOp && cl >= pBodyHi && op <= pBodyLo && body > pBody){ name = "avalement haussier"; return(1); }
   if(cl < op && pCl > pOp && cl <= pBodyLo && op >= pBodyHi && body > pBody){ name = "avalement baissier"; return(-1); }
   if(hi > r[j+1].high && lo < r[j+1].low)
   {
      if(cl > op && cl > r[j+1].high){ name = "englobante haussiere"; return(1); }
      if(cl < op && cl < r[j+1].low) { name = "englobante baissiere"; return(-1); }
   }
   bool prevInside = (r[j+1].high < r[j+2].high && r[j+1].low > r[j+2].low);
   if(prevInside && cl > op && cl > r[j+2].high){ name = "cassure d'inside bar haussiere"; return(1); }
   if(prevInside && cl < op && cl < r[j+2].low) { name = "cassure d'inside bar baissiere"; return(-1); }
   return(0);
}

//+------------------------------------------------------------------+
//| CHARGEMENT ET ANALYSE D'UNE ECHELLE                               |
//+------------------------------------------------------------------+
bool LoadTF(TFData &d, ENUM_TIMEFRAMES tf, double sig0, double price)
{
   d.ok = false; d.tf = tf; d.name = TFName(tf); d.why = "";
   d.trend = 0; d.pending = 0; d.rHi = 0; d.rLo = 0; d.expansion = true;
   ArraySetAsSeries(d.r, true);
   int want = MathMax(InpBars, InpTrigLookback + 10);
   d.total = CopyRates(_Symbol, tf, 0, want, d.r);
   if(d.total < 60){ d.why = StringFormat("%s : %d bougies (minimum 60)", d.name, d.total); return(false); }
   d.amp = AvgRange(d.r, d.total, InpRangePeriod);
   if(d.amp <= 0){ d.why = d.name + " : amplitude moyenne indisponible"; return(false); }
   FindPullbackSwings(d.r, d.total, d.fr);
   d.sig = sig0;
   AggregateSwings(d.fr, d.sig*d.amp, d.st);
   int calDir = 0;
   for(int it = 0; it < 20; it++)
   {
      int nc = ArraySize(d.st);
      double dens = (nc > 0 ? (double)d.total/nc : 1.0e9);
      int d2;
      if(calDir == 0) d2 = (dens < DENS_TRIG_MIN ? 1 : (dens > DENS_TRIG_MAX ? -1 : 0));
      else            d2 = (dens < DENS_MIN      ? 1 : (dens > DENS_MAX      ? -1 : 0));
      if(d2 == 0) break;
      if(calDir != 0 && d2 != calDir) break;
      double sigNew = (d2 > 0) ? d.sig*DENS_STEP_UP : d.sig*DENS_STEP_DOWN;
      if(sigNew > 25.0 || sigNew < 0.4) break;
      d.sig = sigNew; calDir = d2;
      AggregateSwings(d.fr, d.sig*d.amp, d.st);
   }
   ScanStructure(d.r, d.total, d.st, d.ev, d.trend, d.pending);
   StructRange(d.st, price, d.rHi, d.rLo, d.expansion);
   d.ok = true;
   return(true);
}

//+------------------------------------------------------------------+
//| ETAPE 2 : ZONES                                                   |
//+------------------------------------------------------------------+
void ZoneReset(Zone &z)
{
   z.valid = false; z.dir = 0; z.lo = 0; z.hi = 0; z.type = ""; z.touches = 0;
   z.idx = -1; z.t0 = 0; z.dist = 0; z.inside = false; z.extreme = false;
}

//--- construit une zone autour d'un niveau : amas des swings fins du cote
//    demande (sideHigh), epaissie par le corps de la bougie du swing
void ZoneFromLevel(int dir, double level, int formIdx, int bodyIdx, bool sideHigh, string type, Zone &z)
{
   ZoneReset(z);
   double tol = InpZoneTolAmp*g_Z.amp;
   double lo = level, hi = level; int touches = 0; int young = formIdx;
   int n = ArraySize(g_Z.fr);
   for(int i = 0; i < n; i++)
   {
      if(g_Z.fr[i].isHigh != sideHigh) continue;
      if(MathAbs(g_Z.fr[i].price - level) > tol) continue;
      touches++;
      if(g_Z.fr[i].price < lo) lo = g_Z.fr[i].price;
      if(g_Z.fr[i].price > hi) hi = g_Z.fr[i].price;
      if(g_Z.fr[i].idx < young) young = g_Z.fr[i].idx;
   }
   if(bodyIdx >= 0 && bodyIdx < g_Z.total)
   {
      if(dir > 0){ double be = MathMin(g_Z.r[bodyIdx].open, g_Z.r[bodyIdx].close); if(be > hi && be - lo <= g_Z.amp) hi = be; }
      else       { double be = MathMax(g_Z.r[bodyIdx].open, g_Z.r[bodyIdx].close); if(be < lo && hi - be <= g_Z.amp) lo = be; }
   }
   if(hi - lo < 0.5*tol){ if(dir > 0) hi = lo + 0.5*tol; else lo = hi - 0.5*tol; }
   z.valid = true; z.dir = dir; z.lo = lo; z.hi = hi; z.type = type;
   z.touches = MathMax(touches, 1); z.idx = young;
   z.t0 = (young >= 0 && young < g_Z.total) ? g_Z.r[young].time : 0;
}

//--- intacte = aucune cloture (TF zone) au-dela depuis sa formation
bool ZoneIntact(const Zone &z)
{
   for(int j = z.idx-1; j >= 1; j--)
   {
      if(z.dir > 0 && g_Z.r[j].close < z.lo) return(false);
      if(z.dir < 0 && g_Z.r[j].close > z.hi) return(false);
   }
   return(true);
}

void PushZone(Zone &arr[], const Zone &z){ int n = ArraySize(arr); ArrayResize(arr, n+1); arr[n] = z; }

//--- EXTREME (contrarian) : le bord de la fourchette du biais lui-meme,
//    c'est-a-dire le sommet (creux) intact du TF biais le plus proche du
//    prix. Sa zone est batie sur les swings fins du TF zone autour de ce
//    niveau, a partir de la bougie TF zone qui a fait l'extreme. Il est
//    intact au sens du TF biais (aucune cloture biais au-dela) : une
//    cloture TF zone au-dela (fausse cassure) ne le disqualifie pas.
void AddExtremeZone(int dir, Zone &c[])
{
   double level = (dir < 0 ? g_B.rHi : g_B.rLo);
   if(level <= 0 || !g_B.ok) return;
   int sB = BordSwing(dir);
   if(sB < 0) return;
   int formIdx = iBarShift(_Symbol, g_Z.tf, g_B.r[g_B.st[sB].idx].time, false);
   if(formIdx < 0 || formIdx > g_Z.total-1) formIdx = g_Z.total-1;   // plus ancien que l'historique du TF zone
   int perB = (int)(PeriodSeconds(g_B.tf)/MathMax(1, PeriodSeconds(g_Z.tf)));
   int best = formIdx;
   for(int j = formIdx; j >= MathMax(1, formIdx-perB+1); j--)
      if(dir < 0 ? g_Z.r[j].high >= g_Z.r[best].high : g_Z.r[j].low <= g_Z.r[best].low) best = j;
   Zone z;
   ZoneFromLevel(dir, level, best, -1, (dir < 0), "EXTREME", z);
   z.extreme = true;
   PushZone(c, z);
}

void FindZones(int dir, double price, Zone &out[])
{
   ArrayResize(out, 0);
   Zone c[]; Zone z;
   int n = ArraySize(g_Z.st);
   //--- EXTREME (contrarian seulement) : le bord de la fourchette du biais
   if(g_contra) AddExtremeZone(dir, c);
   //--- ORIGINE : dernier creux (sommet) avant l'impulsion, intact
   for(int s = 0; s < n; s++)
   {
      if(g_Z.st[s].isHigh == (dir > 0)) continue;
      if(!g_Z.st[s].strong || g_Z.st[s].broken) continue;
      if(dir > 0 ? g_Z.st[s].price >= price : g_Z.st[s].price <= price) continue;
      ZoneFromLevel(dir, g_Z.st[s].price, g_Z.st[s].idx, g_Z.st[s].idx, (dir < 0), "ORIGINE", z);
      PushZone(c, z);
   }
   //--- RETEST : niveau casse en cloture dans le sens, pas re-casse depuis
   for(int s = 0; s < n; s++)
   {
      if(g_Z.st[s].isHigh != (dir > 0)) continue;
      if(!g_Z.st[s].broken || g_Z.st[s].brkIdx < 0) continue;
      if(dir > 0 ? g_Z.st[s].price >= price : g_Z.st[s].price <= price) continue;
      bool reb = false;
      for(int j = g_Z.st[s].brkIdx-1; j >= 1; j--)
         if(dir > 0 ? g_Z.r[j].close < g_Z.st[s].price : g_Z.r[j].close > g_Z.st[s].price){ reb = true; break; }
      if(reb) continue;
      ZoneFromLevel(dir, g_Z.st[s].price, g_Z.st[s].brkIdx, -1, (dir > 0), "RETEST", z);
      PushZone(c, z);
   }
   //--- REJET : amas de swings fins (>= InpZoneMinTouch touches)
   double tol = InpZoneTolAmp*g_Z.amp;
   int nf = ArraySize(g_Z.fr);
   for(int a = 0; a < nf; a++)
   {
      if(g_Z.fr[a].isHigh == (dir > 0)) continue;
      if(dir > 0 ? g_Z.fr[a].price >= price : g_Z.fr[a].price <= price) continue;
      int cnt = 0; double sum = 0; int young = g_Z.fr[a].idx;
      for(int b = 0; b < nf; b++)
      {
         if(g_Z.fr[b].isHigh != g_Z.fr[a].isHigh) continue;
         if(MathAbs(g_Z.fr[b].price - g_Z.fr[a].price) > tol) continue;
         cnt++; sum += g_Z.fr[b].price; if(g_Z.fr[b].idx < young) young = g_Z.fr[b].idx;
      }
      if(cnt < InpZoneMinTouch) continue;
      double lvl = sum/cnt;
      bool dup = false;
      for(int k = 0; k < ArraySize(c); k++) if(lvl >= c[k].lo - tol && lvl <= c[k].hi + tol){ dup = true; break; }
      if(dup) continue;
      ZoneFromLevel(dir, lvl, young, young, (dir < 0), "REJET", z);
      PushZone(c, z);
   }
   //--- filtre : intacte, du bon cote du prix, distance
   Zone f[];
   double bord = 0.0;
   if(g_contra) bord = (dir < 0 ? g_B.rHi : g_B.rLo);
   for(int k = 0; k < ArraySize(c); k++)
   {
      if(!c[k].extreme && !ZoneIntact(c[k])) continue;
      //--- le bord (EXTREME) survit a une fausse cassure EN COURS : prix
      //    au-dela de moins d'une amplitude moyenne TF zone, tant que le TF
      //    biais n'a pas cloture au-dela (le swing biais est encore intact)
      bool sweeping = (c[k].extreme && (dir > 0 ? (c[k].lo - price) <= g_Z.amp : (price - c[k].hi) <= g_Z.amp));
      if(dir > 0 && price <= c[k].lo && !sweeping) continue;
      if(dir < 0 && price >= c[k].hi && !sweeping) continue;
      //--- contrarian : une zone AU-DELA du bord de la fourchette du biais
      //    n'est plus un contrarian (le prix y serait en expansion)
      if(bord > 0 && (dir < 0 ? c[k].lo > bord + tol : c[k].hi < bord - tol)) continue;
      c[k].dist   = (dir > 0) ? MathMax(0.0, price - c[k].hi) : MathMax(0.0, c[k].lo - price);
      c[k].inside = (c[k].dist <= 0.0);
      PushZone(f, c[k]);
   }
   int m = ArraySize(f);
   for(int a = 0; a < m-1; a++)
      for(int b = a+1; b < m; b++)
         if(f[b].dist < f[a].dist){ Zone t = f[a]; f[a] = f[b]; f[b] = t; }
   //--- fusion des zones qui se chevauchent
   for(int k = 0; k < m; k++)
   {
      bool merged = false;
      for(int q = 0; q < ArraySize(out); q++)
      {
         if(f[k].hi < out[q].lo || f[k].lo > out[q].hi) continue;
         out[q].lo = MathMin(out[q].lo, f[k].lo);
         out[q].hi = MathMax(out[q].hi, f[k].hi);
         if(StringFind(out[q].type, f[k].type) < 0) out[q].type += "+" + f[k].type;
         out[q].touches = MathMax(out[q].touches, f[k].touches);
         out[q].extreme = (out[q].extreme || f[k].extreme);
         if(f[k].idx < out[q].idx || out[q].idx < 0){ /* formation : on garde la plus ancienne */ }
         else { out[q].idx = f[k].idx; out[q].t0 = f[k].t0; }
         out[q].dist = (dir > 0) ? MathMax(0.0, price - out[q].hi) : MathMax(0.0, out[q].lo - price);
         out[q].inside = (out[q].dist <= 0.0);
         merged = true; break;
      }
      if(!merged) PushZone(out, f[k]);
   }
}

string ZoneTypeWord(string t)
{
   string s = t;
   StringReplace(s, "ORIGINE", "origine d'impulsion");
   StringReplace(s, "RETEST",  "cassure-retest");
   StringReplace(s, "REJET",   "rejet");
   StringReplace(s, "EXTREME", "bord " + g_B.name);
   return(s);
}

//+------------------------------------------------------------------+
//| ETAPE 3 : DECLENCHEUR dans la zone                                |
//+------------------------------------------------------------------+
void TrigReset(Trig &t)
{
   t.touched = false; t.visitStart = -1; t.visitExt = 0; t.closedBeyond = false; t.sweep = false;
   t.rejIdx = -1; t.rejName = ""; t.brk = false; t.brkLevel = 0; t.brkIdx = -1;
   t.toBreak = 0; t.retest = false; t.retIdx = -1; t.state = 0;
}

bool BarInZone(int j, const Zone &z){ return(g_T.r[j].low <= z.hi && g_T.r[j].high >= z.lo); }

void EvalTrigger(int dir, const Zone &z, Trig &t)
{
   TrigReset(t);
   if(!z.valid || !g_T.ok) return;
   int lookback = MathMin(InpTrigLookback, g_T.total-3);
   int jTouch = -1;
   for(int j = 1; j <= lookback; j++) if(BarInZone(j, z)){ jTouch = j; break; }
   if(jTouch < 0) return;
   int jStart = jTouch, gap = 0;
   for(int j = jTouch+1; j <= lookback; j++)
   {
      if(BarInZone(j, z)){ jStart = j; gap = 0; }
      else { gap++; if(gap > InpVisitGap) break; }
   }
   t.touched = true; t.visitStart = jStart;
   t.visitExt = (dir > 0) ? g_T.r[jStart].low : g_T.r[jStart].high;
   for(int j = jStart; j >= 1; j--)
   {
      if(dir > 0){ if(g_T.r[j].low  < t.visitExt) t.visitExt = g_T.r[j].low;  if(g_T.r[j].close < z.lo) t.closedBeyond = true; }
      else       { if(g_T.r[j].high > t.visitExt) t.visitExt = g_T.r[j].high; if(g_T.r[j].close > z.hi) t.closedBeyond = true; }
   }
   //--- fausse cassure : la meche est passee au-dela de la zone, aucune
   //    cloture du declencheur n'y est restee
   t.sweep = ((dir > 0) ? (t.visitExt < z.lo) : (t.visitExt > z.hi)) && !t.closedBeyond;
   //--- bougie de rejet dans le sens, meche dans la zone (la plus recente)
   for(int j = 1; j <= jStart; j++)
   {
      string nm; int sg = CandleSignal(g_T.r, j, g_T.total, g_T.amp, nm);
      if(sg != dir) continue;
      if(dir > 0 ? g_T.r[j].low > z.hi : g_T.r[j].high < z.lo) continue;
      t.rejIdx = j; t.rejName = nm; break;
   }
   //--- cassure de structure : swing fin oppose forme pendant/apres la
   //    touche, puis cloture de corps au-dela (la plus recente)
   int nf = ArraySize(g_T.fr);
   int lastSw = -1;
   for(int i = 0; i < nf; i++)
   {
      if(g_T.fr[i].isHigh != (dir > 0)) continue;
      if(g_T.fr[i].idx > jStart || g_T.fr[i].idx < 1) continue;
      if(lastSw < 0 || g_T.fr[i].idx < g_T.fr[lastSw].idx) lastSw = i;
      for(int j = g_T.fr[i].idx-1; j >= 1; j--)
      {
         bool beyond = (dir > 0) ? (g_T.r[j].close > g_T.fr[i].price) : (g_T.r[j].close < g_T.fr[i].price);
         if(!beyond) continue;
         if(!t.brk || j < t.brkIdx){ t.brk = true; t.brkIdx = j; t.brkLevel = g_T.fr[i].price; }
         break;
      }
   }
   if(!t.brk)
   {
      //--- niveau a casser : dernier swing fin oppose de la visite, sinon
      //    l'extreme de la visite
      if(lastSw >= 0) t.toBreak = g_T.fr[lastSw].price;
      else
      {
         t.toBreak = (dir > 0) ? g_T.r[jStart].high : g_T.r[jStart].low;
         for(int j = jStart; j >= 1; j--)
            t.toBreak = (dir > 0) ? MathMax(t.toBreak, g_T.r[j].high) : MathMin(t.toBreak, g_T.r[j].low);
      }
   }
   else
   {
      double tolT = InpZoneTolAmp*g_T.amp;
      for(int j = 1; j < t.brkIdx; j++)
      {
         bool back = (dir > 0) ? (g_T.r[j].low <= t.brkLevel + tolT && g_T.r[j].close > t.brkLevel)
                               : (g_T.r[j].high >= t.brkLevel - tolT && g_T.r[j].close < t.brkLevel);
         if(back){ t.retest = true; t.retIdx = j; break; }
      }
   }
   if(t.brk)
   {
      bool fresh = (t.brkIdx <= InpTrigMaxAge) || (t.retest && t.retIdx <= InpTrigMaxAge);
      t.state = fresh ? (t.retest ? 4 : 3) : -1;
   }
   else t.state = (t.rejIdx >= 0 ? 2 : 1);
}

//+------------------------------------------------------------------+
//| ETAPE 4 : PLAN CHIFFRE                                            |
//+------------------------------------------------------------------+
double CalcLots(double slDist, double &riskReal, string &warn, int &volDigits)
{
   riskReal = 0; warn = ""; volDigits = 2;
   if(slDist <= 0) return(0.0);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double contract  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   double volMin    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double volMax    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double volStep   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double balance   = (InpBalance > 0.0 ? InpBalance : AccountInfoDouble(ACCOUNT_BALANCE));
   if(volStep > 0.0) volDigits = (int)MathMax(0, MathRound(-MathLog10(volStep)));
   double valUnit = (tickSize > 0) ? tickValue/tickSize : 0.0;
   if(valUnit <= 0){ warn = "valeur du point indisponible"; return(0.0); }
   if(contract > 0)
   {
      double ratio = valUnit/contract;
      if(ratio < 0.2 || ratio > 5.0) valUnit = contract;
   }
   if(balance <= 0){ warn = "solde du compte a 0 : renseigner InpBalance"; return(0.0); }
   double lots = (balance*EffRisk()/100.0)/(slDist*valUnit);
   if(volStep > 0) lots = MathFloor(lots/volStep + 1e-9)*volStep;
   lots = NormalizeDouble(lots, volDigits);
   if(volMax > 0.0 && lots > volMax){ lots = NormalizeDouble(volMax, volDigits); riskReal = lots*slDist*valUnit/balance*100.0; warn = "plafonne volume_max"; return(lots); }
   if(lots < volMin){ lots = NormalizeDouble(volMin, volDigits); riskReal = lots*slDist*valUnit/balance*100.0; warn = StringFormat("volume_min -> risque reel %.2f%%", riskReal); return(lots); }
   riskReal = lots*slDist*valUnit/balance*100.0;
   return(lots);
}

void PushLevel(double &lv[], string &tg[], double l, string t)
{
   int n = ArraySize(lv);
   for(int i = 0; i < n; i++) if(MathAbs(lv[i] - l) < _Point) return;
   ArrayResize(lv, n+1); ArrayResize(tg, n+1); lv[n] = l; tg[n] = t;
}

//--- cibles : sommets (creux) intacts au-dela de l'entree, TF zone puis TF biais
void CollectTargets(int dir, double entry, double &lv[], string &tg[])
{
   ArrayResize(lv, 0); ArrayResize(tg, 0);
   for(int s = 0; s < ArraySize(g_Z.st); s++)
   {
      if(g_Z.st[s].isHigh != (dir > 0) || g_Z.st[s].broken) continue;
      if(dir > 0 ? g_Z.st[s].price > entry : g_Z.st[s].price < entry) PushLevel(lv, tg, g_Z.st[s].price, g_Z.name);
   }
   for(int s = 0; s < ArraySize(g_B.st); s++)
   {
      if(g_B.st[s].isHigh != (dir > 0) || g_B.st[s].broken) continue;
      if(dir > 0 ? g_B.st[s].price > entry : g_B.st[s].price < entry) PushLevel(lv, tg, g_B.st[s].price, g_B.name);
   }
   //--- contrarian : un retour vers le milieu de la fourchette du biais est
   //    l'objectif naturel d'un trade pris au bord
   if(g_contra && InpContraMidTarget && !g_B.expansion)
   {
      double mid = NormalizeDouble((g_B.rHi + g_B.rLo)/2.0, _Digits);
      if(dir > 0 ? mid > entry : mid < entry) PushLevel(lv, tg, mid, "milieu " + g_B.name);
   }
   int n = ArraySize(lv);
   for(int a = 0; a < n-1; a++)
      for(int b = a+1; b < n; b++)
      {
         bool swap = (dir > 0) ? (lv[b] < lv[a]) : (lv[b] > lv[a]);
         if(swap){ double tl = lv[a]; lv[a] = lv[b]; lv[b] = tl; string tt = tg[a]; tg[a] = tg[b]; tg[b] = tt; }
      }
}

void BuildPlan(int dir, const Zone &z, const Trig &t, double bid, double ask, Plan &p)
{
   p.valid = false; p.projected = true; p.refused = false; p.refusal = "";
   p.entry = 0; p.sl = 0; p.tp1 = 0; p.tp2 = 0; p.risk = 0; p.rr1 = 0; p.rr2 = 0;
   p.tp1Tag = ""; p.tp2Tag = ""; p.obstacle = 0; p.lots = 0; p.riskReal = 0; p.volDigits = 2; p.lotWarn = "";
   if(!z.valid) return;
   double spread = MathMax(0.0, ask - bid);
   if(t.state >= 3){ p.entry = t.brkLevel; p.projected = false; }
   else              p.entry = (dir > 0) ? z.hi : z.lo;
   double ext = (t.touched ? t.visitExt : (dir > 0 ? z.lo : z.hi));
   if(dir > 0) p.sl = MathMin(z.lo, ext) - InpSLBufferAmp*g_Z.amp;
   else        p.sl = MathMax(z.hi, ext) + InpSLBufferAmp*g_Z.amp;
   p.sl = NormalizeDouble(p.sl, _Digits);
   p.risk = MathAbs(p.entry - p.sl) + spread;
   if(p.risk <= 0) return;
   double lv[]; string tg[];
   CollectTargets(dir, p.entry, lv, tg);
   for(int i = 0; i < ArraySize(lv); i++)
   {
      double d = MathAbs(lv[i] - p.entry);
      if(d < p.risk){ if(p.obstacle == 0) p.obstacle = lv[i]; continue; }
      if(p.tp1 == 0){ p.tp1 = lv[i]; p.tp1Tag = tg[i]; continue; }
      if(MathAbs(lv[i] - p.tp1) >= 0.25*p.risk){ p.tp2 = lv[i]; p.tp2Tag = tg[i]; break; }
   }
   p.valid = true;
   if(p.tp1 > 0) p.rr1 = MathAbs(p.tp1 - p.entry)/p.risk;
   if(p.tp2 > 0) p.rr2 = MathAbs(p.tp2 - p.entry)/p.risk;
   p.lots = CalcLots(p.risk, p.riskReal, p.lotWarn, p.volDigits);
   if(p.tp1 == 0){ p.refused = true; p.refusal = "aucune cible structurelle a plus de 1R"; return; }
   bool   onTP2  = (InpRRBasis == RR_CIBLE2 && p.tp2 > 0);
   double rrRef  = (onTP2 ? p.rr2 : p.rr1);
   double minRR = EffMinRR();
   if(rrRef < minRR)
   {
      p.refused = true;
      p.refusal = StringFormat("R:R 1:%.1f sur la cible %d < 1:%.1f%s", rrRef, (onTP2 ? 2 : 1), minRR, (g_contra ? " (seuil contrarian)" : ""));
      if(!onTP2 && p.tp2 > 0 && p.rr2 >= minRR) p.refusal += StringFormat(" (seule la cible 2 offre 1:%.1f)", p.rr2);
   }
}

//+------------------------------------------------------------------+
//| CONSTRUCTION DES 12 LIGNES                                        |
//+------------------------------------------------------------------+
void AddLine(string s){ int n = ArraySize(g_lines); ArrayResize(g_lines, n+1); g_lines[n] = s; }

//--- sens CONTRARIAN : uniquement au bord de la fourchette du biais.
//    Range : on vend le tiers haut, on achete le tiers bas. Tendance : on
//    ne contre que le bord atteint par la tendance (tiers haut d'une
//    tendance haussiere -> SHORT). Jamais en EXPANSION : sans niveau intact
//    a contrer, il n'y a rien a vendre ni a acheter. Au milieu : pas de
//    bord, pas de trade. Retourne 0 et la raison si aucun sens n'existe.
int ContraDir(int dirT, double pct, string &why)
{
   why = "";
   if(g_B.expansion || pct < 0)
   {
      if(g_B.rHi <= 0 && g_B.rLo > 0)      why = "EXPANSION haussiere " + g_B.name + " : aucun sommet intact a contrer";
      else if(g_B.rLo <= 0 && g_B.rHi > 0) why = "EXPANSION baissiere " + g_B.name + " : aucun creux intact a contrer";
      else                                 why = "fourchette " + g_B.name + " non mesurable";
      return(0);
   }
   int d = (pct >= InpMidHi ? -1 : (pct <= InpMidLo ? 1 : 0));
   if(d == 0)
   {
      why = StringFormat("prix a %.0f%% de la fourchette %s (milieu %.0f-%.0f%%) : aucun bord a contrer", pct, g_B.name, InpMidLo, InpMidHi);
      return(0);
   }
   if(dirT != 0 && d == dirT)
   {
      why = StringFormat("prix au %s d'une tendance %s : c'est le plan TENDANCE (%s), pas un contrarian",
            (d > 0 ? "tiers bas" : "tiers haut"), (dirT > 0 ? "haussiere" : "baissiere"), (dirT > 0 ? "LONG" : "SHORT"));
      return(0);
   }
   return(d);
}

void BuildReport(double bid, double ask, datetime now)
{
   ArrayResize(g_lines, 0);
   g_dir = 0; g_mid = false; g_verdict = ""; g_contra = false; g_contraWhy = ""; g_trigMissing = false;
   ZoneReset(g_z1); ZoneReset(g_z2); TrigReset(g_trig);
   double spread = ask - bid;
   AddLine(StringFormat("PROTO v%s | %s | %s | bid %s | spread %s | biais %s / zone %s / declencheur %s | mode %s", PROTO_VER, _Symbol,
           TimeToString(now, TIME_DATE|TIME_MINUTES), P(bid), Dist(spread), g_B.name, g_Z.name, g_T.name, ModeName()));

   //--- ETAPE 1 : BIAIS
   if(!g_B.ok){ AddLine("1. BIAIS " + g_B.name + " : donnees insuffisantes (" + g_B.why + ")"); g_verdict = "PAS DE SETUP : biais non mesurable"; AddLine("VERDICT : " + g_verdict); return; }
   int hiS = NthSwing(g_B.st, true, 0), loS = NthSwing(g_B.st, false, 0);
   string structWord;
   if(g_B.trend == 0)          structWord = "RANGE (aucune cassure de structure)";
   else if(g_B.pending != 0)   structWord = StringFormat("RANGE / INDECIS (tendance %s, avertissement %s en cours)", (g_B.trend > 0 ? "haussiere" : "baissiere"), (g_B.pending > 0 ? "haussier" : "baissier"));
   else if(g_B.trend > 0)      structWord = "HAUSSIERE (sommets et creux ascendants)";
   else                        structWord = "BAISSIERE (sommets et creux descendants)";
   int dirT = (g_B.pending == 0) ? g_B.trend : 0;   // sens TENDANCE
   string posWord; double pct = -1;
   double fLo = g_B.rLo, fHi = g_B.rHi;
   if(!g_B.expansion)
   {
      pct = (bid - fLo)/(fHi - fLo)*100.0;
      g_mid = (pct >= InpMidLo && pct <= InpMidHi);
      posWord = StringFormat("prix a %.0f%% de la fourchette %s-%s (%s)", pct, P(fLo), P(fHi), (g_mid ? "MILIEU" : (pct < InpMidLo ? "tiers bas" : "tiers haut")));
   }
   else if(fHi <= 0 && fLo > 0) posWord = StringFormat("EXPANSION haussiere : aucun sommet intact au-dessus, dernier creux intact %s", P(fLo));
   else if(fLo <= 0 && fHi > 0) posWord = StringFormat("EXPANSION baissiere : aucun creux intact en dessous, dernier sommet intact %s", P(fHi));
   else                         posWord = "fourchette non mesurable";
   //--- choix du plan selon le mode : TENDANCE, CONTRARIAN, ou AUTO
   //    (tendance si le biais est directionnel, contrarian sinon)
   string whyC = "";
   int dirC = ContraDir(dirT, pct, whyC);
   if(InpMode == MODE_TENDANCE)        { g_dir = dirT; g_contra = false; }
   else if(InpMode == MODE_CONTRARIAN) { g_dir = dirC; g_contra = true;  }
   else                                { g_contra = (dirT == 0); g_dir = (g_contra ? dirC : dirT); }
   g_contraWhy = whyC;
   //--- en contrarian, le milieu n'est pas une attente : c'est l'absence
   //    de bord, deja dite par ContraDir (sens 0)
   if(g_contra) g_mid = false;
   string verdict1;
   if(!g_contra)
   {
      verdict1 = (g_dir > 0 ? "LONG" : (g_dir < 0 ? "SHORT" : "NEUTRE"));
      if(g_dir != 0 && g_mid) verdict1 += " mais ATTENDRE (milieu)";
   }
   else if(g_dir == 0) verdict1 = "NEUTRE (contrarian : " + whyC + ")";
   else
   {
      verdict1 = StringFormat("%s CONTRARIAN au bord %s %s", (g_dir > 0 ? "LONG" : "SHORT"), (g_dir > 0 ? "bas" : "haut"), P(g_dir > 0 ? fLo : fHi));
      int sE = BordSwing(g_dir);
      if(sE >= 0 && g_B.st[sE].swept) verdict1 += StringFormat(" | fausse cassure %s du bord (meche a %s)", g_B.name, P(g_B.st[sE].effPrice));
      if(g_B.pending == g_dir)         verdict1 += " | avertissement Dow " + g_B.name + " dans le sens";
      if(dirT != 0)                    verdict1 += StringFormat(" | CONTRE la tendance %s", (dirT > 0 ? "haussiere" : "baissiere"));
   }
   AddLine(StringFormat("1. BIAIS %s : %s | sommet majeur %s (%s) | creux majeur %s (%s) | %s -> %s", g_B.name, structWord,
           (hiS >= 0 ? P(g_B.st[hiS].price) : "-"), (hiS >= 0 ? ShortDate(g_B.r[g_B.st[hiS].idx].time, false) : "-"),
           (loS >= 0 ? P(g_B.st[loS].price) : "-"), (loS >= 0 ? ShortDate(g_B.r[g_B.st[loS].idx].time, false) : "-"),
           posWord, verdict1));
   if(g_dir == 0)
   {
      if(!g_contra)
      {
         AddLine(StringFormat("2. ZONE %s : - (pas de sens : biais neutre)", g_Z.name));
         AddLine(StringFormat("3. DECLENCHEUR %s : -", g_T.name));
         AddLine("4. PLAN : aucun");
         AddLine(StringFormat("5. INVALIDATION : biais %s LONG si cloture %s au-dessus de %s | SHORT si cloture %s sous %s", g_B.name,
                 g_B.name, (hiS >= 0 ? P(g_B.st[hiS].price) : "-"), g_B.name, (loS >= 0 ? P(g_B.st[loS].price) : "-")));
         g_verdict = "PAS DE SETUP : biais " + g_B.name + " NEUTRE / range - contre-tendance interdite, attendre une cassure de structure";
      }
      else
      {
         AddLine(StringFormat("2. ZONE %s : - (pas de sens contrarian : %s)", g_Z.name, whyC));
         AddLine(StringFormat("3. DECLENCHEUR %s : -", g_T.name));
         AddLine("4. PLAN : aucun");
         if(!g_B.expansion)
            AddLine(StringFormat("5. INVALIDATION : contrarian SHORT possible SI prix >= %.0f%% de la fourchette %s (bord haut %s) | LONG SI prix <= %.0f%% (bord bas %s) | bord cede si cloture %s au-dela",
                    InpMidHi, g_B.name, P(fHi), InpMidLo, P(fLo), g_B.name));
         else
            AddLine(StringFormat("5. INVALIDATION : contrarian impossible en expansion | SI un %s %s intact se forme ALORS bord a contrer", (fHi <= 0 ? "sommet" : "creux"), g_B.name));
         g_verdict = "PAS DE SETUP : contrarian - " + whyC;
         if(InpMode == MODE_AUTO) g_verdict += " (biais " + g_B.name + " neutre : mode tendance sans sens)";
      }
      AddLine("VERDICT : " + g_verdict);
      return;
   }
   string side = (g_dir > 0 ? "LONG" : "SHORT");
   if(g_contra) side += " CONTRARIAN";

   //--- ETAPE 2 : ZONE
   if(!g_Z.ok){ AddLine("2. ZONE " + g_Z.name + " : donnees insuffisantes (" + g_Z.why + ")"); g_verdict = "PAS DE SETUP : zone non mesurable"; AddLine("VERDICT : " + g_verdict); return; }
   Zone zs[]; FindZones(g_dir, bid, zs);
   if(ArraySize(zs) > 0) g_z1 = zs[0];
   if(ArraySize(zs) > 1) g_z2 = zs[1];
   if(!g_z1.valid)
   {
      AddLine(StringFormat("2. ZONE %s : AUCUNE zone intacte %s le prix dans le sens %s", g_Z.name, (g_dir > 0 ? "sous" : "au-dessus d"), side));
      AddLine(StringFormat("3. DECLENCHEUR %s : -", g_T.name));
      AddLine("4. PLAN : aucun");
      AddLine(StringFormat("5. INVALIDATION : biais %s annule si cloture %s %s %s", g_B.name, g_B.name, (g_dir > 0 ? "sous" : "au-dessus de"),
              (g_dir > 0 ? (loS >= 0 ? P(g_B.st[loS].price) : "-") : (hiS >= 0 ? P(g_B.st[hiS].price) : "-"))));
      g_verdict = "PAS DE SETUP : aucune zone " + g_Z.name + " a attendre dans le sens " + side;
      AddLine("VERDICT : " + g_verdict);
      return;
   }
   bool farZone = (g_z1.dist > InpZoneMaxDist*g_Z.amp);
   AddLine(StringFormat("2. ZONE %s : %s - %s | %s | %d touche(s) | %s | formee %s%s", g_Z.name, P(g_z1.lo), P(g_z1.hi), ZoneTypeWord(g_z1.type), g_z1.touches,
           (g_z1.inside ? "PRIX DANS LA ZONE" : StringFormat("a %s %s", Dist(g_z1.dist), (g_dir > 0 ? "sous le prix" : "au-dessus du prix"))),
           ShortDate(g_z1.t0, true), (farZone ? " | HORS DE PORTEE" : "")));
   if(g_z2.valid)
      AddLine(StringFormat("   alternative : %s - %s | %s | %d touche(s) | a %s", P(g_z2.lo), P(g_z2.hi), ZoneTypeWord(g_z2.type), g_z2.touches, Dist(g_z2.dist)));
   else
      AddLine("   alternative : aucune");

   //--- ETAPE 3 : DECLENCHEUR
   if(!g_T.ok){ AddLine("3. DECLENCHEUR " + g_T.name + " : donnees insuffisantes (" + g_T.why + ")"); g_verdict = "PAS DE SETUP : declencheur non mesurable"; AddLine("VERDICT : " + g_verdict); return; }
   EvalTrigger(g_dir, g_z1, g_trig);
   //--- exigences propres au contrarian : rejet obligatoire, fausse cassure
   //    obligatoire (option). Le declencheur est "vu" seulement si tout y est.
   bool needRej   = (g_contra && InpContraNeedRej   && g_trig.rejIdx < 0);
   bool needSweep = (g_contra && InpContraNeedSweep && !g_trig.sweep);
   g_trigMissing  = (g_trig.touched && g_trig.state >= 3 && (needRej || needSweep));
   string above = (g_dir > 0 ? "au-dessus de" : "sous");
   string want3;
   if(!g_contra)
      want3 = StringFormat("a VOIR : cassure %s en cloture de corps %s le dernier %s %s forme dans la zone, ideal precede d'une bougie de rejet (pin, avalement, englobante) puis retest",
              g_T.name, above, (g_dir > 0 ? "sommet" : "creux"), g_T.name);
   else
      want3 = StringFormat("a VOIR (contrarian) : bougie de rejet (pin, avalement, englobante)%s dans la zone%s, PUIS cassure %s en cloture de corps %s le dernier %s %s forme dans la zone, puis retest",
              (InpContraNeedRej ? " OBLIGATOIRE" : ""), (InpContraNeedSweep ? " avec fausse cassure de la zone OBLIGATOIRE" : ", fausse cassure de la zone bienvenue"),
              g_T.name, above, (g_dir > 0 ? "sommet" : "creux"), g_T.name);
   string l3;
   if(!g_trig.touched) l3 = StringFormat("ABSENT - zone non touchee (%d bougies %s scannees) | %s", MathMin(InpTrigLookback, g_T.total-3), g_T.name, want3);
   else
   {
      string vis = StringFormat("zone touchee depuis %s (extreme %s)%s%s", ShortDate(g_T.r[g_trig.visitStart].time, true), P(g_trig.visitExt),
                   (g_trig.sweep ? " | fausse cassure de la zone (meche a " + P(g_trig.visitExt) + ")" : ""),
                   (g_trig.closedBeyond ? " | ATTENTION cloture " + g_T.name + " au-dela de la zone" : ""));
      string rej = (g_trig.rejIdx >= 0 ? StringFormat(" | rejet : %s (%s)", g_trig.rejName, ShortDate(g_T.r[g_trig.rejIdx].time, true)) : "");
      if(g_trig.state == 1)       l3 = StringFormat("ABSENT - %s | a VOIR : cassure en cloture %s %s (dernier %s %s), + bougie de rejet", vis, above, P(g_trig.toBreak), (g_dir > 0 ? "sommet" : "creux"), g_T.name);
      else if(g_trig.state == 2)  l3 = StringFormat("PARTIEL - %s%s | a VOIR : cassure en cloture %s %s", vis, rej, above, P(g_trig.toBreak));
      else if(g_trig.state == -1) l3 = StringFormat("PERIME - %s | cassure %s %s vue il y a %d bougies (> %d)%s | attendre une nouvelle cassure", vis, above, P(g_trig.brkLevel), g_trig.brkIdx, InpTrigMaxAge, rej);
      else                        l3 = StringFormat("VU - %s%s | cassure de structure %s %s (%s, il y a %d bougie(s))%s", vis, rej, above, P(g_trig.brkLevel), ShortDate(g_T.r[g_trig.brkIdx].time, true), g_trig.brkIdx,
                                       (g_trig.retest ? StringFormat(" | retest fait (%s, il y a %d bougie(s))", ShortDate(g_T.r[g_trig.retIdx].time, true), g_trig.retIdx) : " | retest du niveau attendu"));
      if(g_trig.state >= 3 && needRej)   l3 += " | INCOMPLET (contrarian) : bougie de rejet obligatoire non vue";
      if(g_trig.state >= 3 && needSweep) l3 += " | INCOMPLET (contrarian) : fausse cassure de la zone obligatoire non vue";
   }
   AddLine(StringFormat("3. DECLENCHEUR %s : %s", g_T.name, l3));

   //--- ETAPE 4 : PLAN
   BuildPlan(g_dir, g_z1, g_trig, bid, ask, g_plan);
   if(!g_plan.valid) AddLine("4. PLAN : non calculable");
   else
   {
      string ordre = (g_dir > 0 ? "BUY LIMIT" : "SELL LIMIT");
      string l4 = StringFormat("%s %s (%s) | prix a %s de l'entree | stop %s (risque %s + spread) | ", ordre, P(g_plan.entry),
                  (g_plan.projected ? "PROJETE au bord de la zone : sans declencheur = pas d'entree" : "retest de la cassure " + g_T.name),
                  Dist(bid - g_plan.entry), P(g_plan.sl), Dist(g_plan.entry - g_plan.sl));
      if(g_plan.tp1 > 0) l4 += StringFormat("cible 1 %s [%s] R:R 1:%.1f | ", P(g_plan.tp1), g_plan.tp1Tag, g_plan.rr1); else l4 += "cible 1 - | ";
      if(g_plan.tp2 > 0) l4 += StringFormat("cible 2 %s [%s] R:R 1:%.1f | ", P(g_plan.tp2), g_plan.tp2Tag, g_plan.rr2); else l4 += "cible 2 - | ";
      l4 += StringFormat("lots %s (%.2f%%%s)%s", DoubleToString(g_plan.lots, g_plan.volDigits), (g_plan.riskReal > 0 ? g_plan.riskReal : EffRisk()), (g_contra ? " contrarian" : ""),
            (StringLen(g_plan.lotWarn) > 0 ? " [" + g_plan.lotWarn + "]" : ""));
      if(g_plan.obstacle > 0) l4 += " | obstacle " + P(g_plan.obstacle);
      if(g_plan.refused) l4 += " | REFUSE : " + g_plan.refusal;
      AddLine("4. PLAN " + side + " : " + l4);
   }

   //--- ETAPE 5 : INVALIDATION
   double inv = (g_dir > 0 ? g_z1.lo : g_z1.hi);
   if(!g_contra)
   {
      string invB = (g_dir > 0 ? (loS >= 0 ? P(g_B.st[loS].price) : "-") : (hiS >= 0 ? P(g_B.st[hiS].price) : "-"));
      AddLine(StringFormat("5. INVALIDATION : cloture %s %s %s | SI cloture %s %s %s ALORS scenario %s annule -> %s | biais %s annule si cloture %s %s %s (contre-tendance : pas de trade)",
              g_Z.name, (g_dir > 0 ? "sous" : "au-dessus de"), P(inv), g_Z.name, (g_dir > 0 ? "<" : ">"), P(inv), side,
              (g_z2.valid ? "attendre la zone alternative " + P(g_z2.lo) + " - " + P(g_z2.hi) : "aucune zone de repli, attendre une nouvelle structure " + g_Z.name),
              g_B.name, g_B.name, (g_dir > 0 ? "sous" : "au-dessus de"), invB));
   }
   else
   {
      //--- contrarian : le bord cede en cloture TF zone = scenario annule ;
      //    le bord cede en cloture TF biais = EXPANSION, on suit la tendance
      double bord = (g_dir > 0 ? fLo : fHi);
      AddLine(StringFormat("5. INVALIDATION : cloture %s %s %s | SI cloture %s %s %s ALORS scenario %s annule -> %s | SI cloture %s %s %s ALORS EXPANSION %s : contrarian interdit, suivre la tendance %s",
              g_Z.name, (g_dir > 0 ? "sous" : "au-dessus de"), P(inv), g_Z.name, (g_dir > 0 ? "<" : ">"), P(inv), side,
              (g_z2.valid ? "attendre la zone alternative " + P(g_z2.lo) + " - " + P(g_z2.hi) : "aucune zone de repli, attendre un nouveau bord " + g_B.name),
              g_B.name, (g_dir > 0 ? "sous" : "au-dessus de"), P(bord), (g_dir > 0 ? "baissiere" : "haussiere"), (g_dir > 0 ? "SHORT" : "LONG")));
   }

   //--- VERDICT : raison principale, puis raisons secondaires (chaque
   //    blocage est dit, pas seulement le premier)
   string why[]; int nw = 0;
   if(g_mid)                     { ArrayResize(why, nw+1); why[nw++] = StringFormat("prix a %.0f%% de la fourchette %s (milieu %.0f-%.0f%%)", pct, g_B.name, InpMidLo, InpMidHi); }
   if(farZone)                   { ArrayResize(why, nw+1); why[nw++] = StringFormat("zone a %s (hors de portee, > %.0f x amplitude %s)", Dist(g_z1.dist), InpZoneMaxDist, g_Z.name); }
   if(!g_trig.touched)           { ArrayResize(why, nw+1); why[nw++] = StringFormat("zone %s - %s non touchee (a %s)", P(g_z1.lo), P(g_z1.hi), Dist(g_z1.dist)); }
   else if(g_trig.state == -1)   { ArrayResize(why, nw+1); why[nw++] = "declencheur PERIME, nouvelle cassure " + g_T.name + " requise"; }
   else if(g_trig.state < 3)     { ArrayResize(why, nw+1); why[nw++] = StringFormat("%scassure %s %s %s non vue", (g_trig.state == 2 ? "rejet vu, " : ""), g_T.name, above, P(g_trig.toBreak)); }
   if(g_trig.touched && needRej)   { ArrayResize(why, nw+1); why[nw++] = "contrarian : bougie de rejet obligatoire non vue dans la zone"; }
   if(g_trig.touched && needSweep) { ArrayResize(why, nw+1); why[nw++] = "contrarian : fausse cassure de la zone obligatoire non vue"; }
   if(!g_plan.valid)             { ArrayResize(why, nw+1); why[nw++] = "plan non calculable"; }
   else if(g_plan.refused)       { ArrayResize(why, nw+1); why[nw++] = (g_plan.projected ? "plan projete REFUSE : " : "plan REFUSE : ") + g_plan.refusal; }
   if(nw == 0)
      g_verdict = StringFormat("GO %s : %s %s | stop %s | cible 1 %s (1:%.1f) | cible 2 %s%s", side, (g_dir > 0 ? "BUY LIMIT" : "SELL LIMIT"), P(g_plan.entry), P(g_plan.sl), P(g_plan.tp1), g_plan.rr1,
                  (g_plan.tp2 > 0 ? P(g_plan.tp2) + StringFormat(" (1:%.1f)", g_plan.rr2) : "-"), (g_trig.retest ? "" : " | ordre au retest du niveau"));
   else
   {
      string head;
      bool trigDone = (g_trig.state >= 3 && !needRej && !needSweep);
      if(g_plan.valid && g_plan.refused && !g_plan.projected && trigDone)          head = "REFUSE";
      else if(g_mid)                                                                head = "ATTENDRE";
      else if(farZone || !g_trig.touched)                                           head = "ATTENDRE LE PRIX";
      else if(!trigDone)                                                            head = "ATTENDRE LE DECLENCHEUR";
      else                                                                          head = "PAS DE SETUP";
      g_verdict = head + " : " + why[0];
      for(int w = 1; w < nw; w++) g_verdict += " | " + why[w];
   }
   string sym = _Symbol;
   if(StringFind(sym, "Boom") >= 0 && g_dir < 0)  g_verdict += " | BOOM : spikes haussiers programmes, ne jamais tenir contre le spike";
   if(StringFind(sym, "Crash") >= 0 && g_dir > 0) g_verdict += " | CRASH : spikes baissiers programmes, ne jamais tenir contre le spike";
   AddLine("VERDICT : " + g_verdict);
}

//+------------------------------------------------------------------+
//| SORTIES : fichier, Comment, alerte, panneau, objets               |
//+------------------------------------------------------------------+
string EffFileName()
{
   if(!InpFilePerSymbol) return(InpFileName);
   string sym = _Symbol;
   string bad = "\\/:*?\"<>|";
   for(int i = 0; i < StringLen(bad); i++) StringReplace(sym, StringSubstr(bad, i, 1), "-");
   string base = InpFileName;
   int n = StringLen(base);
   if(n > 4 && StringSubstr(base, n-4) == ".txt") return(StringSubstr(base, 0, n-4) + "_" + sym + ".txt");
   return(base + "_" + sym);
}

void WriteFile()
{
   int flags = FILE_WRITE|FILE_TXT|FILE_ANSI;
   if(InpUseCommonFolder) flags |= FILE_COMMON;
   int h = FileOpen(EffFileName(), flags);
   if(h == INVALID_HANDLE){ Print("PROTO v" + PROTO_VER + " : fichier non ouvert, code ", GetLastError()); return; }
   for(int i = 0; i < ArraySize(g_lines); i++) FileWriteString(h, g_lines[i] + "\r\n");
   FileClose(h);
}

void AlertEmit(string msg)
{
   Print(msg);
   if(InpAlertPopup) Alert(msg);
   if(InpAlertSound && StringLen(InpAlertSoundFile) > 0) PlaySound(InpAlertSoundFile);
   if(InpAlertPush)  { if(!SendNotification(msg)) Print("PROTO : push refuse, code ", GetLastError()); }
   if(InpAlertEmail) { if(!SendMail("PROTO " + _Symbol + " : GO", msg)) Print("PROTO : e-mail refuse, code ", GetLastError()); }
}

void AlertUpdate()
{
   if(!InpAlertEnable) return;
   if(StringFind(g_verdict, "GO ") != 0) return;
   string key = StringFormat("%d|%d|%s|%s", g_dir, (g_contra ? 1 : 0), (g_trig.brkIdx >= 0 ? TimeToString(g_T.r[g_trig.brkIdx].time) : ""), P(g_z1.lo));
   if(key == g_lastAlertKey) return;
   g_lastAlertKey = key;
   AlertEmit("PROTO " + _Symbol + " " + g_verdict);
}

//--- panneau
#define COL_BG      C'18,22,32'
#define COL_BORDER  C'80,90,110'
#define COL_HEAD    C'222,227,237'
#define COL_DIM     C'140,146,160'
#define COL_GREEN   C'70,220,140'
#define COL_RED     C'255,95,95'
#define COL_ORANGE  C'255,175,60'
#define COL_YELLOW  C'235,210,80'
#define COL_CYAN    C'95,195,255'

void PObjRect(string name, int x, int y, int w, int h, color bg, color brd)
{
   string nm = PFX + name;
   if(ObjectFind(0, nm) < 0) ObjectCreate(0, nm, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, nm, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, nm, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, nm, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, nm, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, nm, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, nm, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, nm, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, brd);
   ObjectSetInteger(0, nm, OBJPROP_BACK, false);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, nm, OBJPROP_ZORDER, 0);
}

void PObjText(string name, int x, int y, string txt, color clr, int fs)
{
   string nm = PFX + name;
   if(ObjectFind(0, nm) < 0) ObjectCreate(0, nm, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, nm, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, nm, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, nm, OBJPROP_YDISTANCE, y);
   ObjectSetString (0, nm, OBJPROP_TEXT, txt);
   ObjectSetString (0, nm, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, fs);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, nm, OBJPROP_ZORDER, 1);
}

//--- coupe une ligne en morceaux de maxc caracteres, de preference sur
//    " | " (sinon sur un espace). Les suites sont indentees et le
//    separateur de tete est retire.
void WrapLine(string s, int maxc, string &rows[])
{
   string indent = "     ";
   while(StringLen(s) > maxc)
   {
      int cut = -1;
      for(int i = maxc-1; i > 20; i--) if(StringSubstr(s, i, 3) == " | "){ cut = i; break; }
      if(cut < 0) for(int i = maxc-1; i > 20; i--) if(StringSubstr(s, i, 1) == " "){ cut = i; break; }
      if(cut < 0) cut = maxc;
      string piece = StringSubstr(s, 0, cut); StringTrimRight(piece);
      int n = ArraySize(rows); ArrayResize(rows, n+1); rows[n] = piece;
      s = StringSubstr(s, cut); StringTrimLeft(s);
      if(StringSubstr(s, 0, 2) == "| ") s = StringSubstr(s, 2);
      s = indent + s;
   }
   int n = ArraySize(rows); ArrayResize(rows, n+1); rows[n] = s;
}

color LineColor(string s)
{
   if(StringFind(s, "VERDICT") == 0)
   {
      if(StringFind(s, "GO ") >= 0)       return(COL_GREEN);
      if(StringFind(s, "REFUSE") >= 0)    return(COL_RED);
      if(StringFind(s, "PAS DE SETUP") >= 0) return(COL_RED);
      return(COL_ORANGE);
   }
   if(StringFind(s, "1. BIAIS") == 0) return(g_dir > 0 ? COL_GREEN : (g_dir < 0 ? COL_RED : COL_DIM));
   if(StringFind(s, "2. ZONE") == 0)  return(COL_CYAN);
   if(StringFind(s, "3. DECL") == 0)  return((g_trig.state >= 3 && !g_trigMissing) ? COL_GREEN : ((g_trig.state == 2 || g_trigMissing) ? COL_YELLOW : COL_DIM));
   if(StringFind(s, "4. PLAN") == 0)  return(g_plan.refused ? COL_RED : COL_HEAD);
   if(StringFind(s, "5. INVAL") == 0) return(COL_ORANGE);
   if(StringFind(s, "PROTO") == 0)    return(COL_HEAD);
   return(COL_DIM);
}

//--- largeur/hauteur REELLES d'un texte dans la police du panneau
//    (TextGetSize, taille negative = points comme OBJ_LABEL). v2.01 : la
//    largeur devinee a partir du DPI coupait les lignes a droite.
bool TextDims(string s, int fs, int &w, int &h)
{
   uint uw = 0, uh = 0;
   if(!TextSetFont("Consolas", -fs*10)) return(false);
   if(!TextGetSize(s, uw, uh)) return(false);
   w = (int)uw; h = (int)uh;
   return(true);
}

void DrawPanel()
{
   ObjectsDeleteAll(0, PFX + "PNL_");
   if(!InpPanel) return;
   int fs  = MathMax(6, InpPanelFont);
   int dpi = (int)TerminalInfoInteger(TERMINAL_SCREEN_DPI); if(dpi <= 0) dpi = 96;
   int cw  = (int)MathRound(fs*dpi/72.0*0.56); if(cw < 4) cw = 4;
   int lh  = (int)MathRound(fs*dpi/72.0) + 4;
   int mw = 0, mh = 0;
   if(TextDims("0123456789012345678901234567890123456789", fs, mw, mh) && mw > 0)
   { cw = (int)MathCeil(mw/40.0); lh = mh + 4; }
   //--- largeur utile : le panneau doit tenir dans le graphique
   long chartW = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int  maxc   = (int)((chartW - InpPanelX - 70)/cw);
   if(InpPanelWrap > 0) maxc = MathMin(maxc, InpPanelWrap);
   //--- LIMITE MT5 : le texte d'un OBJ_LABEL est tronque a 63 caracteres,
   //    quelle que soit la largeur du panneau (constat v2.01 sur XAUUSD)
   maxc = MathMin(maxc, 63);
   maxc = MathMax(40, maxc);
   string rows[]; color cols[];
   for(int i = 0; i < ArraySize(g_lines); i++)
   {
      string part[]; WrapLine(g_lines[i], maxc, part);
      color c = LineColor(g_lines[i]);
      for(int k = 0; k < ArraySize(part); k++)
      {
         int n = ArraySize(rows); ArrayResize(rows, n+1); ArrayResize(cols, n+1);
         rows[n] = part[k]; cols[n] = c;
      }
   }
   int maxW = 10*cw;
   for(int i = 0; i < ArraySize(rows); i++)
   {
      int tw = StringLen(rows[i])*cw, th = 0;
      if(TextDims(rows[i], fs, tw, th)) {}
      maxW = MathMax(maxW, tw);
   }
   int w = maxW + 16, h = ArraySize(rows)*lh + 12;
   PObjRect("PNL_BG", InpPanelX, InpPanelY, w, h, COL_BG, COL_BORDER);
   for(int i = 0; i < ArraySize(rows); i++)
      PObjText("PNL_L" + IntegerToString(i), InpPanelX + 8, InpPanelY + 6 + i*lh, rows[i], cols[i], fs);
}

void HLine(string name, bool show, double price, color clr, ENUM_LINE_STYLE st, int width, string txt)
{
   string nm = PFX + "OBJ_" + name;
   if(!show || price <= 0){ ObjectDelete(0, nm); return; }
   if(ObjectFind(0, nm) < 0) ObjectCreate(0, nm, OBJ_HLINE, 0, 0, price);
   ObjectSetDouble (0, nm, OBJPROP_PRICE, price);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, nm, OBJPROP_STYLE, st);
   ObjectSetInteger(0, nm, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, nm, OBJPROP_BACK, true);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
   ObjectSetString (0, nm, OBJPROP_TEXT, txt);
}

void ZoneRect(string name, const Zone &z, color clr, datetime tEnd)
{
   string nm = PFX + "OBJ_" + name;
   if(!z.valid){ ObjectDelete(0, nm); return; }
   datetime t0 = (z.t0 > 0 ? z.t0 : tEnd - PeriodSeconds(g_Z.tf)*50);
   if(ObjectFind(0, nm) < 0) ObjectCreate(0, nm, OBJ_RECTANGLE, 0, t0, z.lo, tEnd, z.hi);
   ObjectSetInteger(0, nm, OBJPROP_TIME, 0, t0);
   ObjectSetDouble (0, nm, OBJPROP_PRICE, 0, z.lo);
   ObjectSetInteger(0, nm, OBJPROP_TIME, 1, tEnd);
   ObjectSetDouble (0, nm, OBJPROP_PRICE, 1, z.hi);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, nm, OBJPROP_FILL, true);
   ObjectSetInteger(0, nm, OBJPROP_BACK, true);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
   ObjectSetString (0, nm, OBJPROP_TEXT, name + " " + z.type);
}

void DrawObjects(datetime now)
{
   if(!InpDrawObjects){ ObjectsDeleteAll(0, PFX + "OBJ_"); return; }
   datetime tEnd = now + PeriodSeconds(g_Z.tf)*30;
   //--- contrarian : teinte violette, pour ne jamais confondre avec un plan de tendance
   color zc  = g_contra ? (g_dir > 0 ? C'40,60,100' : C'90,40,90') : (g_dir > 0 ? C'20,70,50' : C'80,30,30');
   color zc2 = C'40,44,56';
   ZoneRect("ZONE",  g_z1, zc,  tEnd);
   ZoneRect("ZALT",  g_z2, zc2, tEnd);
   bool showPlan = (g_plan.valid && g_dir != 0);
   HLine("ENTRY", showPlan, g_plan.entry, (g_plan.projected ? COL_DIM : COL_CYAN), (g_plan.projected ? STYLE_DOT : STYLE_SOLID), 1, "PROTO entree");
   HLine("SL",    showPlan, g_plan.sl,  COL_RED,   STYLE_DASH, 1, "PROTO stop");
   HLine("TP1",   showPlan && g_plan.tp1 > 0, g_plan.tp1, COL_GREEN, STYLE_DASH, 1, "PROTO cible 1");
   HLine("TP2",   showPlan && g_plan.tp2 > 0, g_plan.tp2, COL_GREEN, STYLE_DOT,  1, "PROTO cible 2");
   HLine("FHI",   g_B.ok, g_B.rHi, COL_ORANGE, STYLE_DOT, 1, "PROTO fourchette " + g_B.name + " haut");
   HLine("FLO",   g_B.ok, g_B.rLo, COL_ORANGE, STYLE_DOT, 1, "PROTO fourchette " + g_B.name + " bas");
}

//+------------------------------------------------------------------+
//| PASSE COMPLETE                                                    |
//+------------------------------------------------------------------+
void Run()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   datetime now = TimeCurrent();
   if(bid <= 0) return;
   LoadTF(g_B, RealTF(InpTFBiais), InpSigBiais, bid);
   LoadTF(g_Z, RealTF(InpTFZone),  InpSigZone,  bid);
   LoadTF(g_T, RealTF(InpTFTrig),  InpSigTrig,  bid);
   BuildReport(bid, ask, now);
   WriteFile();
   if(InpShowComment)
   {
      string c = "";
      for(int i = 0; i < ArraySize(g_lines); i++) c += g_lines[i] + "\n";
      Comment(c);
   }
   DrawPanel();
   DrawObjects(now);
   AlertUpdate();
   ChartRedraw();
}

//+------------------------------------------------------------------+
int OnInit()
{
   ENUM_TIMEFRAMES b = RealTF(InpTFBiais), z = RealTF(InpTFZone), t = RealTF(InpTFTrig);
   if(!(PeriodSeconds(b) > PeriodSeconds(z) && PeriodSeconds(z) > PeriodSeconds(t)))
   {
      string msg = StringFormat("PROTO v%s : echelles incoherentes (%s / %s / %s). Il faut BIAIS > ZONE > DECLENCHEUR (ex. D1 / H1 / M15).",
                   PROTO_VER, TFName(b), TFName(z), TFName(t));
      Print(msg); Alert(msg);
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpUpdateSeconds > 0) EventSetTimer(InpUpdateSeconds);
   Run();
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   Comment("");
   ChartRedraw();
}

void OnTimer(){ Run(); }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[],
                const double &open[], const double &high[], const double &low[], const double &close[],
                const long &tick_volume[], const long &volume[], const int &spread[])
{
   static datetime lastBar = 0;
   datetime tb = (datetime)iTime(_Symbol, RealTF(InpTFTrig), 0);
   if(tb != lastBar){ lastBar = tb; Run(); }
   return(rates_total);
}
//+------------------------------------------------------------------+
