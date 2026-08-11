//+------------------------------------------------------------------+
//|                                   SMC_AZBI.mq5      |
//|       Analyse SMART MONEY CONCEPTS Multi-Timeframe (MN1 -> M1)    |
//|       Exporte un fichier TXT interpretable par Claude             |
//|       VERSION 1.04 - plans par ECHELLE et par CLASSE de tendance  |
//+------------------------------------------------------------------+
//  NOUVEAUTES v1.04 (par rapport a v1.03) :
//   [PLAN] Un plan chiffre complet (achat + vente) est desormais
//        produit POUR CHAQUE ECHELLE DE TRAVAIL : MN1, W1, D1, H4.
//        Chaque plan est autonome : il utilise le POI, le dealing
//        range, l'ATR, l'IDM et la position premium/discount de SON
//        propre timeframe. La v1.03 ne produisait qu'un seul couple
//        de plans, bati sur le POI le plus proche parmi D1/H4/H1 -
//        une entree mensuelle et une entree H1 y etaient melangees.
//   [PLAN] Les portes P1 et P5 sont RELATIVES a l'echelle du plan :
//        P1 interroge le TF DIRECTEUR (celui juste au-dessus), P5 les
//        deux TF de declenchement (ceux juste en dessous). Un plan
//        mensuel n'a plus a attendre un CHoCH M15 pour ouvrir P5.
//   [CLASSE] Tendance calculee par CLASSE de poids structurel :
//        MAJOR (MN1/W1/D1), MEDIUM (H4/H1), MINOR (M30/M15/M5/M1),
//        avec detection des CONFLITS internes a une classe. Chaque
//        plan affiche l'alignement des trois classes (information,
//        pas une sixieme porte : les portes restent 5 et binaires).
//   [CIBLES] L'echelle de cibles est alimentee par MN1 et W1 en plus
//        de D1/H4/H1, sans quoi un plan mensuel n'avait aucune
//        liquidite opposee a viser. Le cap structurel est pris sur
//        l'extreme FORT du TF du plan (a defaut, du TF directeur) au
//        lieu du D1 en dur.
//+------------------------------------------------------------------+
//  CORRECTIONS v1.03 (par rapport a v1.02) :
//   [P1] Structure par PULLBACKS VALIDES (protocole 3.1) au lieu de
//        fractales N bougies, puis AGREGATION des swings a sig x ATR
//        (4.0 HTF / 3.5 contexte / 3.0 confirmation / 2.5 entree).
//        Le fractal brut ne sert plus qu'a l'IDM (une echelle dessous).
//   [P1] BOS / CHoCH testes sur TOUS les swings non casses, avec
//        machine d'etat : un CHoCH n'inverse PAS la tendance,
//        l'inversion est actee au premier BOS dans le nouveau sens.
//        Sweeped BOS/CHoCH geres : apres balayage, la cassure exige
//        une cloture au-dela de la MECHE de balayage.
//   [P1] IDM (inducement) calcule + etat balaye / non balaye.
//   [P1] Points FORTS / FAIBLES : on trade depuis le fort, on vise
//        le faible. Les TP sont poses sur les extremes FAIBLES.
//   [P2] Liquidite classee MAJOR / MEDIUM / MINOR, + PMH/PML.
//   [P3] Order blocks : 6 criteres cumulatifs + score
//        (0.35 base / +0.30 imbalance / +0.25 liquidite prise /
//         +0.10 non mitige), seuil exploitable 0.75. OB MITIGE = MORT.
//   [P3] FVG : etat de mitigation reel (CE atteint = mort).
//   [P3] BREAKERS, SCOB/IFC, blocs de propulsion + preseance des POI.
//   [P4] DEALING RANGE STRUCTUREL (hauts/bas NON CASSES) au lieu d'un
//        Donchian 120. Regime EXPANSION detecte -> P4 fermee.
//        OTE 0.62-0.79 mesure sur la JAMBE du range.
//   [P5] TEMPS / KILLZONES : VOLONTAIREMENT SUPPRIME (demande Azbi).
//   [P6] Les 5 PORTES binaires remplacent le score pondere
//        compensatoire (un score additif melangeait M1 et MN1).
//   [P7] Entree au CE. Tampon SL = max(0.15 ATR ; 3 x spread ;
//        stops_level). R:R calcule APRES SPREAD. Espacement des TP
//        = max(1 ATR ; 0.8 x risque), cible ignoree si < 0.9 risque.
//        Taille de position + value_source + controle volume_min.
//   [P8] Verdict mecanique + invalidations ecrites.
//   [BUG] BuildHTFPlan supprime : il passait g_swLo[2] a la fois en
//        support D1 et en borne de SL, ce qui produisait un stop a
//        0.3 ATR de l'entree tout en affichant "SL LARGE" -> R:R faux.
//   [DIV] ATR = Wilder(14) (v1.02 utilisait une moyenne simple du TR,
//        tous les seuils "x ATR" etaient donc decales).
//   [DIV] Prix de reference unique (bid) dans tout le rapport.
//+------------------------------------------------------------------+
//  NON PRODUIT (annonce, protocole 43 : une phase sautee est dite) :
//   - P5 temps / sessions / killzones : retire sur demande.
//   - Rejection blocks (definis sur les hauts/bas de SESSION) : sans
//     objet puisque les sessions sont retirees.
//   - Mitigation blocks : couverts par les breakers et les OB.
//+------------------------------------------------------------------+
#property copyright "SMC AZBI"
#property version   "1.04"
#property description "Analyse Smart Money Concepts multi-timeframe conforme au PROTOCOLE_SMC_ICT. Un plan chiffre par echelle (MN1, W1, D1, H4) et tendance par classe MAJOR / MEDIUM / MINOR."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

//--- Parametres generaux
input string  InpFileName       = "SMC_AZBI.txt"; // Nom du fichier de sortie
input int     InpBars           = 400;   // Nb de bougies analysees par timeframe
input int     InpATRPeriod      = 14;    // Periode ATR (Wilder)
//--- P1 : separation des echelles (sig x ATR, protocole 3.2)
input double  InpSigHTF         = 4.0;   // sig HTF   (D1/W1/MN1)
input double  InpSigContext     = 3.5;   // sig contexte (H4)
input double  InpSigConfirm     = 3.0;   // sig confirmation (H1/M30)
input double  InpSigEntry       = 2.5;   // sig entree (M15/M5/M1)
//--- P2 / P3 : seuils du protocole
input double  InpFVGMinATR      = 0.10;  // FVG minimum (x ATR)
input double  InpEQTolATR       = 0.15;  // Tolerance amas EQH/EQL (x ATR)
input double  InpOBMinScore     = 0.75;  // Score OB exploitable
input int     InpSweepLookback  = 12;    // Bougies scannees pour les sweeps recents
//--- P7 : plan chiffre
input double  InpSLBufferATR    = 0.15;  // Tampon SL (x ATR du TF du POI)
//--- Distance MINIMALE entree->SL, en ATR du TF du plan. Le tampon seul ne
//    suffit pas : un FVG de 7 pips sur D1 + 0.15 ATR donnait un stop de 13
//    pips pour un ATR journalier de 48 - soit 0.27 bougie moyenne. Le stop
//    sautait sur la premiere bougie et gonflait le R:R affiche (16:1) sans
//    rien dire du setup. Un plan doit survivre a une bougie moyenne de SON
//    echelle : c'est la seule justification de ce plancher.
input double  InpSLMinATR       = 1.0;   // Distance SL minimale (x ATR du TF du plan)
//--- Plafond de l'ancrage STRUCTUREL. Le dernier swing non casse qui protege
//    une zone peut se trouver tres loin quand le TF compte peu de swings
//    (EURUSD D1 : 18 swings, le haut non casse le plus proche du POI de vente
//    etait a 100 pips au-dessus). Au-dela de ce plafond, l'ancrage n'est plus
//    un stop, c'est un autre trade : on retombe sur le bord du POI + plancher.
input double  InpSLMaxATR       = 2.0;   // Ancrage structurel maximal (x ATR du TF du plan)
//--- Largeur minimale d'un POI, en multiples de spread. On ne peut pas entrer
//    "au milieu" d'une zone plus fine que le cout d'entree.
input double  InpPOIMinSpread   = 2.0;   // Largeur POI minimale (x spread)
input double  InpRiskPercent    = 1.0;   // Risque par trade (%)
input double  InpMinRR          = 2.0;   // R:R plancher (apres spread)
input double  InpDayLossMax     = 3.0;   // Perte journaliere max en % (9.5) = plafond du risque reel
//--- Divers
input int     InpMinBars        = 60;    // Minimum de bougies exploitables
input int     InpMinBarsHTF     = 40;    // Minimum sur W1 / MN1
input bool    InpAddConfluence  = true;  // Zones de confluence multi-TF
input bool    InpAddTradePlan   = true;  // Plan de trade SMC
input int     InpUpdateSeconds  = 15;    // Frequence de mise a jour (secondes)
input bool    InpUpdateOnNewBar = true;  // Mise a jour a chaque nouvelle bougie M1
input bool    InpUseCommonFolder= false; // Enregistrer dans le dossier commun
input bool    InpShowComment    = true;  // Afficher un resume sur le graphique

//--- Timeframes analyses (du plus grand au plus petit)
#define TFCOUNT 9
#define IDX_MN1 0
#define IDX_W1  1
#define IDX_D1  2
#define IDX_H4  3
#define IDX_H1  4
#define IDX_M30 5
#define IDX_M15 6
#define IDX_M5  7
#define IDX_M1  8

ENUM_TIMEFRAMES g_tfs[TFCOUNT]     = {PERIOD_MN1,PERIOD_W1,PERIOD_D1,PERIOD_H4,PERIOD_H1,PERIOD_M30,PERIOD_M15,PERIOD_M5,PERIOD_M1};
string          g_tfNames[TFCOUNT] = {"MN1","W1","D1","H4","H1","M30","M15","M5","M1"};

//--- CLASSES de poids structurel (protocole 4). Une classe regroupe les
//    echelles qui portent le meme poids : une cassure D1 et une cassure MN1
//    parlent du meme marche, une cassure M5 n'engage qu'un declencheur.
#define CLS_MAJOR  0
#define CLS_MEDIUM 1
#define CLS_MINOR  2
#define CLSCOUNT   3

//--- ECHELLES DE PLAN. Un plan complet est produit par echelle, avec ses
//    propres references : le TF DIRECTEUR ouvre la porte P1 (biais), les deux
//    TF de DECLENCHEMENT ouvrent la porte P5 (confirmation). Exiger un CHoCH
//    M15 pour valider une entree mensuelle n'avait aucun sens : le
//    declencheur doit vivre une a deux echelles sous le plan, pas six.
#define PLANCOUNT 4
//                            MN1      W1       D1       H4
int g_planTF  [PLANCOUNT] = {IDX_MN1, IDX_W1,  IDX_D1,  IDX_H4 };
int g_planBias[PLANCOUNT] = {IDX_MN1, IDX_MN1, IDX_W1,  IDX_D1 };  // P1
int g_planC1  [PLANCOUNT] = {IDX_D1,  IDX_H4,  IDX_H4,  IDX_H1 };  // P5, 1er choix
int g_planC2  [PLANCOUNT] = {IDX_H4,  IDX_H1,  IDX_H1,  IDX_M15};  // P5, repli

//--- tendance de chaque classe, calculee une fois par rapport
int g_clsTrend[CLSCOUNT];

//--- Fenetre (en bougies) pendant laquelle un balayage reste "recent"
#define SWEEP_WINDOW 10
//--- Densite cible des swings structurels (protocole 3.2)
#define DENS_MIN 15.0
#define DENS_MAX 25.0
//--- Bande de DECLENCHEMENT du recalibrage, volontairement plus large que la
//    cible : sans cette hysteresis, une derive de 1 % de l'ATR fait entrer ou
//    sortir la boucle et le dealing range saute de plusieurs dizaines de pips
//    d'un rafraichissement a l'autre, sans que le marche ait bouge.
#define DENS_TRIG_MIN 12.0
#define DENS_TRIG_MAX 30.0
//--- Pas fin : x1.25 depassait systematiquement la bande cible
#define DENS_STEP_UP   1.12
#define DENS_STEP_DOWN 0.90

//--- Types de POI (ordre de preseance : breaker > SCOB > FVG > OB)
#define POI_OB   0
#define POI_FVG  1
#define POI_BRK  2
#define POI_SCOB 3

//+------------------------------------------------------------------+
//| Structures                                                        |
//+------------------------------------------------------------------+
struct Swing
{
   int    idx;        // index serie de la bougie du swing
   double price;      // extreme du swing
   double effPrice;   // extreme effectif (deplace par un balayage)
   bool   isHigh;
   bool   broken;     // casse en cloture de corps
   bool   swept;      // balaye (meche) sans reprise
   bool   strong;     // a casse la structure -> FORT
   int    brkIdx;
};

struct SBreak
{
   int    idx;
   int    dir;        // +1 haussier, -1 baissier
   double level;
   bool   afterSweep;
   string label;      // "BOS" ou "CHoCH"
};

struct Zone
{
   bool   valid;
   int    type;       // POI_*
   int    dir;        // +1 demande, -1 offre
   double lo, hi, ce;
   int    idx;
   double score;
   bool   imb;        // critere 2 : imbalance
   bool   liqTaken;   // critere 1 : liquidite prise par la bougie
   bool   mitig;      // critere 4 : mitige (= mort)
   bool   sBreak;     // critere 3 : cassure de structure par l'impulsion
   bool   posOK;      // critere 5 : premium/discount
   bool   liqBehind;  // critere 6 : liquidite derriere
   bool   prop;       // bloc de propulsion (chevauche un OB de meme sens)
};

struct TFInfo
{
   bool   ok;
   int    bars;
   double atr;
   double sig;
   int    nSwings;
   int    trend;            // +1 / -1 / 0
   string lastEvent;
   int    lastEventDir;
   int    lastEventAge;
   double lastEventLevel;
   bool   lastEventSweep;
   double rangeHi, rangeLo, eq, pos;
   bool   expansion;
   double oteBuyLo, oteBuyHi, oteSellLo, oteSellHi;
   double idm;          // IDM ancre sur le dernier BOS, cote de la tendance (affichage)
   double idmLive;      // IDM courant, encore intact
   bool   idmTaken;
   int    idmDir;
   int    idmAge;
   //--- IDM des DEUX cotes : un plan a contre-tendance a besoin du sien
   double idmUp,  idmDn;
   bool   idmUpTaken, idmDnTaken;
   int    idmUpAge,   idmDnAge;
   double density;      // bougies par swing structurel
   bool   eqhTaken, eqlTaken;
   //--- balayages recents non repris (inducement pris), par cote ; -1 = aucun
   int    swpBuyAge, swpSellAge;
   double swpBuyLvl, swpSellLvl;
   double swHi, swLo;       // derniers swings structurels non casses
   double weakHi, weakLo;   // extremes FAIBLES les plus proches (cibles)
   double strongHi, strongLo;
   //--- extremes structurels PROTECTEURS du POI : dernier bas non casse
   //    sous le POI d'achat, dernier haut non casse au-dessus du POI de
   //    vente. C'est l'ancrage structurel du stop (protocole 9.2) : le SL
   //    se place au-dela de CE point, pas au bord de la zone.
   double protLo, protHi;
   double eqhLvl, eqlLvl;
   int    eqhCnt, eqlCnt;
   string sweeps;
   string scobTxt;
};

//--- Etat global par timeframe
TFInfo g_tf[TFCOUNT];
Zone   g_bullPOI[TFCOUNT];
Zone   g_bearPOI[TFCOUNT];

//--- Confluence
double g_confLvl[];
string g_confTag[];

//--- Echelle de cibles (liquidite opposee). Chaque cible porte l'INDEX du
//    timeframe qui la produit, pas seulement sa classe : filtrer par classe
//    laissait un plan MN1 viser un PDH, puisque MN1, W1 et D1 partagent la
//    classe MAJOR. Sur EURUSD les QUATRE plans d'achat visaient le meme PDH.
//    Le rang de timeframe est la bonne granularite : un plan sur l'echelle k
//    ne vise que des cibles d'echelle k ou superieure (index <= k).
double g_tgtUpLvl[];  string g_tgtUpTag[];  bool g_tgtUpTaken[];  int g_tgtUpTf[];
double g_tgtDnLvl[];  string g_tgtDnTag[];  bool g_tgtDnTaken[];  int g_tgtDnTf[];

//--- Divers
string g_alerts   = "";
double g_pdh=0, g_pdl=0, g_pwh=0, g_pwl=0, g_pmh=0, g_pml=0;
bool   g_synthetic = false;

//+------------------------------------------------------------------+
int OnInit()
{
   if(InpUpdateSeconds > 0)
      EventSetTimer(InpUpdateSeconds);
   WriteAnalysis();
   return(INIT_SUCCEEDED);
}
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
}
//+------------------------------------------------------------------+
void OnTimer()
{
   WriteAnalysis();
}
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
{
   if(InpUpdateOnNewBar)
   {
      static datetime lastBar = 0;
      datetime t = (datetime)iTime(_Symbol, PERIOD_M1, 0);
      if(t != lastBar)
      {
         lastBar = t;
         WriteAnalysis();
      }
   }
   return(rates_total);
}

//+------------------------------------------------------------------+
//| Utilitaires                                                       |
//+------------------------------------------------------------------+
string P(double v){ return(DoubleToString(v,_Digits)); }

double SigForTF(ENUM_TIMEFRAMES tf)
{
   switch(tf)
   {
      case PERIOD_MN1:
      case PERIOD_W1:
      case PERIOD_D1:  return(InpSigHTF);
      case PERIOD_H4:  return(InpSigContext);
      case PERIOD_H1:
      case PERIOD_M30: return(InpSigConfirm);
      default:         return(InpSigEntry);
   }
}

bool IsHTF(ENUM_TIMEFRAMES tf){ return(tf == PERIOD_W1 || tf == PERIOD_MN1); }

//--- ATR de Wilder sur bougies CLOTUREES (invariant I3)
double WilderATR(const MqlRates &r[], int total, int period)
{
   if(period < 2 || total < period+3) return(0.0);
   int i = total-2;                       // premiere bougie disposant d'une precedente
   double sum = 0.0; int cnt = 0;
   for(; i >= 1 && cnt < period; i--)
   {
      double tr = MathMax(r[i].high-r[i].low,
                  MathMax(MathAbs(r[i].high-r[i+1].close), MathAbs(r[i].low-r[i+1].close)));
      sum += tr; cnt++;
   }
   if(cnt < period) return(0.0);
   double atr = sum/period;
   for(; i >= 1; i--)
   {
      double tr = MathMax(r[i].high-r[i].low,
                  MathMax(MathAbs(r[i].high-r[i+1].close), MathAbs(r[i].low-r[i+1].close)));
      atr = (atr*(period-1) + tr)/period;
   }
   return(atr);
}

//+------------------------------------------------------------------+
//| P1.a  Swings par PULLBACK VALIDE (protocole 3.1)                  |
//|  Une correction n'existe que si une bougie prend la liquidite de  |
//|  la bougie precedente. La couleur de la bougie n'entre jamais en  |
//|  compte. La prolongation de l'extreme prime sur le declenchement. |
//+------------------------------------------------------------------+
void PushSwing(Swing &arr[], int idx, double price, bool isHigh)
{
   int n = ArraySize(arr);
   ArrayResize(arr, n+1);
   arr[n].idx      = idx;
   arr[n].price    = price;
   arr[n].effPrice = price;
   arr[n].isHigh   = isHigh;
   arr[n].broken   = false;
   arr[n].swept    = false;
   arr[n].strong   = false;
   arr[n].brkIdx   = -1;
}

void FindPullbackSwings(const MqlRates &r[], int total, Swing &sw[])
{
   ArrayResize(sw,0);
   if(total < 8) return;
   int start = total-1;      // bougie la plus ancienne
   int ext   = start;
   int state = 1;            // 1 = jambe haussiere, -1 = jambe baissiere
   for(int i = start-1; i >= 1; i--)   // i decroissant = on avance dans le temps
   {
      if(state > 0)
      {
         if(r[i].high >= r[ext].high){ ext = i; continue; }
         if(r[i].low  <  r[i+1].low)          // liquidite de la bougie precedente prise
         { PushSwing(sw, ext, r[ext].high, true);  state = -1; ext = i; }
      }
      else
      {
         if(r[i].low <= r[ext].low){ ext = i; continue; }
         if(r[i].high > r[i+1].high)
         { PushSwing(sw, ext, r[ext].low, false); state = 1;  ext = i; }
      }
   }
   //--- protocole 3.1 : le premier swing de la serie est ecarte
   int ns = ArraySize(sw);
   if(ns > 1){ for(int q = 0; q < ns-1; q++) sw[q] = sw[q+1]; ArrayResize(sw, ns-1); }
   else ArrayResize(sw,0);
}

//+------------------------------------------------------------------+
//| P1.b  Agregation : un swing est STRUCTUREL si son amplitude       |
//|       atteint sig x ATR. Les swings de meme nature fusionnent     |
//|       sur leur extreme (protocole 3.2).                           |
//+------------------------------------------------------------------+
void AggregateSwings(const Swing &fr[], double thr, Swing &st[])
{
   ArrayResize(st,0);
   int n = ArraySize(fr);
   for(int k = 0; k < n; k++)
   {
      int m = ArraySize(st);
      if(m == 0){ PushSwing(st, fr[k].idx, fr[k].price, fr[k].isHigh); continue; }
      if(fr[k].isHigh == st[m-1].isHigh)
      {
         bool plusExtreme = (fr[k].isHigh ? (fr[k].price > st[m-1].price)
                                          : (fr[k].price < st[m-1].price));
         if(plusExtreme)
         { st[m-1].idx = fr[k].idx; st[m-1].price = fr[k].price; st[m-1].effPrice = fr[k].price; }
      }
      else if(thr <= 0.0 || MathAbs(fr[k].price - st[m-1].price) >= thr)
         PushSwing(st, fr[k].idx, fr[k].price, fr[k].isHigh);
   }
}

//+------------------------------------------------------------------+
//| P1.c  Cassures : tous les swings non casses sont testes.          |
//|  I4 : cassure = CLOTURE DE CORPS au-dela. Une meche ne casse      |
//|  rien : elle deplace le niveau a tester sur l'extremite de la     |
//|  meche de balayage (reprise apres sweep, protocole 3.3).          |
//+------------------------------------------------------------------+
void PushBreak(SBreak &arr[], int idx, int dir, double level, bool afterSweep)
{
   int n = ArraySize(arr);
   ArrayResize(arr, n+1);
   arr[n].idx = idx; arr[n].dir = dir; arr[n].level = level;
   arr[n].afterSweep = afterSweep; arr[n].label = "";
}

void ScanStructure(const MqlRates &r[], int total, Swing &st[], SBreak &ev[], int &trend)
{
   ArrayResize(ev,0);
   trend = 0;
   int n = ArraySize(st);

   for(int s = 0; s < n; s++)
   {
      double L = st[s].price;               // niveau du swing : il ne bouge JAMAIS
      double sweepExt = L;                  // extremite de la sequence de balayage en cours
      int    lastSweep = -1;
      st[s].broken = false; st[s].brkIdx = -1; st[s].strong = false;
      st[s].swept  = false; st[s].effPrice = L;

      for(int j = st[s].idx-1; j >= 1; j--)
      {
         bool bodyBeyond = st[s].isHigh ? (r[j].close > L) : (r[j].close < L);
         bool wickBeyond = st[s].isHigh ? (r[j].high  > L) : (r[j].low   < L);

         if(bodyBeyond)
         {
            //--- cassure confirmee. Si un balayage l'a precedee de peu, le
            //    point de structure est decale sur la bougie de balayage
            //    (protocole 3.3) - mais le balayage n'a JAMAIS releve le
            //    niveau a franchir : une meche ne cree pas d'obstacle.
            bool after = (lastSweep >= 0 && (lastSweep - j) <= SWEEP_WINDOW);
            PushBreak(ev, j, (st[s].isHigh ? 1 : -1), L, after);
            st[s].broken   = true;
            st[s].brkIdx   = j;
            st[s].effPrice = (after ? sweepExt : L);
            break;
         }
         if(wickBeyond)
         {
            //--- nouvelle sequence de balayage si la precedente est loin
            if(lastSweep < 0 || (lastSweep - j) > SWEEP_WINDOW)
               sweepExt = (st[s].isHigh ? r[j].high : r[j].low);
            else
               sweepExt = st[s].isHigh ? MathMax(sweepExt, r[j].high) : MathMin(sweepExt, r[j].low);
            lastSweep   = j;
            st[s].swept = true;
         }
      }
      if(st[s].broken) st[s].swept = false;      // balaye puis repris : ce n'est plus un balayage ouvert
      else if(st[s].swept) st[s].effPrice = sweepExt;
   }

   //--- ordre chronologique (index serie decroissant)
   int m = ArraySize(ev);
   for(int a = 0; a < m-1; a++)
      for(int b = a+1; b < m; b++)
         if(ev[b].idx > ev[a].idx){ SBreak t = ev[a]; ev[a] = ev[b]; ev[b] = t; }

   //--- machine BOS / CHoCH : un CHoCH n'inverse pas la tendance,
   //    l'inversion est actee au premier BOS dans le nouveau sens.
   int pending = 0;
   for(int e = 0; e < m; e++)
   {
      int d = ev[e].dir;
      if(trend == 0)        { ev[e].label = "BOS";   trend = d; pending = 0; }
      else if(d == trend)   { ev[e].label = "BOS";   pending = 0; }
      else if(pending == d) { ev[e].label = "BOS";   trend = d; pending = 0; }
      else                  { ev[e].label = "CHoCH"; pending = d; }

      //--- FORT / FAIBLE : le swing oppose le plus recent avant la
      //    cassure est celui d'ou part l'impulsion -> il est FORT.
      int best = -1;
      for(int s = 0; s < n; s++)
      {
         if(st[s].isHigh == (d > 0)) continue;      // cassure haussiere -> on cherche un BAS
         if(st[s].idx <= ev[e].idx)  continue;      // doit preceder la cassure
         if(best < 0 || st[s].idx < st[best].idx) best = s;
      }
      if(best >= 0) st[best].strong = true;
   }
}

//+------------------------------------------------------------------+
//| P1.d  IDM : l'inducement vit une echelle SOUS la structure ->     |
//|       dernier swing FRACTAL oppose, et il suit le prix.           |
//+------------------------------------------------------------------+
//  IDM ANCRE : extreme du dernier pullback valide fractal AU MOMENT DU BOS
//  (protocole 3.5). C'est lui que la porte P2 interroge.
//  IDM COURANT : il "suit le prix" - premier fractal oppose encore intact.
void ComputeIDM(const MqlRates &r[], int total, const Swing &fr[], int dir, int anchorIdx,
                double &idm, bool &taken, int &age, double &idmLive)
{
   idm = 0.0; taken = false; age = -1; idmLive = 0.0;
   if(dir == 0) return;
   bool wantHigh = (dir < 0);          // tendance baissiere -> IDM = dernier HAUT fractal
   int n = ArraySize(fr);

   //--- ancrage : dernier fractal oppose FORME AVANT la bougie de cassure
   int anchor = -1;
   for(int k = n-1; k >= 0; k--)
   {
      if(fr[k].isHigh != wantHigh) continue;
      if(anchorIdx > 0 && fr[k].idx <= anchorIdx) continue;   // forme apres la cassure
      anchor = k; break;
   }
   if(anchor < 0)                                             // pas de cassure exploitable
      for(int k = n-1; k >= 0; k--){ if(fr[k].isHigh == wantHigh){ anchor = k; break; } }
   if(anchor < 0) return;

   idm = fr[anchor].price;
   for(int j = fr[anchor].idx-1; j >= 1; j--)
   {
      if(wantHigh  && r[j].high > idm){ taken = true; age = j; break; }
      if(!wantHigh && r[j].low  < idm){ taken = true; age = j; break; }
   }

   //--- IDM courant : le plus recent fractal oppose encore intact
   for(int k = n-1; k >= 0; k--)
   {
      if(fr[k].isHigh != wantHigh) continue;
      double lv = fr[k].price; bool sw = false;
      for(int j = fr[k].idx-1; j >= 1; j--)
      {
         if(wantHigh  && r[j].high > lv){ sw = true; break; }
         if(!wantHigh && r[j].low  < lv){ sw = true; break; }
      }
      if(!sw){ idmLive = lv; break; }
   }
}

//+------------------------------------------------------------------+
//| P4  Dealing range STRUCTUREL (protocole 6) :                      |
//|  plus bas des hauts NON CASSES au-dessus, plus haut des bas       |
//|  NON CASSES en dessous. Sinon -> EXPANSION, P4 fermee.            |
//+------------------------------------------------------------------+
void DealingRange(const Swing &st[], double price, double &rHi, double &rLo, bool &expansion)
{
   rHi = 0.0; rLo = 0.0;
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      if(st[s].broken) continue;
      if(st[s].isHigh && st[s].price > price){ if(rHi == 0.0 || st[s].price < rHi) rHi = st[s].price; }
      if(!st[s].isHigh && st[s].price < price){ if(rLo == 0.0 || st[s].price > rLo) rLo = st[s].price; }
   }
   expansion = (rHi <= 0.0 || rLo <= 0.0);
}
//+------------------------------------------------------------------+
//| P2  Liquidite : amas EQH / EQL a <= 0.15 x ATR                    |
//|     >= 3 swings -> MAJOR, 2 swings -> MEDIUM (protocole 4)        |
//+------------------------------------------------------------------+
void FindLiquidity(const MqlRates &r[], const Swing &fr[], double price, double atr,
                   double &ehLevel, int &ehCount, bool &ehTaken,
                   double &elLevel, int &elCount, bool &elTaken)
{
   ehLevel = 0; ehCount = 0; elLevel = 0; elCount = 0;
   ehTaken = false; elTaken = false;
   int ehYoungest = -1, elYoungest = -1;
   double tol = (atr > 0) ? atr*InpEQTolATR : price*0.0003;
   int n = ArraySize(fr);

   double ehDist = DBL_MAX;
   for(int a = 0; a < n; a++)
   {
      if(!fr[a].isHigh || fr[a].price <= price) continue;
      int cc = 1; double sum = fr[a].price; int young = fr[a].idx;
      for(int b = 0; b < n; b++)
      {
         if(b == a || !fr[b].isHigh) continue;
         if(MathAbs(fr[b].price - fr[a].price) < tol)
         { cc++; sum += fr[b].price; if(fr[b].idx < young) young = fr[b].idx; }
      }
      if(cc >= 2)
      {
         double lvl = sum/cc, dd = lvl-price;
         if(dd > 0 && dd < ehDist){ ehDist = dd; ehLevel = lvl; ehCount = cc; ehYoungest = young; }
      }
   }
   double elDist = DBL_MAX;
   for(int a = 0; a < n; a++)
   {
      if(fr[a].isHigh || fr[a].price >= price) continue;
      int cc = 1; double sum = fr[a].price; int young = fr[a].idx;
      for(int b = 0; b < n; b++)
      {
         if(b == a || fr[b].isHigh) continue;
         if(MathAbs(fr[b].price - fr[a].price) < tol)
         { cc++; sum += fr[b].price; if(fr[b].idx < young) young = fr[b].idx; }
      }
      if(cc >= 2)
      {
         double lvl = sum/cc, dd = price-lvl;
         if(dd > 0 && dd < elDist){ elDist = dd; elLevel = lvl; elCount = cc; elYoungest = young; }
      }
   }
   //--- un amas deja balaye n'est plus un draw on liquidity
   if(ehLevel > 0 && ehYoungest > 0)
      for(int j = ehYoungest-1; j >= 1; j--) if(r[j].high > ehLevel){ ehTaken = true; break; }
   if(elLevel > 0 && elYoungest > 0)
      for(int j = elYoungest-1; j >= 1; j--) if(r[j].low < elLevel){ elTaken = true; break; }
   //--- la bougie en cours compte pour constater une prise (pas pour la structure)
   if(ehLevel > 0 && TouchedToday(ehLevel, true))  ehTaken = true;
   if(elLevel > 0 && TouchedToday(elLevel, false)) elTaken = true;
}

string LiqWeight(int cnt){ return(cnt >= 3 ? "MAJOR" : "MEDIUM"); }

string TFWeightClass(ENUM_TIMEFRAMES tf)
{
   if(tf >= PERIOD_D1) return("MAJOR");     // D1, W1, MN1
   if(tf == PERIOD_H4 || tf == PERIOD_H1) return("MEDIUM");
   return("MINOR");
}

//+------------------------------------------------------------------+
//| CLASSES de tendance : MAJOR / MEDIUM / MINOR                      |
//+------------------------------------------------------------------+
int ClassOfIdx(int k)
{
   ENUM_TIMEFRAMES tf = g_tfs[k];
   if(tf >= PERIOD_D1) return(CLS_MAJOR);                       // MN1, W1, D1
   if(tf == PERIOD_H4 || tf == PERIOD_H1) return(CLS_MEDIUM);   // H4, H1
   return(CLS_MINOR);                                           // M30 -> M1
}

string ClassName(int cls)
{
   if(cls == CLS_MAJOR)  return("MAJOR");
   if(cls == CLS_MEDIUM) return("MEDIUM");
   return("MINOR");
}

string TrendWord(int t){ return(t > 0 ? "HAUSSIERE" : (t < 0 ? "BAISSIERE" : "INDETERMINEE")); }

//  Tendance d'une classe : elle n'existe que si AUCUN de ses timeframes ne la
//  contredit. Deux echelles de meme poids qui pointent en sens opposes ne se
//  moyennent pas - c'est un CONFLIT, et un conflit se lit comme une absence de
//  biais, jamais comme un demi-biais (meme logique que les portes binaires).
int ClassTrend(int cls, int &nBull, int &nBear, int &nFlat)
{
   nBull = 0; nBear = 0; nFlat = 0;
   for(int k = 0; k < TFCOUNT; k++)
   {
      if(!g_tf[k].ok || ClassOfIdx(k) != cls) continue;
      if(g_tf[k].trend > 0)      nBull++;
      else if(g_tf[k].trend < 0) nBear++;
      else                       nFlat++;
   }
   if(nBull > 0 && nBear == 0) return(1);
   if(nBear > 0 && nBull == 0) return(-1);
   return(0);
}

//  Renseigne g_clsTrend et redige le bloc de synthese par classe.
string BuildClassTrends()
{
   string s = "----- TENDANCE PAR CLASSE (poids structurel) -----\n";
   for(int c = 0; c < CLSCOUNT; c++)
   {
      int nb, ns, nf;
      g_clsTrend[c] = ClassTrend(c, nb, ns, nf);
      string tfs = "";
      for(int k = 0; k < TFCOUNT; k++)
      {
         if(ClassOfIdx(k) != c) continue;
         if(tfs != "") tfs += "/";
         tfs += g_tfNames[k];
      }
      string detail = "";
      for(int k = 0; k < TFCOUNT; k++)
      {
         if(ClassOfIdx(k) != c) continue;
         if(detail != "") detail += "  ";
         detail += StringFormat("%s=%s", g_tfNames[k],
                     (!g_tf[k].ok ? "ecarte" :
                       (g_tf[k].trend > 0 ? "haussier" : (g_tf[k].trend < 0 ? "baissier" : "indetermine"))));
      }
      //--- le remplissage se fait sur le libelle ENTIER, parenthese comprise :
      //    padder l'interieur laissait des espaces avant la parenthese fermante.
      string lab = StringFormat("%s (%s)", ClassName(c), tfs);
      s += StringFormat("  %-25s : %-12s [%d haussier(s), %d baissier(s), %d indetermine(s)]%s\n",
             lab, TrendWord(g_clsTrend[c]), nb, ns, nf,
             (g_clsTrend[c] == 0 && nb > 0 && ns > 0 ? "  -> CONFLIT INTERNE : la classe ne donne aucun biais" : ""));
      s += "    " + detail + "\n";
   }
   s += "Lecture : un plan se prend dans le sens de la classe AU-DESSUS de la sienne. Un plan MEDIUM (H4)\n";
   s += "contre la classe MAJOR est une contre-tendance : la porte P1 le dira, et le R:R doit le payer.\n";
   s += "Les echelles MINOR ne portent aucun plan - elles ne servent que de declencheur (porte P5).\n";
   return(s);
}

string ClassAlignLine()
{
   return(StringFormat("MAJOR %s | MEDIUM %s | MINOR %s",
            TrendWord(g_clsTrend[CLS_MAJOR]), TrendWord(g_clsTrend[CLS_MEDIUM]), TrendWord(g_clsTrend[CLS_MINOR])));
}

//+------------------------------------------------------------------+
//| P1.e  Sweeps recents sur les swings structurels non casses        |
//+------------------------------------------------------------------+
string DetectSweeps(const MqlRates &r[], const Swing &st[],
                    int &buyAge, double &buyLvl, int &sellAge, double &sellLvl)
{
   string s = "";
   buyAge = -1; buyLvl = 0; sellAge = -1; sellLvl = 0;
   int n = ArraySize(st);
   int hiAge = -1, loAge = -1, hiK = -1, loK = -1;
   for(int k = 0; k < n; k++)
   {
      if(st[k].broken || !st[k].swept) continue;
      for(int j = 1; j <= InpSweepLookback; j++)
      {
         if(j >= st[k].idx) break;
         if(st[k].isHigh && r[j].high > st[k].price && r[j].close < st[k].price)
         { if(hiAge < 0 || j < hiAge){ hiAge = j; hiK = k; } break; }
         if(!st[k].isHigh && r[j].low < st[k].price && r[j].close > st[k].price)
         { if(loAge < 0 || j < loAge){ loAge = j; loK = k; } break; }
      }
   }
   if(hiK >= 0)
   {
      s += StringFormat("sweep BUY-SIDE sur %s (extremite de meche %s, cloture en deca, il y a %d bougie(s)) ; ",
             P(st[hiK].price), P(st[hiK].effPrice), hiAge);
      buyAge = hiAge; buyLvl = st[hiK].price;
   }
   if(loK >= 0)
   {
      s += StringFormat("sweep SELL-SIDE sur %s (extremite de meche %s, cloture au-dessus, il y a %d bougie(s)) ; ",
             P(st[loK].price), P(st[loK].effPrice), loAge);
      sellAge = loAge; sellLvl = st[loK].price;
   }
   if(s == "") s = "aucun balayage non repris sur les swings structurels";
   return(s);
}

//+------------------------------------------------------------------+
//| P3  Points d'interet                                              |
//+------------------------------------------------------------------+
void ResetZone(Zone &z)
{
   z.valid=false; z.type=POI_OB; z.dir=0; z.lo=0; z.hi=0; z.ce=0; z.idx=0; z.score=0;
   z.imb=false; z.liqTaken=false; z.mitig=false; z.sBreak=false;
   z.posOK=false; z.liqBehind=false; z.prop=false;
}

void PushZone(Zone &arr[], Zone &z)
{
   int n = ArraySize(arr);
   ArrayResize(arr, n+1);
   arr[n] = z;
}

//--- Imbalance dans les 3 fenetres qui suivent la bougie i
//    (protocole 5.1 critere 2 : "sans FVG, avancer de bougie en bougie")
bool HasImbalanceAfter(const MqlRates &r[], int total, int i, int dir, double atr)
{
   double minGap = (atr > 0) ? atr*InpFVGMinATR : 0.0;
   for(int w = 0; w <= 2; w++)
   {
      int a = i-w, c = a-2;
      if(c < 1 || a >= total) continue;
      if(dir > 0 && r[c].low  > r[a].high && (r[c].low  - r[a].high) >= minGap) return(true);
      if(dir < 0 && r[c].high < r[a].low  && (r[a].low  - r[c].high) >= minGap) return(true);
   }
   return(false);
}

//--- Displacement issu de l'OB : cloture de corps au-dela de l'extreme
//    oppose de l'OB dans les 3 bougies qui suivent. Renvoie l'index de
//    la bougie qui acheve le deplacement, -1 sinon.
int DisplacementAfter(const MqlRates &r[], int i, int dir, int maxBars)
{
   for(int w = 1; w <= maxBars; w++)
   {
      int j = i-w;
      if(j < 1) break;
      if(dir < 0)
      {
         if(r[j].close < r[i].low)  return(j);
         if(r[j].close > r[i].high) return(-1);   // le prix repart a la hausse : ce n'est pas un OB baissier
      }
      else
      {
         if(r[j].close > r[i].high) return(j);
         if(r[j].close < r[i].low)  return(-1);
      }
   }
   return(-1);
}

//--- Cassure de structure produite par l'impulsion issue du POI
bool BreakAfter(const SBreak &ev[], int i, int dir, int maxBars)
{
   int m = ArraySize(ev);
   for(int e = 0; e < m; e++)
      if(ev[e].dir == dir && ev[e].idx < i && ev[e].idx >= i-maxBars) return(true);
   return(false);
}

//--- Liquidite derriere le POI (critere 6)
bool LiquidityBehind(const Swing &st[], double level, int dir)
{
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      if(st[s].broken) continue;
      if(dir > 0 && !st[s].isHigh && st[s].price < level) return(true);   // SSL sous un OB haussier
      if(dir < 0 &&  st[s].isHigh && st[s].price > level) return(true);   // BSL au-dessus d'un OB baissier
   }
   return(false);
}

//--- Mitigation : toute re-entree dans la zone tue le POI (protocole 5.1)
bool ZoneMitigated(const MqlRates &r[], int fromIdx, double lo, double hi)
{
   for(int j = fromIdx; j >= 1; j--)
      if(r[j].high >= lo && r[j].low <= hi) return(true);
   return(false);
}

//+------------------------------------------------------------------+
//| Construit tous les POI d'un timeframe                             |
//+------------------------------------------------------------------+
void BuildPOI(const MqlRates &r[], int total, double atr, double price,
              const Swing &st[], const SBreak &ev[], double posPct, bool expansion,
              Zone &zones[])
{
   ArrayResize(zones,0);
   int scanMax = MathMin(total-5, 250);
   double minGap = (atr > 0) ? atr*InpFVGMinATR : 0.0;

   //================= ORDER BLOCKS + BREAKERS =======================
   for(int i = 3; i <= scanMax; i++)
   {
      bool up = (r[i].close > r[i].open);
      bool dn = (r[i].close < r[i].open);

      //--- OB baissier : DERNIERE bougie haussiere avant le displacement baissier
      int dispB = (up && r[i-1].close < r[i-1].open) ? DisplacementAfter(r, i, -1, 3) : -1;
      if(dispB > 0)
      {
         Zone z; ResetZone(z);
         z.type = POI_OB; z.dir = -1; z.idx = i;
         z.lo = r[i].low; z.hi = r[i].high; z.ce = (z.lo+z.hi)/2.0;
         z.liqTaken  = (r[i].high > r[i+1].high);
         z.imb       = HasImbalanceAfter(r, total, i, -1, atr);
         z.sBreak    = BreakAfter(ev, i, -1, 20);
         z.mitig     = ZoneMitigated(r, dispB-1, z.lo, z.hi);
         z.posOK     = (!expansion && posPct > 55.0);
         z.liqBehind = LiquidityBehind(st, z.hi, -1);
         z.score     = 0.35 + (z.imb?0.30:0.0) + (z.liqTaken?0.25:0.0) + (!z.mitig?0.10:0.0);
         z.valid     = true;
         for(int q = 0; q < ArraySize(zones); q++)
            if(zones[q].type == POI_OB && zones[q].dir == -1 &&
               zones[q].lo <= z.hi && zones[q].hi >= z.lo) z.prop = true;
         PushZone(zones, z);

         //--- breaker : OB baissier invalide par une cloture au-dessus
         int fail = -1;
         for(int j = dispB-1; j >= 1; j--) if(r[j].close > z.hi){ fail = j; break; }
         if(fail > 1)
         {
            Zone b; ResetZone(b);
            b.type = POI_BRK; b.dir = 1; b.idx = fail;
            b.lo = z.lo; b.hi = z.hi; b.ce = z.ce;
            b.mitig  = ZoneMitigated(r, fail-1, b.lo, b.hi);
            b.imb    = z.imb; b.liqTaken = z.liqTaken;
            b.sBreak = BreakAfter(ev, fail+1, b.dir, 20);   // la faillite de l'OB casse la structure
            b.posOK = (!expansion && posPct < 45.0);
            b.liqBehind = LiquidityBehind(st, b.lo, 1);
            b.score = 0.35 + (b.imb?0.30:0.0) + (b.liqTaken?0.25:0.0) + (!b.mitig?0.10:0.0);
            b.valid = true;
            PushZone(zones, b);
         }
      }

      //--- OB haussier : DERNIERE bougie baissiere avant le displacement haussier
      int dispH = (dn && r[i-1].close > r[i-1].open) ? DisplacementAfter(r, i, 1, 3) : -1;
      if(dispH > 0)
      {
         Zone z; ResetZone(z);
         z.type = POI_OB; z.dir = 1; z.idx = i;
         z.lo = r[i].low; z.hi = r[i].high; z.ce = (z.lo+z.hi)/2.0;
         z.liqTaken  = (r[i].low < r[i+1].low);
         z.imb       = HasImbalanceAfter(r, total, i, 1, atr);
         z.sBreak    = BreakAfter(ev, i, 1, 20);
         z.mitig     = ZoneMitigated(r, dispH-1, z.lo, z.hi);
         z.posOK     = (!expansion && posPct < 45.0);
         z.liqBehind = LiquidityBehind(st, z.lo, 1);
         z.score     = 0.35 + (z.imb?0.30:0.0) + (z.liqTaken?0.25:0.0) + (!z.mitig?0.10:0.0);
         z.valid     = true;
         for(int q = 0; q < ArraySize(zones); q++)
            if(zones[q].type == POI_OB && zones[q].dir == 1 &&
               zones[q].lo <= z.hi && zones[q].hi >= z.lo) z.prop = true;
         PushZone(zones, z);

         int fail = -1;
         for(int j = dispH-1; j >= 1; j--) if(r[j].close < z.lo){ fail = j; break; }
         if(fail > 1)
         {
            Zone b; ResetZone(b);
            b.type = POI_BRK; b.dir = -1; b.idx = fail;
            b.lo = z.lo; b.hi = z.hi; b.ce = z.ce;
            b.mitig  = ZoneMitigated(r, fail-1, b.lo, b.hi);
            b.imb    = z.imb; b.liqTaken = z.liqTaken;
            b.sBreak = BreakAfter(ev, fail+1, b.dir, 20);   // la faillite de l'OB casse la structure
            b.posOK = (!expansion && posPct > 55.0);
            b.liqBehind = LiquidityBehind(st, b.hi, -1);
            b.score = 0.35 + (b.imb?0.30:0.0) + (b.liqTaken?0.25:0.0) + (!b.mitig?0.10:0.0);
            b.valid = true;
            PushZone(zones, b);
         }
      }
   }

   //================= FVG (mitigation reelle : CE = mort) ===========
   for(int i = 2; i <= MathMin(total-2, 250); i++)
   {
      //--- haussier : low[recent] > high[ancien]
      if(r[i+1].high < r[i-1].low && (r[i-1].low - r[i+1].high) >= minGap)
      {
         Zone z; ResetZone(z);
         z.type = POI_FVG; z.dir = 1; z.idx = i-1;
         z.lo = r[i+1].high; z.hi = r[i-1].low; z.ce = (z.lo+z.hi)/2.0;
         z.imb = true;
         for(int j = i-2; j >= 1; j--) if(r[j].low <= z.ce){ z.mitig = true; break; }
         z.posOK     = (!expansion && posPct < 45.0);
         z.liqBehind = LiquidityBehind(st, z.lo, 1);
         z.sBreak    = BreakAfter(ev, i, 1, 20);
         z.score     = 1.0;
         z.valid     = true;
         PushZone(zones, z);
      }
      //--- baissier : high[recent] < low[ancien]
      if(r[i+1].low > r[i-1].high && (r[i+1].low - r[i-1].high) >= minGap)
      {
         Zone z; ResetZone(z);
         z.type = POI_FVG; z.dir = -1; z.idx = i-1;
         z.lo = r[i-1].high; z.hi = r[i+1].low; z.ce = (z.lo+z.hi)/2.0;
         z.imb = true;
         for(int j = i-2; j >= 1; j--) if(r[j].high >= z.ce){ z.mitig = true; break; }
         z.posOK     = (!expansion && posPct > 55.0);
         z.liqBehind = LiquidityBehind(st, z.hi, -1);
         z.sBreak    = BreakAfter(ev, i, -1, 20);
         z.score     = 1.0;
         z.valid     = true;
         PushZone(zones, z);
      }
   }

   //================= SCOB / IFC ====================================
   //  bougie unique qui balaye un swing et cloture au-dela ; sans
   //  imbalance derriere, on ne retient que la MECHE (protocole 5.3)
   int ns = ArraySize(st);
   for(int s = 0; s < ns; s++)
   {
      if(st[s].broken) continue;
      for(int j = st[s].idx-1; j >= 1; j--)
      {
         bool hit = false; Zone z; ResetZone(z);
         if(!st[s].isHigh && r[j].low < st[s].price && r[j].close > st[s].price)
         {
            z.dir = 1; z.lo = r[j].low;
            z.hi = HasImbalanceAfter(r, total, j, 1, atr) ? r[j].high : MathMin(r[j].open, r[j].close);
            z.imb = HasImbalanceAfter(r, total, j, 1, atr);
            hit = true;
         }
         else if(st[s].isHigh && r[j].high > st[s].price && r[j].close < st[s].price)
         {
            z.dir = -1; z.hi = r[j].high;
            z.lo = HasImbalanceAfter(r, total, j, -1, atr) ? r[j].low : MathMax(r[j].open, r[j].close);
            z.imb = HasImbalanceAfter(r, total, j, -1, atr);
            hit = true;
         }
         if(!hit) continue;
         if(j > 60) break;                       // SCOB trop ancien
         z.type = POI_SCOB; z.idx = j; z.ce = (z.lo+z.hi)/2.0;
         z.liqTaken = true;                      // par construction : il balaye
         z.mitig    = ZoneMitigated(r, j-1, z.lo, z.hi);
         z.sBreak   = BreakAfter(ev, j, z.dir, 20);
         z.posOK    = (!expansion && ((z.dir > 0 && posPct < 45.0) || (z.dir < 0 && posPct > 55.0)));
         z.liqBehind= LiquidityBehind(st, (z.dir > 0 ? z.lo : z.hi), z.dir);
         z.score    = 0.35 + (z.imb?0.30:0.0) + 0.25 + (!z.mitig?0.10:0.0);
         z.valid    = true;
         PushZone(zones, z);
         break;
      }
   }
}

//+------------------------------------------------------------------+
//| Selection du POI : validite protocolaire, puis preseance en cas   |
//| de chevauchement (breaker > SCOB > FVG > OB), puis proximite      |
//+------------------------------------------------------------------+
int PoiRank(int type)
{
   if(type == POI_BRK)  return(3);
   if(type == POI_SCOB) return(2);
   if(type == POI_FVG)  return(1);
   return(0);
}

string PoiName(int type)
{
   if(type == POI_BRK)  return("Breaker");
   if(type == POI_SCOB) return("SCOB/IFC");
   if(type == POI_FVG)  return("FVG");
   return("Order Block");
}

bool PoiUsable(const Zone &z)
{
   if(!z.valid) return(false);
   if(z.mitig)  return(false);                       // un POI mitige est mort
   if(z.type == POI_OB && (z.score < InpOBMinScore || !z.imb)) return(false);
   //--- le SCOB/IFC vaut bloc a lui seul (protocole 5.3) : pas de seuil de
   //    score. Sans imbalance il reste exploitable, mais la porte P3 le
   //    signalera ferme.
   return(true);
}

//--- POI de PREMIER RANG : imbalance presente et score exploitable.
//    Le protocole 5.1 interdit de batir un plan sur un POI < 0.75.
bool FirstRank(const Zone &z){ return(z.imb && z.score >= InpOBMinScore); }

bool SelectPOI(const Zone &zones[], int dir, double price, Zone &out)
{
   ResetZone(out);
   int n = ArraySize(zones), best = -1;
   //--- passe 1 : premier rang uniquement, le plus proche.
   //    passe 2 (seulement si la premiere ne donne rien) : second rang.
   for(int pass = 0; pass < 2 && best < 0; pass++)
   {
      double bestD = DBL_MAX;
      for(int k = 0; k < n; k++)
      {
         if(zones[k].dir != dir || !PoiUsable(zones[k])) continue;
         if(pass == 0 && !FirstRank(zones[k])) continue;
         if(dir > 0 && zones[k].ce >= price) continue;   // POI de demande : sous le prix
         if(dir < 0 && zones[k].ce <= price) continue;   // POI d'offre   : au-dessus
         double d = MathAbs(zones[k].ce - price);
         if(d < bestD){ bestD = d; best = k; }
      }
   }
   if(best < 0) return(false);
   //--- preseance sur les POI qui se superposent au retenu
   for(int k = 0; k < n; k++)
   {
      if(k == best || zones[k].dir != dir || !PoiUsable(zones[k])) continue;
      if(FirstRank(zones[best]) && !FirstRank(zones[k])) continue;   // ne jamais degrader la qualite
      if(zones[k].lo <= zones[best].hi && zones[k].hi >= zones[best].lo &&
         PoiRank(zones[k].type) > PoiRank(zones[best].type)) best = k;
   }
   out = zones[best];
   return(true);
}
//+------------------------------------------------------------------+
//| Confluence et cibles                                              |
//+------------------------------------------------------------------+
void PushConf(double lvl, string tag)
{
   if(lvl <= 0) return;
   int n = ArraySize(g_confLvl);
   ArrayResize(g_confLvl, n+1); ArrayResize(g_confTag, n+1);
   g_confLvl[n] = lvl; g_confTag[n] = tag;
}

//  Un niveau touche par la bougie EN COURS est bel et bien pris : la regle
//  I3 interdit d'en faire un point de structure, pas de constater que le
//  prix y a echange. Sans ce test, D1 declare "intacte" une liquidite que
//  H1 voit balayee dans la meme minute.
bool TouchedToday(double lvl, bool above)
{
   double h = iHigh(_Symbol, PERIOD_D1, 0), l = iLow(_Symbol, PERIOD_D1, 0);
   if(above) return(h > 0 && h > lvl);
   return(l > 0 && l < lvl);
}

//  Etat d'un draw on liquidity pour l'affichage, en tenant compte de la
//  bougie EN COURS de sa periode (un PDH depasse par le haut du jour n'est
//  plus "non pris", meme si aucune bougie D1 n'a cloture).
string DrawState(double lvl, bool above, double price, ENUM_TIMEFRAMES tf)
{
   if(above)
   {
      if(lvl <= price) return("(deja prise / sous le prix)");
      double h = iHigh(_Symbol, tf, 0);
      if(h > 0 && h > lvl) return("-> au-dessus, mais DEJA BALAYEE par la periode en cours (plus un aimant)");
      return("-> BSL au-dessus (non prise)");
   }
   if(lvl >= price) return("(deja prise / au-dessus du prix)");
   double l = iLow(_Symbol, tf, 0);
   if(l > 0 && l < lvl) return("-> en dessous, mais DEJA BALAYEE par la periode en cours (plus un aimant)");
   return("-> SSL en dessous (non prise)");
}

void PushTgtUp(double lvl, string tag, bool taken, int tfIdx)
{
   if(lvl <= 0) return;
   if(TouchedToday(lvl, true)) taken = true;
   //--- doublon : on garde l'echelle la PLUS GRANDE (index le plus bas), sinon
   //    l'ordre d'insertion decide seul du poids d'un niveau partage.
   for(int i = 0; i < ArraySize(g_tgtUpLvl); i++)
      if(MathAbs(g_tgtUpLvl[i]-lvl) < _Point)
      {
         if(tfIdx < g_tgtUpTf[i]){ g_tgtUpTf[i] = tfIdx; g_tgtUpTag[i] = tag; }
         return;
      }
   int n = ArraySize(g_tgtUpLvl);
   ArrayResize(g_tgtUpLvl, n+1); ArrayResize(g_tgtUpTag, n+1);
   ArrayResize(g_tgtUpTaken, n+1); ArrayResize(g_tgtUpTf, n+1);
   g_tgtUpLvl[n] = lvl; g_tgtUpTag[n] = tag; g_tgtUpTaken[n] = taken; g_tgtUpTf[n] = tfIdx;
}

void PushTgtDn(double lvl, string tag, bool taken, int tfIdx)
{
   if(lvl <= 0) return;
   if(TouchedToday(lvl, false)) taken = true;
   for(int i = 0; i < ArraySize(g_tgtDnLvl); i++)
      if(MathAbs(g_tgtDnLvl[i]-lvl) < _Point)
      {
         if(tfIdx < g_tgtDnTf[i]){ g_tgtDnTf[i] = tfIdx; g_tgtDnTag[i] = tag; }
         return;
      }
   int n = ArraySize(g_tgtDnLvl);
   ArrayResize(g_tgtDnLvl, n+1); ArrayResize(g_tgtDnTag, n+1);
   ArrayResize(g_tgtDnTaken, n+1); ArrayResize(g_tgtDnTf, n+1);
   g_tgtDnLvl[n] = lvl; g_tgtDnTag[n] = tag; g_tgtDnTaken[n] = taken; g_tgtDnTf[n] = tfIdx;
}

int CountTokens(string s)
{
   int c = 0; bool inWord = false;
   for(int i = 0; i < StringLen(s); i++)
   {
      ushort ch = StringGetCharacter(s, i);
      if(ch == ' ') inWord = false;
      else if(!inWord){ inWord = true; c++; }
   }
   return(c);
}

string BuildConfluence(double price, double atrRef)
{
   int n = ArraySize(g_confLvl);
   if(n < 2) return("Aucune zone de confluence detectee (pas assez de niveaux).\n");

   int idx[]; ArrayResize(idx, n);
   for(int i = 0; i < n; i++) idx[i] = i;
   for(int a = 0; a < n-1; a++)
      for(int b = a+1; b < n; b++)
         if(g_confLvl[idx[b]] < g_confLvl[idx[a]]){ int t = idx[a]; idx[a] = idx[b]; idx[b] = t; }

   double thr = (atrRef > 0) ? atrRef*0.5 : price*0.0008;
   if(thr <= 0) thr = _Point*50;

   string out = ""; int zones = 0, i = 0;
   while(i < n)
   {
      int j = i; double sum = g_confLvl[idx[i]]; int cnt = 1;
      string tfs = " " + g_confTag[idx[i]] + " ";
      //--- borne mesuree depuis le DEBUT de l'amas (pas de derive en chaine)
      while(j+1 < n && (g_confLvl[idx[j+1]] - g_confLvl[idx[i]]) <= thr)
      {
         j++; sum += g_confLvl[idx[j]]; cnt++;
         if(StringFind(tfs, " "+g_confTag[idx[j]]+" ") < 0) tfs += g_confTag[idx[j]] + " ";
      }
      if(CountTokens(tfs) >= 2)
      {
         zones++;
         double center = sum/cnt, dist = center - price;
         out += StringFormat("  Zone %d : ~%s  (%d niveaux / %d etiquettes :%s)  dist %s%s\n",
                  zones, P(center), cnt, CountTokens(tfs), tfs, (dist>=0?"+":""), P(dist));
      }
      i = j+1;
   }
   if(zones == 0) out = "Aucune zone de confluence multi-TF significative (seuil 0.5 x ATR H1).\n";
   return(out);
}

//+------------------------------------------------------------------+
//| Liquidite de reference : PDH/PDL, PWH/PWL, PMH/PML (MAJOR)        |
//+------------------------------------------------------------------+
string DailyContext(double price)
{
   string s = "----- LIQUIDITE DE REFERENCE (draw on liquidity, poids MAJOR) -----\n";
   MqlRates d[]; ArraySetAsSeries(d,true);
   if(CopyRates(_Symbol, PERIOD_D1, 0, 3, d) >= 2)
   {
      g_pdh = d[1].high; g_pdl = d[1].low;
      s += StringFormat("Jour en cours  -> Open:%s  High:%s  Low:%s\n", P(d[0].open), P(d[0].high), P(d[0].low));
      s += StringFormat("PDH %s  %s\n", P(g_pdh), DrawState(g_pdh, true,  price, PERIOD_D1));
      s += StringFormat("PDL %s  %s\n", P(g_pdl), DrawState(g_pdl, false, price, PERIOD_D1));
   }
   MqlRates w[]; ArraySetAsSeries(w,true);
   if(CopyRates(_Symbol, PERIOD_W1, 0, 3, w) >= 2)
   {
      g_pwh = w[1].high; g_pwl = w[1].low;
      s += StringFormat("PWH %s  %s\n", P(g_pwh), DrawState(g_pwh, true,  price, PERIOD_W1));
      s += StringFormat("PWL %s  %s\n", P(g_pwl), DrawState(g_pwl, false, price, PERIOD_W1));
   }
   MqlRates m[]; ArraySetAsSeries(m,true);
   if(CopyRates(_Symbol, PERIOD_MN1, 0, 3, m) >= 2)
   {
      g_pmh = m[1].high; g_pml = m[1].low;
      s += StringFormat("PMH %s  %s\n", P(g_pmh), DrawState(g_pmh, true,  price, PERIOD_MN1));
      s += StringFormat("PML %s  %s\n", P(g_pml), DrawState(g_pml, false, price, PERIOD_MN1));
   }
   //--- un PDH/PWH/PMH deja touche par la periode en cours n'est plus un draw
   double dH = iHigh(_Symbol, PERIOD_D1, 0),  dL = iLow(_Symbol, PERIOD_D1, 0);
   double wH = iHigh(_Symbol, PERIOD_W1, 0),  wL = iLow(_Symbol, PERIOD_W1, 0);
   double mH = iHigh(_Symbol, PERIOD_MN1, 0), mL = iLow(_Symbol, PERIOD_MN1, 0);
   //--- PDH/PDL sont des extremes D1, PWH/PWL des extremes W1, PMH/PML des
   //    extremes MN1. Les ranger tous trois en "MAJOR" revenait a offrir le
   //    haut d'HIER comme premiere cible d'un plan MENSUEL.
   if(g_pdh > price) PushTgtUp(g_pdh, "PDH", (dH > g_pdh), IDX_D1);
   if(g_pwh > price) PushTgtUp(g_pwh, "PWH", (wH > g_pwh), IDX_W1);
   if(g_pmh > price) PushTgtUp(g_pmh, "PMH", (mH > g_pmh), IDX_MN1);
   if(g_pdl > 0 && g_pdl < price) PushTgtDn(g_pdl, "PDL", (dL > 0 && dL < g_pdl), IDX_D1);
   if(g_pwl > 0 && g_pwl < price) PushTgtDn(g_pwl, "PWL", (wL > 0 && wL < g_pwl), IDX_W1);
   if(g_pml > 0 && g_pml < price) PushTgtDn(g_pml, "PML", (mL > 0 && mL < g_pml), IDX_MN1);
   s += "\n";
   return(s);
}

//+------------------------------------------------------------------+
//| Analyse SMC d'un timeframe (chaine P1 -> P4)                      |
//+------------------------------------------------------------------+
string AnalyzeSMC(int k, ENUM_TIMEFRAMES tf, string tfName, double refPrice)
{
   g_tf[k].ok = false; g_tf[k].trend = 0; g_tf[k].bars = 0;
   ResetZone(g_bullPOI[k]); ResetZone(g_bearPOI[k]);

   MqlRates r[]; ArraySetAsSeries(r,true);
   int want = InpBars;
   if(IsHTF(tf))
   {
      int avail = Bars(_Symbol, tf);
      if(avail > want) want = MathMin(avail, 1000);
   }
   int total  = CopyRates(_Symbol, tf, 0, want, r);
   int minBar = IsHTF(tf) ? InpMinBarsHTF : InpMinBars;
   if(total < minBar)
      return(StringFormat("================ %s ================\nDonnees insuffisantes (%d bougies, minimum %d) -> timeframe ecarte, rien n'est deduit.\n\n",
             tfName, total, minBar));

   double atr = WilderATR(r, total, InpATRPeriod);
   if(atr <= 0)
      return(StringFormat("================ %s ================\nATR indisponible -> timeframe ecarte.\n\n", tfName));

   double sig = SigForTF(tf);

   //--- P1 : structure
   Swing fr[], st[]; SBreak ev[];
   FindPullbackSwings(r, total, fr);
   AggregateSwings(fr, sig*atr, st);

   //--- calibration de sig sur la densite cible 15-25 bougies/swing (protocole 3.2).
   //    Sans elle, les LTF produisent des dizaines de swings et un dealing range
   //    de quelques pips, inexploitable.
   int calDir = 0;
   for(int it = 0; it < 20; it++)
   {
      int nc = ArraySize(st);
      //--- nc tres faible ou nul = densite enorme -> il FAUT descendre sig.
      //    L'ancienne garde "nc < 4 -> break" bloquait la calibration
      //    precisement quand elle etait la plus necessaire (XAUUSD MN1 :
      //    2 swings a sig 4.0 x ATR 427$ = seuil 1709$, 94 bougies/swing,
      //    structure mensuelle vide). Elle ne protegeait rien dans l'autre
      //    sens : "trop de swings" implique nc eleve.
      double dens = (nc > 0 ? (double)total/nc : 1.0e9);
      //--- premier tour : on ne se declenche que HORS de la bande large.
      //    tours suivants : on s'arrete des qu'on est rentre dans la cible.
      int d2;
      if(calDir == 0) d2 = (dens < DENS_TRIG_MIN ? 1 : (dens > DENS_TRIG_MAX ? -1 : 0));
      else            d2 = (dens < DENS_MIN      ? 1 : (dens > DENS_MAX      ? -1 : 0));
      if(d2 == 0) break;
      if(calDir != 0 && d2 != calDir) break;         // on oscille : on garde l'etat courant
      double sigNew = (d2 > 0) ? sig*DENS_STEP_UP : sig*DENS_STEP_DOWN;
      if(sigNew > 25.0 || sigNew < 0.4) break;
      sig = sigNew; calDir = d2;
      AggregateSwings(fr, sig*atr, st);
   }

   int trend = 0;
   ScanStructure(r, total, st, ev, trend);

   int nSt = ArraySize(st), nEv = ArraySize(ev);
   string lastEv = "aucune cassure dans la fenetre";
   int    evDir = 0, evAge = -1; double evLvl = 0; bool evSweep = false;
   if(nEv > 0)
   {
      int e = nEv-1;
      lastEv  = ev[e].label + (ev[e].dir > 0 ? " haussier" : " baissier");
      evDir   = ev[e].dir; evAge = ev[e].idx; evLvl = ev[e].level; evSweep = ev[e].afterSweep;
   }

   //--- P4 : dealing range structurel
   double rHi, rLo; bool expansion;
   DealingRange(st, refPrice, rHi, rLo, expansion);
   double rng = (expansion ? 0.0 : rHi-rLo);
   double pos = (rng > 0) ? (refPrice-rLo)/rng*100.0 : 50.0;
   double eq  = (expansion ? 0.0 : (rHi+rLo)/2.0);
   double oteBuyLo=0, oteBuyHi=0, oteSellLo=0, oteSellHi=0;
   if(rng > 0)
   {
      oteBuyLo  = rHi - rng*0.79;  oteBuyHi  = rHi - rng*0.62;
      oteSellLo = rLo + rng*0.62;  oteSellHi = rLo + rng*0.79;
   }

   //--- P1.d : IDM (echelle fractale), calcule des DEUX cotes.
   //    ANCRAGE PAR SENS : l'IDM d'un achat s'ancre sur la derniere cassure
   //    HAUSSIERE, celui d'une vente sur la derniere cassure BAISSIERE.
   //    Ancrer les deux sur le dernier evenement quel qu'il soit ferait
   //    designer, du cote oppose, le niveau que cette cassure vient de casser
   //    - donc "balaye" par construction, et la porte P2 ne mesurerait rien.
   int evAgeUp = -1, evAgeDn = -1;
   for(int e = nEv-1; e >= 0; e--)
   {
      if(evAgeUp < 0 && ev[e].dir > 0) evAgeUp = ev[e].idx;
      if(evAgeDn < 0 && ev[e].dir < 0) evAgeDn = ev[e].idx;
      if(evAgeUp >= 0 && evAgeDn >= 0) break;
   }
   double idmUp=0, idmDn=0, liveUp=0, liveDn=0;
   bool   takenUp=false, takenDn=false; int ageUp=-1, ageDn=-1;
   if(evAgeUp >= 0) ComputeIDM(r, total, fr,  1, evAgeUp, idmUp, takenUp, ageUp, liveUp);
   if(evAgeDn >= 0) ComputeIDM(r, total, fr, -1, evAgeDn, idmDn, takenDn, ageDn, liveDn);
   int idmDir = (trend != 0 ? trend : evDir);
   double idm      = (idmDir < 0 ? idmDn   : idmUp);
   double idmLive  = (idmDir < 0 ? liveDn  : liveUp);
   bool   idmTaken = (idmDir < 0 ? takenDn : takenUp);
   int    idmAge   = (idmDir < 0 ? ageDn   : ageUp);

   //--- P2 : liquidite
   double ehLvl, elLvl; int ehCnt, elCnt; bool ehTaken, elTaken;
   FindLiquidity(r, fr, refPrice, atr, ehLvl, ehCnt, ehTaken, elLvl, elCnt, elTaken);
   int swpBuyAge, swpSellAge; double swpBuyLvl, swpSellLvl;
   string sweeps = DetectSweeps(r, st, swpBuyAge, swpBuyLvl, swpSellAge, swpSellLvl);

   //--- P3 : POI
   Zone zones[];
   BuildPOI(r, total, atr, refPrice, st, ev, pos, expansion, zones);
   bool hasBull = SelectPOI(zones, 1, refPrice, g_bullPOI[k]);
   bool hasBear = SelectPOI(zones,-1, refPrice, g_bearPOI[k]);

   //--- extremes structurels : forts / faibles
   double swHi=0, swLo=0, weakHi=0, weakLo=0, strongHi=0, strongLo=0;
   bool   weakHiSwept=false, weakLoSwept=false, rHiSwept=false, rLoSwept=false;
   for(int s = 0; s < nSt; s++)
   {
      if(st[s].broken) continue;
      if(st[s].isHigh && st[s].price > refPrice)
      {
         if(swHi == 0 || st[s].price < swHi) swHi = st[s].price;
         if(st[s].strong){ if(strongHi == 0 || st[s].price < strongHi) strongHi = st[s].price; }
         else if(weakHi == 0 || st[s].price < weakHi){ weakHi = st[s].price; weakHiSwept = st[s].swept; }
         if(rHi > 0 && MathAbs(st[s].price - rHi) < _Point) rHiSwept = st[s].swept;
      }
      if(!st[s].isHigh && st[s].price < refPrice)
      {
         if(swLo == 0 || st[s].price > swLo) swLo = st[s].price;
         if(st[s].strong){ if(strongLo == 0 || st[s].price > strongLo) strongLo = st[s].price; }
         else if(weakLo == 0 || st[s].price > weakLo){ weakLo = st[s].price; weakLoSwept = st[s].swept; }
         if(rLo > 0 && MathAbs(st[s].price - rLo) < _Point) rLoSwept = st[s].swept;
      }
   }

   //--- extremes PROTECTEURS du POI : le stop d'un achat se pose sous le
   //    dernier bas structurel non casse situe SOUS la zone, pas au bord de
   //    la zone. Un FVG etroit ne protege rien par lui-meme ; c'est le swing
   //    qui l'a produit qui tient le niveau (protocole 9.2).
   //    Calcules ici, seul endroit ou st[] et les POI coexistent.
   double protLo = 0, protHi = 0;
   for(int s = 0; s < nSt; s++)
   {
      if(st[s].broken) continue;
      if(hasBull && !st[s].isHigh && st[s].price <= g_bullPOI[k].lo)
         if(protLo == 0 || st[s].price > protLo) protLo = st[s].price;   // le plus proche sous le POI
      if(hasBear && st[s].isHigh && st[s].price >= g_bearPOI[k].hi)
         if(protHi == 0 || st[s].price < protHi) protHi = st[s].price;   // le plus proche au-dessus
   }

   //--- memorisation
   g_tf[k].ok = true;             g_tf[k].bars = total;      g_tf[k].atr = atr;
   g_tf[k].sig = sig;             g_tf[k].nSwings = nSt;     g_tf[k].trend = trend;
   g_tf[k].lastEvent = lastEv;    g_tf[k].lastEventDir = evDir;
   g_tf[k].lastEventAge = evAge;  g_tf[k].lastEventLevel = evLvl;
   g_tf[k].lastEventSweep = evSweep;
   g_tf[k].rangeHi = rHi;         g_tf[k].rangeLo = rLo;     g_tf[k].eq = eq;
   g_tf[k].pos = pos;             g_tf[k].expansion = expansion;
   g_tf[k].oteBuyLo = oteBuyLo;   g_tf[k].oteBuyHi = oteBuyHi;
   g_tf[k].oteSellLo = oteSellLo; g_tf[k].oteSellHi = oteSellHi;
   g_tf[k].idm = idm;             g_tf[k].idmTaken = idmTaken;
   g_tf[k].idmLive = idmLive;     g_tf[k].density = (nSt > 0 ? (double)total/nSt : 0.0);
   g_tf[k].idmDir = idmDir;       g_tf[k].idmAge = idmAge;
   g_tf[k].idmUp = idmUp;         g_tf[k].idmUpTaken = takenUp;  g_tf[k].idmUpAge = ageUp;
   g_tf[k].idmDn = idmDn;         g_tf[k].idmDnTaken = takenDn;  g_tf[k].idmDnAge = ageDn;
   g_tf[k].swpBuyAge = swpBuyAge;   g_tf[k].swpBuyLvl = swpBuyLvl;
   g_tf[k].swpSellAge = swpSellAge; g_tf[k].swpSellLvl = swpSellLvl;
   g_tf[k].eqhTaken = ehTaken;    g_tf[k].eqlTaken = elTaken;
   g_tf[k].swHi = swHi;           g_tf[k].swLo = swLo;
   g_tf[k].weakHi = weakHi;       g_tf[k].weakLo = weakLo;
   g_tf[k].strongHi = strongHi;   g_tf[k].strongLo = strongLo;
   g_tf[k].protLo = protLo;       g_tf[k].protHi = protHi;
   g_tf[k].eqhLvl = ehLvl;        g_tf[k].eqlLvl = elLvl;
   g_tf[k].eqhCnt = ehCnt;        g_tf[k].eqlCnt = elCnt;
   g_tf[k].sweeps = sweeps;

   //--- confluence + echelle de cibles (TF du plan uniquement)
   if(InpAddConfluence)
   {
      if(hasBull) PushConf(g_bullPOI[k].ce, tfName);
      if(hasBear) PushConf(g_bearPOI[k].ce, tfName);
      if(ehCnt >= 2) PushConf(ehLvl, tfName);
      if(elCnt >= 2) PushConf(elLvl, tfName);
   }
   //--- echelle de cibles : alimentee par toutes les echelles qui portent un
   //    plan (MN1 -> H4) plus H1. Sans MN1 et W1, un plan mensuel n'avait
   //    aucune liquidite opposee a sa mesure et retombait sur des cibles D1.
   if(k >= IDX_MN1 && k <= IDX_H1)
   {
      string wc  = TFWeightClass(tf);
      int    cls = k;              // rang de timeframe : 0 = MN1 ... 8 = M1
      //--- deux poids distincts cohabitent et se lisaient dans le meme crochet :
      //    la CLASSE DU TF (echelle) et le POIDS DE L'AMAS (nombre de swings
      //    egaux). "EQH x2 D1 [MEDIUM]" laissait croire que le D1 etait MEDIUM.
      //    Ils sont desormais nommes chacun par ce qu'ils sont.
      if(weakHi > 0) PushTgtUp(weakHi, "haut FAIBLE "+tfName+" [TF "+wc+"]", weakHiSwept, cls);
      if(weakLo > 0) PushTgtDn(weakLo, "bas FAIBLE "+tfName+" [TF "+wc+"]", weakLoSwept, cls);
      if(ehCnt >= 2) PushTgtUp(ehLvl, StringFormat("EQH x%d %s [TF %s, amas %s]", ehCnt, tfName, wc, LiqWeight(ehCnt)), ehTaken, cls);
      if(elCnt >= 2) PushTgtDn(elLvl, StringFormat("EQL x%d %s [TF %s, amas %s]", elCnt, tfName, wc, LiqWeight(elCnt)), elTaken, cls);
      if(!expansion)
      {
         PushTgtUp(rHi, "borne haute du range "+tfName+" [TF "+wc+"]", rHiSwept, cls);
         PushTgtDn(rLo, "borne basse du range "+tfName+" [TF "+wc+"]", rLoSwept, cls);
      }
   }

   //--- alertes
   if(swpBuyAge >= 0)  g_alerts += StringFormat("  - %s : balayage buy-side non repris (liquidite haute prise)\n", tfName);
   if(swpSellAge >= 0) g_alerts += StringFormat("  - %s : balayage sell-side non repris (liquidite basse prise)\n", tfName);
   if(expansion)    g_alerts += StringFormat("  - %s : regime EXPANSION -> P4 fermee, attendre le pullback post-BOS\n", tfName);

   //--- bloc texte
   string s = "";
   s += "================ " + tfName + " ================\n";
   s += StringFormat("Bougies : %d | ATR Wilder(%d) : %s (%.2f%% du prix) | sig %.1f x ATR = %s\n",
          total, InpATRPeriod, P(atr), (refPrice>0?atr/refPrice*100.0:0), sig, P(sig*atr));
   s += StringFormat("Swings structurels : %d (fractals : %d) | densite %.1f bougies/swing (cible %.0f-%.0f)%s\n",
          nSt, ArraySize(fr), (nSt>0?(double)total/nSt:0.0), DENS_MIN, DENS_MAX,
          (calDir != 0 ? StringFormat(" - sig recalibre %.1f -> %.2f", SigForTF(tf), sig) : ""));
   bool stale = (evAge > 0 && evAge > total/4 && !expansion);
   s += StringFormat("Tendance (BOS actes) : %s%s\n",
          (trend > 0 ? "HAUSSIERE" : (trend < 0 ? "BAISSIERE" : "INDETERMINEE")),
          (stale ? StringFormat(" - PERIMEE : dernier BOS il y a %d bougies sur %d, et le prix evolue dans un range intact. A lire comme un RANGE, pas comme une tendance.", evAge, total) : ""));
   if(nEv > 0)
      s += StringFormat("Derniere cassure : %s @%s, il y a %d bougie(s)%s\n",
             lastEv, P(evLvl), evAge, (evSweep ? " (confirmee au-dela de la meche de balayage)" : ""));
   else
      s += "Derniere cassure : aucune dans la fenetre\n";
   if(evDir != 0 && StringFind(lastEv,"CHoCH") >= 0)
      s += "  -> un CHoCH n'inverse pas la tendance : l'inversion est actee au premier BOS dans le nouveau sens.\n";

   if(expansion)
      s += "Dealing range : EXPANSION (aucun haut ou bas non casse d'un cote) -> premium/discount NON APPLICABLE, P4 fermee\n";
   else
   {
      string zone = (pos > 55.0) ? "PREMIUM" : ((pos < 45.0) ? "DISCOUNT" : "EQUILIBRE");
      s += StringFormat("Dealing range structurel : [%s ; %s] | position %.1f%% -> %s | EQ %s\n",
             P(rLo), P(rHi), pos, zone, P(eq));
      s += StringFormat("OTE achat (0.62-0.79) : %s - %s | OTE vente : %s - %s\n",
             P(oteBuyLo), P(oteBuyHi), P(oteSellLo), P(oteSellHi));
   }

   s += StringFormat("IDM cote achat : %s (%s) | IDM cote vente : %s (%s)\n",
          (idmUp > 0 ? P(idmUp) : "non ancrable"), (idmUp <= 0 ? "aucune cassure haussiere" : (takenUp ? "BALAYE" : "non balaye")),
          (idmDn > 0 ? P(idmDn) : "non ancrable"), (idmDn <= 0 ? "aucune cassure baissiere" : (takenDn ? "BALAYE" : "non balaye")));
   s += StringFormat("IDM (%s) ancre sur la derniere cassure de ce sens : %s -> %s | IDM courant (encore intact) : %s\n",
          (idmDir > 0 ? "cote achat" : (idmDir < 0 ? "cote vente" : "sens indetermine")),
          (idm > 0 ? P(idm) : "n/a"),
          (idm <= 0 ? "non calculable" : (idmTaken ? StringFormat("BALAYE il y a %d bougie(s)", idmAge) : "NON BALAYE -> on n'entre pas")),
          (idmLive > 0 ? P(idmLive) : "n/a"));

   s += StringFormat("Structure forte / faible : bas fort %s | haut fort %s | bas FAIBLE (cible) %s | haut FAIBLE (cible) %s\n",
          (strongLo>0?P(strongLo):"n/a"), (strongHi>0?P(strongHi):"n/a"),
          (weakLo>0?P(weakLo):"n/a"),     (weakHi>0?P(weakHi):"n/a"));

   s += "POI demande (achat) : ";
   if(hasBull) s += DescribeZone(g_bullPOI[k]); else s += "aucun POI valide non mitige sous le prix\n";
   s += "POI offre (vente)   : ";
   if(hasBear) s += DescribeZone(g_bearPOI[k]); else s += "aucun POI valide non mitige au-dessus du prix\n";

   s += "Liquidite : ";
   if(ehCnt >= 2) s += StringFormat("EQH ~%s (x%d, buy-side, %s, %s)  ", P(ehLvl), ehCnt, LiqWeight(ehCnt),
                         (ehTaken ? "DEJA PRISE" : "intacte"));
   if(elCnt >= 2) s += StringFormat("EQL ~%s (x%d, sell-side, %s, %s)  ", P(elLvl), elCnt, LiqWeight(elCnt),
                         (elTaken ? "DEJA PRISE" : "intacte"));
   if(ehCnt < 2 && elCnt < 2) s += "pas d'amas d'egalite a " + DoubleToString(InpEQTolATR,2) + " x ATR";
   s += StringFormat(" | poids structurel du TF : %s\n", TFWeightClass(tf));
   s += StringFormat("Balayages : %s\n", sweeps);
   s += StringFormat("Dernier haut structurel non casse : %s | dernier bas : %s\n\n",
          (swHi>0?P(swHi):"n/a"), (swLo>0?P(swLo):"n/a"));
   return(s);
}

string DescribeZone(const Zone &z)
{
   string s = StringFormat("%s [%s ; %s] CE %s", PoiName(z.type), P(z.lo), P(z.hi), P(z.ce));
   if(z.type == POI_OB || z.type == POI_SCOB || z.type == POI_BRK)
      s += StringFormat(" | score %.2f (%s)", z.score, (z.score >= InpOBMinScore ? "exploitable" : "second rang"));
   s += StringFormat(" | imbalance %s | liq. prise %s | cassure struct. %s | %s | liq. derriere %s",
          (z.imb?"OUI":"NON"), (z.liqTaken?"OUI":"NON"), (z.sBreak?"OUI":"NON"),
          (z.posOK?"bien place (prem/disc)":"mal place (prem/disc)"),
          (z.liqBehind?"OUI":"NON -> le POI EST la liquidite"));
   if(z.prop) s += " | bloc de propulsion";
   s += "\n";
   return(s);
}
//+------------------------------------------------------------------+
//| P7.4  Taille de position (protocole 9.4)                          |
//+------------------------------------------------------------------+
double CalcLots(double slDist, double &riskReal, string &valueSource, string &warn)
{
   riskReal = 0; warn = ""; valueSource = "tick_value/tick_size";
   if(slDist <= 0) return(0.0);

   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double contract  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   double volMin    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double volStep   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double balance   = AccountInfoDouble(ACCOUNT_BALANCE);

   double valUnit = (tickSize > 0) ? tickValue/tickSize : 0.0;
   if(valUnit <= 0){ warn = "valeur par unite de prix indisponible"; return(0.0); }

   if(contract > 0)
   {
      double ratio = valUnit/contract;
      if(ratio < 0.2 || ratio > 5.0)
      {
         valueSource = StringFormat("contract_size (ratio %.3f hors [0,2 ; 5] -> bascule, A VERIFIER)", ratio);
         valUnit = contract;
      }
   }
   if(balance <= 0){ warn = "solde du compte indisponible"; return(0.0); }

   double lots = (balance*InpRiskPercent/100.0)/(slDist*valUnit);
   if(volStep > 0) lots = MathFloor(lots/volStep)*volStep;
   if(lots < volMin)
   {
      lots = volMin;
      riskReal = lots*slDist*valUnit/balance*100.0;
      warn = StringFormat("lot theorique < volume_min (%.2f) -> RISQUE REEL %.2f%% > risque demande %.2f%%",
                          volMin, riskReal, InpRiskPercent);
   }
   else riskReal = lots*slDist*valUnit/balance*100.0;
   return(lots);
}

//+------------------------------------------------------------------+
//| P6  Les 5 portes (binaires, non compensatoires)                   |
//+------------------------------------------------------------------+
int BuildGates(int dir, int tfSel, int biasTF, int c1, int c2, const Zone &z, string &detail)
{
   bool g1, g2, g3, g4, g5;
   string miss = "";

   //--- P1 : biais de l'echelle DIRECTRICE (celle juste au-dessus du plan).
   //    Sur l'echelle la plus haute, il n'existe pas de TF directeur : le plan
   //    repond de son propre biais, et c'est dit tel quel.
   bool selfBias = (biasTF == tfSel);
   g1 = (g_tf[biasTF].ok && g_tf[biasTF].trend == dir);
   //--- P2 : l'inducement du cote du trade a ete pris.
   //    DANS le sens de la tendance du TF : IDM ancre sur le dernier BOS de
   //    ce sens, balaye. CONTRE la tendance : l'ancre du sens oppose date
   //    d'avant le regime en cours et a ete balayee par le rallye lui-meme
   //    (porte ouverte par construction, donc muette) -> le seul inducement
   //    qui compte est un SWEEP RECENT non repris du cote de l'entree
   //    (buy-side pour une vente, sell-side pour un achat), squelette 9.1/2.
   int  tfTrend   = g_tf[tfSel].trend;
   bool withTrend = (tfTrend == 0 || tfTrend == dir);
   double idmSide = (dir > 0) ? g_tf[tfSel].idmUp : g_tf[tfSel].idmDn;
   bool   idmSideTaken = (dir > 0) ? g_tf[tfSel].idmUpTaken : g_tf[tfSel].idmDnTaken;
   int    idmSideAge   = (dir > 0) ? g_tf[tfSel].idmUpAge   : g_tf[tfSel].idmDnAge;
   int    ctAge = (dir > 0) ? g_tf[tfSel].swpSellAge : g_tf[tfSel].swpBuyAge;
   double ctLvl = (dir > 0) ? g_tf[tfSel].swpSellLvl : g_tf[tfSel].swpBuyLvl;
   g2 = withTrend ? (idmSide > 0 && idmSideTaken) : (ctAge >= 0);
   //--- P3 : POI valide, non mitige, avec imbalance, du bon sens
   g3 = (z.valid && !z.mitig && z.imb && z.dir == dir &&
         (z.type != POI_OB || z.score >= InpOBMinScore));
   //--- P4 : premium / discount (fermee en EXPANSION)
   g4 = (!g_tf[tfSel].expansion &&
         ((dir > 0 && g_tf[tfSel].pos < 45.0) || (dir < 0 && g_tf[tfSel].pos > 55.0)));
   //--- P5 : confirmation sur les DEUX echelles de declenchement du plan
   //    (une a deux crans sous lui). Un plan mensuel se declenche en D1/H4,
   //    pas en M15 : exiger le M15 pour tous les plans revenait a fermer P5
   //    en permanence sur les grandes echelles, ou a l'ouvrir sur du bruit.
   g5 = false;
   int c5 = -1;
   if(g_tf[c1].ok && g_tf[c1].lastEventDir == dir && g_tf[c1].lastEventAge >= 0 &&
      g_tf[c1].lastEventAge <= 10){ g5 = true; c5 = c1; }
   else if(g_tf[c2].ok && g_tf[c2].lastEventDir == dir && g_tf[c2].lastEventAge >= 0 &&
           g_tf[c2].lastEventAge <= 10){ g5 = true; c5 = c2; }

   //--- libelles de largeur fixe : les portes doivent se lire en colonne
   string lab1 = StringFormat("P1 biais directeur (%s)", g_tfNames[biasTF]);
   string lab5 = StringFormat("P5 declencheur (%s/%s)", g_tfNames[c1], g_tfNames[c2]);

   detail  = StringFormat("  %-25s: %s  (%s %s, trade %s)%s\n",
               lab1, (g1?"OUVERTE":"FERMEE"), g_tfNames[biasTF],
               (g_tf[biasTF].trend>0?"haussier":(g_tf[biasTF].trend<0?"baissier":"indetermine")),
               (dir>0?"achat":"vente"),
               (selfBias?"  [echelle la plus haute : aucun TF directeur au-dessus, le plan repond de son propre biais]":""));
   if(!withTrend)
      detail += StringFormat("  P2 liquidite / IDM       : %s  (contre-tendance %s : inducement = sweep %s recent ; %s)\n",
                  (g2?"OUVERTE":"FERMEE"), g_tfNames[tfSel],
                  (dir>0?"sell-side":"buy-side"),
                  (ctAge >= 0 ? StringFormat("pris sur %s il y a %d bougie(s), non repris", P(ctLvl), ctAge)
                              : "aucun sweep recent -> l'inducement n'a pas ete pris"));
   else if(idmSide <= 0)
      detail += StringFormat("  P2 liquidite / IDM       : FERMEE  (aucune cassure %s sur %s dans la fenetre -> IDM non ancrable, porte NON EVALUABLE)\n",
                  (dir>0?"haussiere":"baissiere"), g_tfNames[tfSel]);
   else
      detail += StringFormat("  P2 liquidite / IDM       : %s  (IDM cote %s %s, ancre sur la derniere cassure %s, %s)\n",
                  (g2?"OUVERTE":"FERMEE"), (dir>0?"achat":"vente"), P(idmSide),
                  (dir>0?"haussiere":"baissiere"),
                  (idmSideTaken?StringFormat("balaye il y a %d bougie(s)", idmSideAge):"NON balaye"));
   detail += StringFormat("  P3 POI valide            : %s  (%s, imbalance %s, mitige %s, score %.2f)\n",
               (g3?"OUVERTE":"FERMEE"), PoiName(z.type), (z.imb?"oui":"NON"),
               (z.mitig?"OUI":"non"), z.score);
   detail += StringFormat("  P4 premium / discount    : %s  (%s, position %.1f%%)\n",
               (g4?"OUVERTE":"FERMEE"),
               (g_tf[tfSel].expansion?"EXPANSION -> fermee par construction":"range structurel"),
               g_tf[tfSel].pos);
   detail += StringFormat("  %-25s: %s  (%s %s il y a %d bougie(s)%s)\n",
               lab5, (g5?"OUVERTE":"FERMEE"),
               g_tfNames[c1], (g_tf[c1].ok?g_tf[c1].lastEvent:"ecarte"),
               (g_tf[c1].ok?g_tf[c1].lastEventAge:-1),
               (g5 && c5 == c2 ? StringFormat(" ; ouverte par %s : %s il y a %d bougie(s)",
                                   g_tfNames[c2], g_tf[c2].lastEvent, g_tf[c2].lastEventAge) : ""));
   detail += StringFormat("  %-25s: %s  (information, PAS une sixieme porte)\n",
               "Alignement des classes", ClassAlignLine());

   if(!g1) miss += StringFormat("P1 (il faudrait un BOS %s dans le sens du trade) ; ", g_tfNames[biasTF]);
   if(!g2)
   {
      if(!withTrend)
         miss += StringFormat("P2 (contre-tendance : il faudrait un sweep %s recent non repris sur %s) ; ",
                   (dir>0?"sell-side":"buy-side"), g_tfNames[tfSel]);
      else if(idmSide > 0)
         miss += StringFormat("P2 (il faudrait que le prix balaye l'IDM %s du cote %s) ; ", P(idmSide), (dir>0?"achat":"vente"));
      else
         miss += StringFormat("P2 (il faudrait d'abord une cassure %s sur %s pour ancrer l'IDM) ; ",
                   (dir>0?"haussiere":"baissiere"), g_tfNames[tfSel]);
   }
   if(!g3) miss += "P3 (il faudrait un POI non mitige AVEC imbalance, score >= " + DoubleToString(InpOBMinScore,2) + ") ; ";
   if(!g4) miss += StringFormat("P4 (il faudrait %s) ; ", (dir>0?"le prix sous 45% du range":"le prix au-dessus de 55% du range"));
   if(!g5) miss += StringFormat("P5 (il faudrait un CHoCH/BOS %s ou %s en cloture de corps dans le sens, de moins de 10 bougies) ; ",
                     g_tfNames[c1], g_tfNames[c2]);
   if(miss == "") miss = "aucune - 5/5.";
   detail += "  Portes fermees : " + miss + "\n";

   int cnt = 0;
   if(g1) cnt++; if(g2) cnt++; if(g3) cnt++; if(g4) cnt++; if(g5) cnt++;
   return(cnt);
}

//+------------------------------------------------------------------+
//| P7  Plan chiffre pour un sens, SUR UNE ECHELLE DONNEE             |
//|  tfSel  : echelle du plan (POI, range, ATR, IDM, premium/discount)|
//|  biasTF : echelle directrice, interrogee par la porte P1          |
//|  c1/c2  : echelles de declenchement, interrogees par la porte P5  |
//+------------------------------------------------------------------+
string BuildPlanFor(int dir, int tfSel, int biasTF, int c1, int c2,
                    double bid, double spread, double stopsLvl)
{
   string head = StringFormat("--------- PLAN %s %s [classe %s] ---------\n",
                   (dir > 0 ? "ACHAT" : "VENTE"), g_tfNames[tfSel],
                   ClassName(ClassOfIdx(tfSel)));

   if(!g_tf[tfSel].ok)
      return(head + StringFormat("Timeframe %s ecarte faute de donnees -> aucun plan n'est produit a cette echelle.\n\n", g_tfNames[tfSel]));

   //--- POI de CETTE echelle, et d'aucune autre : melanger le POI H1 et le
   //    range MN1 produisait un plan dont l'entree et la cible n'appartenaient
   //    pas au meme marche.
   Zone z; if(dir > 0) z = g_bullPOI[tfSel]; else z = g_bearPOI[tfSel];
   if(!z.valid)
      return(head + StringFormat("Aucun POI valide non mitige sur %s dans ce sens -> pas de plan a cette echelle. Ce n'est pas un signal contraire, c'est une absence de point d'entree defendable.\n\n", g_tfNames[tfSel]));

   double atrTF = g_tf[tfSel].atr;

   //=================== ENTREE ======================================
   //--- Garde 1 : une zone plus fine que le cout d'entree n'est pas une zone.
   //    Sur EURUSD le FVG H4 mesurait 1.8 pip pour un spread de 2.4 pips :
   //    "entrer au milieu" n'y veut rien dire.
   double poiW = z.hi - z.lo;
   if(spread > 0 && poiW < InpPOIMinSpread*spread)
      return(head + StringFormat("POI %s [%s ; %s] large de %s, soit moins de %.1f x le spread (%s) -> zone non exploitable, pas de plan. Entrer au CE d'une zone plus fine que le cout d'entree n'a pas de sens.\n\n",
             PoiName(z.type), P(z.lo), P(z.hi), P(poiW), InpPOIMinSpread, P(spread)));

   //--- Garde 2 : coherence POI / inducement. Si l'IDM du cote du trade n'est
   //    pas encore pris ET se trouve AU-DELA du POI, le prix doit traverser la
   //    zone pour aller le chercher : le POI sera mitige - donc mort - avant
   //    que la porte P2 puisse s'ouvrir. Les deux ne peuvent pas etre vraies
   //    ensemble. (EURUSD H4 : IDM achat 1.14550 SOUS un POI a 1.15261.)
   double idmS      = (dir > 0) ? g_tf[tfSel].idmUp      : g_tf[tfSel].idmDn;
   bool   idmSTaken = (dir > 0) ? g_tf[tfSel].idmUpTaken : g_tf[tfSel].idmDnTaken;
   bool   idmBeyond = (idmS > 0 && !idmSTaken &&
                      ((dir > 0 && idmS < z.lo) || (dir < 0 && idmS > z.hi)));

   double entry    = z.ce;
   double entryEff = (dir > 0) ? entry + spread : entry - spread;   // achat a l'ask, vente au bid

   //=================== STOP LOSS ===================================
   //--- Ancrage STRUCTUREL : au-dela du dernier swing non casse qui protege
   //    la zone, a defaut au-dela de la zone elle-meme.
   double buffer = MathMax(InpSLBufferATR*atrTF, MathMax(3.0*spread, stopsLvl));
   double anchor = (dir > 0) ? z.lo : z.hi;
   string anchorTxt = "bord du POI";
   double prot = (dir > 0) ? g_tf[tfSel].protLo : g_tf[tfSel].protHi;
   bool   protFar = false;
   if(prot > 0 && ((dir > 0 && prot < anchor) || (dir < 0 && prot > anchor)))
   {
      //--- l'ancrage ne vaut que s'il reste a portee : au-dela du plafond il
      //    ne protege plus la zone, il decrit une autre these.
      double tryRisk = (dir > 0) ? (entryEff - (prot-buffer)) : ((prot+buffer) - entryEff);
      if(atrTF > 0 && tryRisk > InpSLMaxATR*atrTF) protFar = true;
      else { anchor = prot; anchorTxt = StringFormat("swing structurel non casse %s", P(prot)); }
   }

   double sl     = (dir > 0) ? anchor - buffer : anchor + buffer;
   double risk   = (dir > 0) ? (entryEff - sl) : (sl - entryEff);

   //--- Plancher en ATR : un stop doit survivre a une bougie moyenne de SON
   //    echelle. Sans lui, le R:R affiche mesure l'etroitesse du stop, pas la
   //    qualite du setup (EURUSD D1 : 13 pips de stop pour 48 pips d'ATR ->
   //    R:R annonce de 16, sorti a la premiere bougie).
   double minRisk = InpSLMinATR*atrTF;
   bool   slWiden = false;
   if(risk < minRisk)
   {
      risk = minRisk;
      sl   = (dir > 0) ? entryEff - risk : entryEff + risk;
      slWiden = true;
   }
   if(risk <= 0)
      return(head + "Distance de stop nulle ou negative apres tampon -> plan ecarte.\n\n");

   //--- echelle de cibles : liquidite opposee, faible d'abord
   //--- cap structurel : viser au-dela de l'extreme FORT de l'echelle du plan
   //    suppose un retournement de cette structure, hors du perimetre du plan
   //    (3.6). Sans lui, l'extreme historique jamais casse - etiquete FAIBLE
   //    parce qu'un seul swing recoit la marque FORT par cassure - devient un
   //    TP a 10R+ sans rapport avec le declencheur.
   //    Le cap est pris sur le TF DU PLAN (a defaut sur le TF directeur) : le
   //    borner au D1 en dur amputait les plans MN1 et W1 de leurs vraies
   //    cibles, et laissait le plan H4 viser bien au-dela de sa structure.
   double cap = 0; int nCapped = 0; string capTF = g_tfNames[tfSel];
   cap = (dir > 0) ? g_tf[tfSel].strongHi : g_tf[tfSel].strongLo;
   if(cap <= 0 && g_tf[biasTF].ok)
   {
      cap = (dir > 0) ? g_tf[biasTF].strongHi : g_tf[biasTF].strongLo;
      capTF = g_tfNames[biasTF];
   }

   double lv[]; string tg[]; bool tk[]; int cl[];
   int src = (dir > 0) ? ArraySize(g_tgtUpLvl) : ArraySize(g_tgtDnLvl);
   for(int i = 0; i < src; i++)
   {
      double v = (dir > 0) ? g_tgtUpLvl[i]   : g_tgtDnLvl[i];
      string t = (dir > 0) ? g_tgtUpTag[i]   : g_tgtDnTag[i];
      bool   q = (dir > 0) ? g_tgtUpTaken[i] : g_tgtDnTaken[i];
      int    c = (dir > 0) ? g_tgtUpTf[i]    : g_tgtDnTf[i];
      if(dir > 0 && v <= entryEff) continue;
      if(dir < 0 && v >= entryEff) continue;
      if(cap > 0 && ((dir > 0 && v > cap) || (dir < 0 && v < cap))){ nCapped++; continue; }
      int n = ArraySize(lv); ArrayResize(lv,n+1); ArrayResize(tg,n+1); ArrayResize(tk,n+1); ArrayResize(cl,n+1);
      lv[n] = v; tg[n] = t; tk[n] = q; cl[n] = c;
   }
   int nl = ArraySize(lv);
   for(int a = 0; a < nl-1; a++)
      for(int b = a+1; b < nl; b++)
      {
         bool swap = (dir > 0) ? (lv[b] < lv[a]) : (lv[b] > lv[a]);
         if(swap)
         {
            double t1 = lv[a]; lv[a] = lv[b]; lv[b] = t1;
            string t2 = tg[a]; tg[a] = tg[b]; tg[b] = t2;
            bool   t3 = tk[a]; tk[a] = tk[b]; tk[b] = t3;
            int    t4 = cl[a]; cl[a] = cl[b]; cl[b] = t4;
         }
      }

   double minSpace = MathMax(atrTF, 0.8*risk);      // protocole 9.3
   //--- Filtrage par RANG DE TIMEFRAME : un plan ne vise pas une liquidite
   //    plus petite que lui. Le filtre par CLASSE ne suffisait pas - MN1, W1
   //    et D1 partagent la classe MAJOR, si bien que sur EURUSD les QUATRE
   //    plans d'achat visaient le meme PDH, le haut d'hier. Un plan sur
   //    l'echelle k n'accepte que des cibles d'index <= k.
   //    Passe d'echelle 0 : echelle du plan ou superieure. Passe 1 : tout,
   //    en repli declare.
   //    Passe de liquidite 0 : INTACTE seulement (une liquidite deja prise
   //    n'est plus un aimant, protocole 4). Passe 1 : repli declare.
   int planCls = tfSel;
   double tp[3]; string tpt[3]; int ntp = 0; double lastTP = entryEff;
   bool spentFallback = false, clsFallback = false;
   for(int clsPass = 0; clsPass < 2 && ntp == 0; clsPass++)
      for(int pass = 0; pass < 2 && ntp == 0; pass++)
      {
         lastTP = entryEff; ntp = 0;
         for(int i = 0; i < nl && ntp < 3; i++)
         {
            if(clsPass == 0 && cl[i] > planCls) continue;               // cible trop petite
            if(pass == 0 && tk[i]) continue;
            double dEntry = MathAbs(lv[i] - entryEff);
            if(dEntry < 0.9*risk) continue;                             // cible trop proche
            if(ntp > 0 && MathAbs(lv[i] - lastTP) < minSpace) continue; // espacement insuffisant
            tp[ntp] = lv[i]; tpt[ntp] = tg[i] + (tk[i] ? " - DEJA PRISE, ce n'est plus un aimant" : "");
            lastTP = lv[i]; ntp++;
         }
         if(ntp > 0 && pass     == 1) spentFallback = true;
         if(ntp > 0 && clsPass  == 1) clsFallback   = true;
      }

   //--- taille
   double riskReal; string vsrc, warn;
   double lots = CalcLots(risk, riskReal, vsrc, warn);

   //--- portes
   string gdet; int gates = BuildGates(dir, tfSel, biasTF, c1, c2, z, gdet);

   //--- redaction
   string s = head;
   s += StringFormat("Contexte %s : tendance %s | %s | classe %s (%s) | TF directeur %s | declencheurs %s/%s\n",
          g_tfNames[tfSel], TrendWord(g_tf[tfSel].trend),
          (g_tf[tfSel].expansion ? "EXPANSION (premium/discount non applicable)"
             : StringFormat("range [%s ; %s] a %.1f%%", P(g_tf[tfSel].rangeLo), P(g_tf[tfSel].rangeHi), g_tf[tfSel].pos)),
          ClassName(ClassOfIdx(tfSel)), TrendWord(g_clsTrend[ClassOfIdx(tfSel)]),
          g_tfNames[biasTF], g_tfNames[c1], g_tfNames[c2]);
   s += StringFormat("POI retenu : %s %s [%s ; %s], CE %s\n", PoiName(z.type), g_tfNames[tfSel],
          P(z.lo), P(z.hi), P(z.ce));
   s += StringFormat("  imbalance %s | liquidite prise %s | cassure de structure %s | mitige %s | score %.2f\n",
          (z.imb?"oui":"NON"), (z.liqTaken?"oui":"NON"), (z.sBreak?"oui":"NON"), (z.mitig?"OUI":"non"), z.score);
   if(!FirstRank(z))
      s += StringFormat("  POI de SECOND RANG (imbalance absente ou score < seuil) : aucun POI de premier rang dans ce sens sur %s.\n", g_tfNames[tfSel])
         + "  Le protocole 5.1 deconseille de batir un plan dessus - a lire comme une zone de surveillance, pas comme une entree.\n";
   s += StringFormat("Famille d'entree : AGRESSIVE (limite au CE). L'alternative confirmation attend un CHoCH %s/%s dans la zone puis entre sur le FVG de retour.\n",
          g_tfNames[c1], g_tfNames[c2]);
   if(idmBeyond)
      s += StringFormat("  INCOHERENCE POI / INDUCEMENT : l'IDM cote %s (%s) n'est pas pris et se trouve AU-DELA du POI.\n"
                        "  Le prix doit traverser la zone pour aller le chercher : le POI sera mitige - donc mort - avant\n"
                        "  que la porte P2 puisse s'ouvrir. Les deux conditions ne peuvent pas etre vraies ensemble.\n",
             (dir > 0 ? "achat" : "vente"), P(idmS));
   s += StringFormat("Largeur du POI  : %s   (%.1f x spread ; minimum exige %.1f x)\n",
          P(poiW), (spread > 0 ? poiW/spread : 0.0), InpPOIMinSpread);
   s += StringFormat("Entree limite   : %s   (cout d'entree integre : %s apres spread de %s, soit %.0f%% du risque)\n",
          P(entry), P(entryEff), P(spread), (risk > 0 ? spread/risk*100.0 : 0.0));
   s += StringFormat("Stop loss       : %s   (ancrage : %s ; tampon %s = max(%.2f x ATR %s ; 3 x spread ; stops_level %s))\n",
          P(sl), anchorTxt, P(buffer), InpSLBufferATR, g_tfNames[tfSel], P(stopsLvl));
   if(protFar)
      s += StringFormat("  Ancrage structurel ECARTE : le swing non casse le plus proche (%s) exigeait un stop de plus de\n"
                        "  %.2f x ATR %s. Trop loin pour proteger cette zone - repli sur le bord du POI.\n",
             P(prot), InpSLMaxATR, g_tfNames[tfSel]);
   if(slWiden)
      s += StringFormat("  Stop ELARGI au plancher de %.2f x ATR %s : l'ancrage ne donnait que %s, soit moins d'une bougie\n"
                        "  moyenne de cette echelle. Un stop plus serre aurait gonfle le R:R sans rien dire du setup.\n",
             InpSLMinATR, g_tfNames[tfSel], P(MathAbs(entryEff - ((dir > 0) ? anchor-buffer : anchor+buffer))));
   s += StringFormat("Risque          : %s en prix  (%.2f x ATR %s)\n",
          P(risk), (atrTF > 0 ? risk/atrTF : 0.0), g_tfNames[tfSel]);
   if(ntp == 0)
      s += "Cibles          : aucune liquidite opposee a plus de 0.9 x risque -> R:R non defendable, plan a laisser de cote.\n";
   if(spentFallback)
      s += "  ATTENTION : aucune liquidite INTACTE exploitable dans ce sens ; les cibles ci-dessous ont deja ete prises.\n";
   if(clsFallback)
      s += StringFormat("  ATTENTION : aucune liquidite d'echelle %s ou superieure a portee ; les cibles ci-dessous appartiennent a une echelle PLUS PETITE que le plan - la sortie sera atteinte bien avant que l'echelle %s n'ait rendu son mouvement.\n",
             g_tfNames[tfSel], g_tfNames[tfSel]);
   if(nCapped > 0)
      s += StringFormat("  Note : %d cible(s) au-dela du %s FORT %s (%s) ecartee(s) - les atteindre supposerait un retournement de la structure %s.\n",
             nCapped, (dir > 0 ? "haut" : "bas"), capTF, P(cap), capTF);
   for(int i = 0; i < ntp; i++)
   {
      double rr = (dir > 0) ? (tp[i]-entryEff)/risk : (entryEff-tp[i])/risk;
      s += StringFormat("TP%d             : %s  R:R %.2f (apres spread)  <- %s\n", i+1, P(tp[i]), rr, tpt[i]);
   }
   if(lots > 0)
   {
      s += StringFormat("Taille          : %.2f lot(s) pour %.2f%% de risque | value_source : %s | risque reel %.2f%%\n",
             lots, InpRiskPercent, vsrc, riskReal);
      if(warn != "") s += "  ATTENTION : " + warn + "\n";
   }
   else s += "Taille          : non calculable (" + warn + ")\n";

   s += StringFormat("Portes : %d/5\n", gates);
   s += gdet;

   double rr1 = (ntp > 0) ? ((dir > 0) ? (tp[0]-entryEff)/risk : (entryEff-tp[0])/risk) : 0.0;
   string verdict;
   if(idmBeyond)
      verdict = StringFormat("NO-GO mecanique : plan INTERNEMENT CONTRADICTOIRE - le POI meurt avant que son inducement (%s) soit pris. Il ne s'agit pas d'attendre : cette entree ne peut pas se produire telle qu'ecrite.", P(idmS));
   else if(ntp == 0 || rr1 < InpMinRR)
      verdict = StringFormat("NO-GO mecanique : R:R1 %.2f < plancher %.2f apres spread.", rr1, InpMinRR);
   //--- un trade dont le risque reel (lot minimum du broker) depasse la perte
   //    journaliere max ne peut pas etre un GO, quelles que soient les portes :
   //    le setup peut etre conforme, c'est le COMPTE qui ne peut pas le porter.
   else if(lots > 0 && riskReal > InpDayLossMax)
      verdict = StringFormat("NO-GO mecanique : risque reel %.2f%% > perte journaliere max %.1f%% (volume_min du broker a cette distance de SL) - plan intradable sur ce compte.", riskReal, InpDayLossMax);
   else if(gates == 5) verdict = "GO mecanique : 5/5 portes et R:R au-dessus du plancher.";
   else if(gates == 4) verdict = "GO REDUIT mecanique : 4/5, la porte fermee est nommee ci-dessus.";
   else                verdict = StringFormat("VEILLE mecanique : %d/5 portes.", gates);
   s += "Lecture mecanique : " + verdict + "\n";
   s += "  (conformite n'est PAS une probabilite : x/5 mesure le respect des regles, rien d'autre)\n";
   s += StringFormat("Invalidation ecrite : cloture de corps au-dela de %s, ou mitigation du POI avant l'entree, ou echec a casser la structure dans le sens.\n", P(sl));
   s += StringFormat("Gestion : break-even des que la structure %s casse dans le sens (cloture de corps), partiels a TP1, laisser courir vers la liquidite externe. Jamais de stop deplace contre soi.\n",
          g_tfNames[c1]);
   s += StringFormat("Horizon : un plan %s se tient sur l'echelle %s - le suivre en %s revient a se faire sortir par du bruit.\n\n",
          g_tfNames[tfSel], g_tfNames[tfSel], g_tfNames[TFCOUNT-1]);
   return(s);
}
//+------------------------------------------------------------------+
//| Ligne de synthese par timeframe                                   |
//+------------------------------------------------------------------+
string TopDownLine(int k)
{
   if(!g_tf[k].ok) return(StringFormat("  %-4s : ecarte (donnees insuffisantes)\n", g_tfNames[k]));
   string zone;
   if(g_tf[k].expansion) zone = "EXPANSION";
   else zone = (g_tf[k].pos > 55.0) ? "PREMIUM" : ((g_tf[k].pos < 45.0) ? "DISCOUNT" : "EQUILIBRE");
   string rng = g_tf[k].expansion ? "hors range"
                : StringFormat("[%s ; %s] %.0f%%", P(g_tf[k].rangeLo), P(g_tf[k].rangeHi), g_tf[k].pos);
   bool stale = (g_tf[k].lastEventAge > 0 && g_tf[k].bars > 0 &&
                 g_tf[k].lastEventAge > g_tf[k].bars/4 && !g_tf[k].expansion);
   return(StringFormat("  %-4s : biais %-12s | %s @%s (%d b.) | %s %s | IDM %s %s | %d swings\n",
            g_tfNames[k],
            (stale ? "RANGE(perime)" :
              (g_tf[k].trend>0?"HAUSSIER":(g_tf[k].trend<0?"BAISSIER":"INDETERMINE"))),
            g_tf[k].lastEvent, P(g_tf[k].lastEventLevel), g_tf[k].lastEventAge,
            zone, rng,
            (g_tf[k].idm>0?P(g_tf[k].idm):"n/a"),
            (g_tf[k].idm<=0?"":(g_tf[k].idmTaken?"(pris)":"(NON pris)")),
            g_tf[k].nSwings));
}

//+------------------------------------------------------------------+
//| Le recit (protocole 11.3) : uniquement des faits calcules         |
//+------------------------------------------------------------------+
string BuildNarrative(double price)
{
   if(g_synthetic)
      return("Instrument synthetique Deriv : le processus generateur est connu et sans memoire. Structure et POI restent des reperes d'execution ; aucune narration institutionnelle n'est produite (protocole 12).\n");

   string s = "";
   if(!g_tf[IDX_D1].ok) return("Recit indisponible : D1 ecarte faute de donnees.\n");

   s += StringFormat("Classes : le fond (MAJOR, MN1/W1/D1) est %s, le contexte de swing (MEDIUM, H4/H1) est %s, le declenchement (MINOR, M30 a M1) est %s. ",
          TrendWord(g_clsTrend[CLS_MAJOR]), TrendWord(g_clsTrend[CLS_MEDIUM]), TrendWord(g_clsTrend[CLS_MINOR]));
   if(g_clsTrend[CLS_MAJOR] != 0 && g_clsTrend[CLS_MEDIUM] != 0 &&
      g_clsTrend[CLS_MAJOR] != g_clsTrend[CLS_MEDIUM])
      s += "MAJOR et MEDIUM se contredisent : tout plan MEDIUM est une contre-tendance, et doit se payer au R:R. ";

   s += StringFormat("Le prix (%s) se tient %s du dealing range D1 ", P(price),
          (g_tf[IDX_D1].expansion ? "HORS" :
            (g_tf[IDX_D1].pos > 55.0 ? "en PREMIUM" : (g_tf[IDX_D1].pos < 45.0 ? "en DISCOUNT" : "a l'EQUILIBRE"))));
   if(!g_tf[IDX_D1].expansion)
      s += StringFormat("[%s ; %s]. ", P(g_tf[IDX_D1].rangeLo), P(g_tf[IDX_D1].rangeHi));
   else s += "(regime d'expansion, la lecture premium/discount ne s'applique plus). ";

   s += StringFormat("La derniere cassure D1 est un %s @%s, il y a %d bougie(s)%s. ",
          g_tf[IDX_D1].lastEvent, P(g_tf[IDX_D1].lastEventLevel), g_tf[IDX_D1].lastEventAge,
          (g_tf[IDX_D1].lastEventSweep ? ", confirmee au-dela d'une meche de balayage" : ""));

   if(g_tf[IDX_H1].ok && StringFind(g_tf[IDX_H1].sweeps, "sweep") >= 0)
      s += "En H1 : " + g_tf[IDX_H1].sweeps + " ";

   //--- liquidite visee : premier extreme FAIBLE de chaque cote
   string up = "n/a", dn = "n/a";
   if(ArraySize(g_tgtUpLvl) > 0)
   {
      double bestU = 0; string tagU = "";
      for(int i = 0; i < ArraySize(g_tgtUpLvl); i++)
         if(g_tgtUpLvl[i] > price && !g_tgtUpTaken[i] && (bestU == 0 || g_tgtUpLvl[i] < bestU)){ bestU = g_tgtUpLvl[i]; tagU = g_tgtUpTag[i]; }
      if(bestU > 0) up = P(bestU) + " (" + tagU + ")";
   }
   if(ArraySize(g_tgtDnLvl) > 0)
   {
      double bestD = 0; string tagD = "";
      for(int i = 0; i < ArraySize(g_tgtDnLvl); i++)
         if(g_tgtDnLvl[i] < price && !g_tgtDnTaken[i] && (bestD == 0 || g_tgtDnLvl[i] > bestD)){ bestD = g_tgtDnLvl[i]; tagD = g_tgtDnTag[i]; }
      if(bestD > 0) dn = P(bestD) + " (" + tagD + ")";
   }
   s += StringFormat("Liquidite non prise la plus proche : %s au-dessus, %s en dessous. ", up, dn);

   if(g_tf[IDX_H1].ok && g_tf[IDX_H1].idm > 0)
      s += StringFormat("L'IDM H1 est a %s, %s.\n", P(g_tf[IDX_H1].idm),
             (g_tf[IDX_H1].idmTaken ? "il a ete balaye" : "il n'a PAS ete balaye : entrer avant sa prise revient a etre la liquidite"));
   else s += "\n";
   return(s);
}

//+------------------------------------------------------------------+
//| Genere le rapport et l'ecrit dans le fichier TXT                  |
//+------------------------------------------------------------------+
void WriteAnalysis()
{
   double   bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double   ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double   spread = ask - bid;
   double   stopsLvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL)*_Point;
   datetime now  = TimeCurrent();
   if(bid <= 0) return;

   //--- remise a zero
   ArrayResize(g_confLvl,0);  ArrayResize(g_confTag,0);
   ArrayResize(g_tgtUpLvl,0); ArrayResize(g_tgtUpTag,0);
   ArrayResize(g_tgtUpTaken,0); ArrayResize(g_tgtUpTf,0);
   ArrayResize(g_tgtDnLvl,0); ArrayResize(g_tgtDnTag,0);
   ArrayResize(g_tgtDnTaken,0); ArrayResize(g_tgtDnTf,0);
   g_alerts = "";
   g_pdh=0; g_pdl=0; g_pwh=0; g_pwl=0; g_pmh=0; g_pml=0;
   for(int z = 0; z < TFCOUNT; z++){ ResetZone(g_bullPOI[z]); ResetZone(g_bearPOI[z]); g_tf[z].ok = false; }

   //--- synthetiques Deriv : pas de narration institutionnelle
   string sym = _Symbol;
   g_synthetic = (StringFind(sym,"Volatility") >= 0 || StringFind(sym,"Boom") >= 0 ||
                  StringFind(sym,"Crash") >= 0 || StringFind(sym,"Step") >= 0 ||
                  StringFind(sym,"Jump") >= 0 || StringFind(sym,"Range Break") >= 0);

   MqlDateTime dtNow; TimeToStruct(now, dtNow);
   string dayNames[7] = {"Dimanche","Lundi","Mardi","Mercredi","Jeudi","Vendredi","Samedi"};
   if(dtNow.day_of_week == 5 && dtNow.hour >= 20)
      g_alerts += "  - Vendredi soir : liquidite reduite a l'approche du week-end\n";
   if(dtNow.day_of_week == 6 || dtNow.day_of_week == 0)
      g_alerts += "  - Week-end : liquidite reduite, spreads elargis possibles\n";

   //--- P0 : contexte
   string body = "";
   body += "############################################################\n";
   body += "#  ANALYSE SMART MONEY CONCEPTS MULTI-TIMEFRAME (v1.04)\n";
   body += "#  Conforme PROTOCOLE_SMC_ICT : P1 structure par pullbacks\n";
   body += "#  valides, P2 liquidite ponderee, P3 POI 6 criteres,\n";
   body += "#  P4 dealing range structurel, P6 5 portes, P7 R:R apres\n";
   body += "#  spread. P5 (temps / sessions / killzones) NON TRAITEE.\n";
   body += "#  PLANS : un plan chiffre par ECHELLE (MN1, W1, D1, H4).\n";
   body += "#  TENDANCE : par CLASSE MAJOR (MN1/W1/D1), MEDIUM (H4/H1)\n";
   body += "#  et MINOR (M30/M15/M5/M1).\n";
   body += "############################################################\n";
   body += "----- P0 CONTEXTE -----\n";
   body += StringFormat("Symbole : %s (digits %d)\n", _Symbol, _Digits);
   body += StringFormat("Date/Heure SERVEUR : %s (%s) - aucune conversion UTC n'est faite, aucune session n'est deduite\n",
             TimeToString(now, TIME_DATE|TIME_SECONDS), dayNames[dtNow.day_of_week]);
   body += StringFormat("Bid %s | Ask %s | Spread %s | stops_level %s\n", P(bid), P(ask), P(spread), P(stopsLvl));
   body += StringFormat("Solde compte : %.2f %s | risque parametre : %.2f%%\n",
             AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoString(ACCOUNT_CURRENCY), InpRiskPercent);
   body += "Toutes les structures sont calculees sur BOUGIES CLOTUREES (la bougie en cours n'est jamais un point de structure).\n";
   body += "Une cassure n'existe qu'en CLOTURE DE CORPS ; une meche ne casse rien, elle deplace le niveau a franchir.\n\n";

   body += "LEGENDE : OB=Order Block, FVG=Fair Value Gap, CE=Consequent Encroachment (milieu de zone, prix d'entree\n";
   body += "limite par defaut), BOS=cassure de structure (continuation), CHoCH=changement de caractere (avertissement,\n";
   body += "n'inverse PAS la tendance), IDM=inducement (liquidite mineure a prendre AVANT d'entrer), SCOB/IFC=bougie\n";
   body += "unique qui balaye et cloture au-dela, Breaker=OB echoue joue dans l'autre sens, BSL/SSL=liquidite\n";
   body += "acheteuse/vendeuse, EQH/EQL=egalites de hauts/bas. Premium >55%, Discount <45%, OTE 0.62-0.79.\n";
   body += "CLASSES : MAJOR=MN1/W1/D1 (biais de fond), MEDIUM=H4/H1 (contexte de swing), MINOR=M30/M15/M5/M1\n";
   body += "(declenchement). ECHELLE DU PLAN : le TF dont proviennent le POI, le range, l'ATR et l'IDM du plan ;\n";
   body += "TF DIRECTEUR : celui juste au-dessus, interroge par la porte P1 ; DECLENCHEURS : les deux TF juste\n";
   body += "en dessous, interroges par la porte P5.\n\n";

   body += DailyContext(bid);

   //--- P1 a P4 par timeframe
   string mtf = "";
   for(int k = 0; k < TFCOUNT; k++)
      mtf += AnalyzeSMC(k, g_tfs[k], g_tfNames[k], bid);

   //--- alignement HTF (comptage, PAS de score compensatoire)
   int bull = 0, bear = 0, neutral = 0;
   for(int k = 0; k < TFCOUNT; k++)
   {
      if(!g_tf[k].ok){ continue; }
      if(g_tf[k].trend > 0) bull++; else if(g_tf[k].trend < 0) bear++; else neutral++;
   }
   int htfBull = 0, htfBear = 0;
   for(int k = IDX_D1; k <= IDX_H1; k++)
   {
      if(!g_tf[k].ok) continue;
      if(g_tf[k].trend > 0) htfBull++; else if(g_tf[k].trend < 0) htfBear++;
   }
   string htfTxt;
   if(htfBull == 3)      htfTxt = "D1+H4+H1 ALIGNES HAUSSIERS";
   else if(htfBear == 3) htfTxt = "D1+H4+H1 ALIGNES BAISSIERS";
   else                  htfTxt = StringFormat("D1/H4/H1 NON alignes (%d haussier(s), %d baissier(s))", htfBull, htfBear);

   body += "==================== SYNTHESE ====================\n";
   body += "----- STRUCTURE TOP-DOWN -----\n";
   for(int k = 0; k < TFCOUNT; k++) body += TopDownLine(k);
   body += StringFormat("Alignement : %s | tous TF : %d haussiers, %d baissiers, %d indetermines\n",
             htfTxt, bull, bear, neutral);
   body += "Rappel : l'alignement est un COMPTAGE, pas un score. Aucune moyenne ponderee n'est calculee -\n";
   body += "les portes P1-P5 sont binaires et non compensatoires.\n\n";

   //--- tendance par classe : renseigne g_clsTrend, utilise ensuite par les plans
   body += BuildClassTrends();
   body += "\n";

   body += "----- LE RECIT -----\n";
   body += BuildNarrative(bid);
   body += "\n";

   if(g_alerts != "")
   {
      body += "----- ALERTES -----\n";
      body += g_alerts;
      body += "\n";
   }

   //--- POI retenus sur les TF du plan
   body += "----- POI RETENUS (MN1 / W1 / D1 / H4 / H1) -----\n";
   for(int k = IDX_MN1; k <= IDX_H1; k++)
   {
      if(!g_tf[k].ok) continue;
      body += "  " + g_tfNames[k] + " achat : ";
      if(g_bullPOI[k].valid) body += DescribeZone(g_bullPOI[k]); else body += "aucun\n";
      body += "  " + g_tfNames[k] + " vente : ";
      if(g_bearPOI[k].valid) body += DescribeZone(g_bearPOI[k]); else body += "aucun\n";
   }
   body += "\n";

   if(InpAddConfluence)
   {
      body += "----- CONFLUENCE DES POI ET DE LA LIQUIDITE -----\n";
      body += BuildConfluence(bid, (g_tf[IDX_H1].ok ? g_tf[IDX_H1].atr : 0.0));
      body += "\n";
   }

   if(InpAddTradePlan)
   {
      body += "==================== P7 PLANS CHIFFRES PAR ECHELLE ====================\n";
      body += "Un plan complet (achat ET vente) est produit pour CHAQUE echelle de travail : MN1, W1, D1 (classe\n";
      body += "MAJOR) et H4 (classe MEDIUM). Chaque plan est autonome - il n'utilise que le POI, le dealing range,\n";
      body += "l'ATR, l'IDM et la position premium/discount de SON timeframe. Les echelles MINOR (M30 a M1) ne\n";
      body += "portent aucun plan : elles ne servent que de declencheur (porte P5).\n";
      body += StringFormat("Tendance par classe : %s\n\n", ClassAlignLine());
      for(int p = 0; p < PLANCOUNT; p++)
      {
         int kp = g_planTF[p];
         body += StringFormat("############ ECHELLE %s - classe %s - tendance de l'echelle %s ############\n",
                   g_tfNames[kp], ClassName(ClassOfIdx(kp)),
                   (g_tf[kp].ok ? TrendWord(g_tf[kp].trend) : "ECARTEE (donnees insuffisantes)"));
         body += BuildPlanFor( 1, kp, g_planBias[p], g_planC1[p], g_planC2[p], bid, spread, stopsLvl);
         body += BuildPlanFor(-1, kp, g_planBias[p], g_planC1[p], g_planC2[p], bid, spread, stopsLvl);
      }
      body += "Sequence d'execution : 1) POI HTF identifie  2) le prix prend l'IDM au passage  3) sweep de la\n";
      body += "liquidite dans le POI  4) CHoCH LTF en cloture de corps  5) entree au CE du FVG/OB qui a produit ce\n";
      body += "CHoCH  6) SL au-dela de la meche de balayage + tampon  7) TP sur la liquidite opposee (extreme FAIBLE).\n";
      body += "Le prix rebondit souvent sur l'order flow SANS atteindre le bloc fin : ne jamais supposer la touche exacte.\n";
   }
   body += "==================================================\n\n";

   body += mtf;

   body += "############################################################\n";
   body += "# FIN DU RAPPORT\n";
   body += "# Demande suggeree a Claude :\n";
   body += "#  \"Applique le PROTOCOLE_SMC_ICT a ce rapport. Donne la\n";
   body += "#   tendance par CLASSE (MAJOR / MEDIUM / MINOR) et dis ou\n";
   body += "#   elles se contredisent. Puis, POUR CHAQUE ECHELLE (MN1,\n";
   body += "#   W1, D1, H4) : verifie la chaine P1->P4, donne l'etat des\n";
   body += "#   5 portes, nomme la porte fermee et la condition exacte\n";
   body += "#   qui l'ouvrirait, et livre le plan chiffre - entree, SL,\n";
   body += "#   TP1-3, R:R apres spread, lots, invalidation ecrite.\n";
   body += "#   Termine en classant les echelles de la plus prete a la\n";
   body += "#   moins prete. P5 (temps) n'est pas traitee.\"\n";
   body += "# Rappels : conformite n'est pas une probabilite ; aucun\n";
   body += "# ordre n'est envoye par cet outil (lecture seule).\n";
   body += "############################################################\n";

   int flags = FILE_WRITE|FILE_TXT|FILE_ANSI;
   if(InpUseCommonFolder) flags |= FILE_COMMON;
   int fh = FileOpen(InpFileName, flags);
   if(fh == INVALID_HANDLE)
   {
      Print("Erreur ouverture fichier : ", GetLastError());
      return;
   }
   FileWriteString(fh, body);
   FileClose(fh);

   if(InpShowComment)
      Comment(StringFormat("SMC AZBI v1.04 (protocole SMC-ICT)\nSymbole : %s\n%s\nClasses : MAJOR %s / MEDIUM %s / MINOR %s\nTF : %d haussiers / %d baissiers / %d indetermines\nPlans : MN1, W1, D1, H4\nFichier : %s\nDerniere maj (serveur) : %s",
              _Symbol, htfTxt,
              TrendWord(g_clsTrend[CLS_MAJOR]), TrendWord(g_clsTrend[CLS_MEDIUM]), TrendWord(g_clsTrend[CLS_MINOR]),
              bull, bear, neutral, InpFileName, TimeToString(now, TIME_SECONDS)));
}
//+------------------------------------------------------------------+

