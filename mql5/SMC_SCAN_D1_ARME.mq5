//+------------------------------------------------------------------+
//|                                          SMC_SCAN_D1_ARME.mq5     |
//|   SCANNER MULTI-INSTRUMENTS : quels symboles du broker ont un     |
//|   POI DAILY deja ARME, pret a trader ?                            |
//|   Meme moteur que SMC_D1_POI_ARME, applique a toute la cote.      |
//+------------------------------------------------------------------+
//  PRINCIPE
//   Un scan complet de plusieurs centaines de symboles x 4 timeframes
//   ne tient pas dans un tick de timer : il gelerait le terminal. Le
//   scanner est donc INCREMENTAL - il traite InpPerTick symboles par
//   reveil, avance un curseur, et boucle. Chaque ligne du tableau
//   porte son horodatage : on voit ce qui est frais et ce qui ne l'est
//   pas encore. Un cycle complet prend typiquement 1 a 3 minutes ; le
//   tableau, lui, reste lisible en permanence.
//
//  ETATS (du plus froid au plus chaud)
//   AUCUN POI   - rien d'exploitable en D1
//   APPROCHE    - POI D1 valide, prix pas encore dedans, portes fermees
//   DANS/NON    - le prix EST dans le POI mais une porte est fermee.
//                 L'oeil dit oui, le protocole dit non, en nommant la
//                 porte.
//   PRET        - P1-P4 ouvertes + R:R valide, mais le prix n'est PAS
//                 encore dans le POI. C'est un ARME auquel il ne manque
//                 que la venue du prix : plan complet, a mettre sous
//                 alerte. La colonne dATR dit a quelle distance.
//   ARME        - P1-P4 ouvertes + R:R valide, prix DANS le POI, il ne
//                 manque QUE le declencheur H4/H1
//   DECLENCHE   - les 5 portes sont ouvertes, executable maintenant
//
//  DEFINITION D'UN POI D1 ARME (cumulatives)
//   1. le prix est PHYSIQUEMENT dans le POI (tolerance x ATR D1)
//   2. P1 biais W1 dans le sens
//   3. P2 IDM D1 du cote du trade BALAYE
//   4. P3 POI non mitige, avec imbalance
//   5. P4 le POI LUI-MEME du bon cote du dealing range D1
//   +  R:R apres spread >= plancher, SL degageant la liquidite intacte
//
//  /!\ ACCES A L'HISTORIQUE
//   Lire les bougies d'un symbole exige qu'il soit selectionne dans le
//   Market Watch. Avec InpScanAll = true, le scanner AJOUTE les symboles
//   du broker au Market Watch. C'est un effet de bord visible et voulu ;
//   mettre InpScanAll = false pour ne scanner que le Market Watch actuel.
//
//   Trois situations DIFFERENTES, qu'il ne faut jamais confondre :
//    a) serie pas encore synchronisee -> la donnee arrive, on repassera.
//       C'est le seul cas qui consomme un essai.
//    b) serie synchronisee mais COURTE -> le broker n'a pas plus
//       d'historique, et il n'en aura pas demain non plus. Attendre est
//       inutile : verdict immediat. Une action americaine plafonnee a
//       236 bougies D1 n'a que ~50 bougies W1 ; exiger 60 semaines
//       revenait a exclure definitivement tout le catalogue actions et
//       les synthetiques recents, avec le message trompeur "chargement".
//    c) D1 trop court -> la seule serie vraiment obligatoire manque,
//       aucun verdict possible.
//   W1, H4 et H1 sont FACULTATIFS : s'ils manquent, le symbole est
//   quand meme analyse et la porte concernee le dit explicitement
//   (P1(W1 39b), P5(LTF indispo)) plutot que de se fermer en silence.
//
//  LECTURE SEULE. Aucun ordre n'est jamais envoye.
//+------------------------------------------------------------------+
#property copyright "SMC AZBI"
#property version   "1.31"
#property description "Scanner multi-instruments : detecte sur TOUTE la cote du broker les symboles dont le POI DAILY est deja arme (P1-P4 ouvertes, R:R valide) et ceux dont le declencheur vient de tomber. Incremental, lecture seule."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

//--- Perimetre du scan
input bool    InpScanAll       = true;  // Scanner TOUS les symboles du broker (sinon Market Watch)
input string  InpFilterInclude = "";    // Ne garder que les symboles contenant ceci (vide = tous)
input string  InpFilterExclude = "";    // Exclure les symboles contenant ceci (separes par ,)
input int     InpMaxSymbols    = 600;   // Plafond de symboles scannes
input int     InpMaxLoadTries  = 12;    // Tentatives de SYNCHRONISATION avant abandon
input int     InpPerTick       = 10;    // Symboles traites par reveil
input int     InpRefreshSec    = 3;     // Periode du timer (secondes)
//--- Historique minimum par timeframe
//    D1 est obligatoire. W1/H4/H1 sont facultatifs : en dessous du seuil
//    le TF est declare indisponible et la porte qui en depend le dit.
//    W1 a 24 : une tendance hebdo se lit sur 6 mois ; exiger davantage
//    exclut les instruments recents sans rien apporter a la mesure.
input int     InpMinBarsD1     = 60;    // Bougies D1 minimum (obligatoire)
input int     InpMinBarsW1     = 24;    // Bougies W1 minimum (sinon P1 indisponible)
input int     InpMinBarsH4     = 60;    // Bougies H4 minimum (sinon P5 partiel)
input int     InpMinBarsH1     = 60;    // Bougies H1 minimum (sinon P5 partiel)
//--- Detection
input int     InpBarsD1        = 400;   // Bougies D1 demandees
input int     InpBarsHTF       = 300;   // Bougies W1 / H4 / H1 demandees
input int     InpATRPeriod     = 14;    // Periode ATR (Wilder)
input double  InpPOITolATR     = 0.10;  // Tolerance d'entree dans le POI (x ATR D1)
input int     InpTriggerMaxAge = 10;    // Age max du declencheur H4/H1 (bougies)
//--- Structure
input double  InpSigD1         = 4.0;   // sig D1 (x ATR)
input double  InpSigW1         = 4.0;   // sig W1
input double  InpSigH4         = 3.5;   // sig H4
input double  InpSigH1         = 3.0;   // sig H1
input double  InpFVGMinATR     = 0.10;  // FVG minimum (x ATR)
input double  InpEQTolATR      = 0.15;  // Tolerance amas EQH/EQL (x ATR)
input double  InpPOIMinScore   = 0.60;  // Score minimum pour que la porte P3 s'ouvre (tous types)
input double  InpPOIProxATR    = 3.00;  // Distance a laquelle un POI vaut moitie moins (x ATR)
input double  InpLiqBehindATR  = 2.00;  // Liquidite derriere le POI (x ATR max)
//--- Premium / discount
input double  InpDeadZoneLo    = 40.0;  // Discount sous ce %
input double  InpDeadZoneHi    = 60.0;  // Premium au-dessus de ce %
//--- Risque
input double  InpSLBufferATR   = 0.15;  // Tampon SL (x ATR D1)
input double  InpSLMinATR      = 0.50;  // Stop minimum (x ATR D1)
input double  InpSLClearATR    = 1.00;  // Degager la liquidite intacte jusqu'a (x ATR)
//    Le SL degage deja l'IDM et les amas EQH/EQL. L'option ci-dessous y
//    ajoute le dernier swing intact DERRIERE le POI. C'est plus sur, mais
//    ce n'est pas un detail : sur un echantillon reel le stop s'elargit
//    d'un facteur 3 et le R:R suit (GBPSGD 5.82 -> 1.79), ce qui fait
//    sortir des plans de l'etat PRET. Choix de strategie, donc desactive
//    par defaut : a activer volontairement, apres comparaison.
input bool    InpSLClearSwing  = false; // Degager AUSSI le dernier swing intact derriere le POI
input double  InpRiskPercent   = 1.0;   // Risque par trade (%)
input double  InpMinRR         = 3.0;   // R:R plancher apres spread
input double  InpMaxSpreadATR  = 0.15;  // Rejet si spread > (x ATR D1)
input bool    InpVetoAntiSpike = true;  // Veto : jamais contre le sens du spike (Boom/Crash/DEX/Skew)
//--- Sorties
//    Le filtre s'applique a l'ECRAN ET AU FICHIER. Les compteurs de l'en-tete
//    restent complets : ce qui est masque est toujours annonce, jamais perdu
//    en silence.
enum ENUM_FILTRE
{
   AFF_TOUT      = 0,   // Tout
   AFF_PRET_PLUS = 1,   // PRET + ARME + DECLENCHE
   AFF_ARME_PLUS = 2,   // ARME + DECLENCHE
   AFF_PRET_SEUL = 4,   // PRET uniquement - plans complets en attente de prix
   AFF_ARME_SEUL = 5,   // ARME uniquement - prix dans la zone
   AFF_DECLENCHE = 3,   // DECLENCHE uniquement - executable maintenant
   AFF_DANS_SEUL = 6    // DANS/NON uniquement - le protocole refuse, il dit pourquoi
};
input int     InpShowRows      = 18;    // Lignes affichees sur le graphique
input ENUM_FILTRE InpFiltre    = AFF_TOUT; // Ce que le tableau affiche
input bool    InpAlertOnReady  = false; // Alerte au passage a PRET
input bool    InpAlertOnArm    = true;  // Alerte au passage a ARME
input bool    InpAlertOnFire   = true;  // Alerte au passage a DECLENCHE
input bool    InpPushNotif     = false; // Notification push
input bool    InpWriteFile     = true;  // Ecrire le tableau complet dans un fichier
input int     InpWriteEverySec = 30;    // Periode minimum d'ecriture du fichier (s)
input string  InpFileName      = "SMC_SCAN_D1.txt"; // Fichier de sortie

//--- Etats (l'ordre EST la hierarchie : il pilote le tri)
#define ST_NODATA    0
#define ST_NO_POI    1
#define ST_APPROACH  2
#define ST_IN_NOTARM 3
#define ST_READY     4
#define ST_ARMED     5
#define ST_FIRED     6

#define POI_OB   0
#define POI_FVG  1
#define POI_BRK  2
#define POI_SCOB 3

//--- Disponibilite d'une serie
#define TF_OK      0
#define TF_LOADING 1
#define TF_SHORT   2

#define SWEEP_WINDOW 10
#define DENS_MIN 15.0
#define DENS_MAX 25.0
#define DENS_TRIG_MIN 12.0
#define DENS_TRIG_MAX 30.0
#define DENS_STEP_UP   1.12
#define DENS_STEP_DOWN 0.90

#define MIN_BARS_ABS 20   // en dessous, aucune structure n'est calculable

//+------------------------------------------------------------------+
//| POIDS DU SCORE D'UN POI - somme des poids de base = 1.00           |
//|  Un POI n'est pas bon parce qu'il est proche : il est bon parce    |
//|  qu'il porte les traces de ce qui l'a cree. Chaque composante est  |
//|  une trace mesurable, aucune n'est un avis.                        |
//|  Le bonus de confluence s'ajoute par-dessus, score plafonne a 1.   |
//+------------------------------------------------------------------+
#define W_BASE   0.20   // la zone existe et n'a pas ete mitigee
#define W_IMB    0.20   // desequilibre : sans lui, simple chevauchement
#define W_LIQ    0.15   // la zone s'est formee apres une prise de liquidite
#define W_BOS    0.20   // la zone a PRODUIT une cassure de structure
#define W_THICK  0.15   // epaisseur utile (seuil deduit, voir ScoreZone)
#define W_FRESH  0.10   // fraicheur
#define W_CONF   0.10   // bonus : zones d'un autre type superposees

#define POI_FRESH_FULL  20   // bougies : credit de fraicheur plein
#define POI_FRESH_ZERO 120   // bougies : credit de fraicheur nul
#define POI_BOS_WINDOW  20   // bougies apres la zone ou chercher la cassure

//+------------------------------------------------------------------+
struct Swing { int idx; double price; bool isHigh; bool broken; bool swept; bool strong; };
struct SBreak{ int idx; int dir; double level; string label; };

struct Zone
{
   bool   valid; int type; int dir;
   double lo, hi, ce; int idx; double score;
   bool   imb, liqTaken, mitig, sBreak;
   int    conf;                       // zones d'un AUTRE type superposees
   double posPct;
   bool   liqBehind; double lqbLvl, lqbDist, lqbATR;
};

struct TFCtx
{
   bool   ok; int bars; double atr; int trend;
   int    lastDir, lastAge; string lastLabel;
   double rangeLo, rangeHi; bool expansion;
   double idmUp, idmDn; bool idmUpTaken, idmDnTaken;
   double idmLiveUp, idmLiveDn;
   double strongHi, strongLo, weakHi, weakLo;
   double eqhLvl, eqlLvl; int eqhCnt, eqlCnt; bool eqhTaken, eqlTaken;
};

//--- une ligne de resultat par symbole
struct ScanRow
{
   string   sym;
   int      state;
   int      prevState;
   int      dir;
   bool     hasPlan;
   double   entry, sl, tp1, rr, lots, riskReal, distATR, riskATR, score;
   int      gates, volDig;
   string   poiName, missing, note, lotWarn, trigTag;
   datetime updated;
   bool     everScanned;     // une ligne a deja ete produite pour ce symbole
   bool     hasVerdict;      // les portes ont deja ete evaluees au moins une fois
   int      tries;           // tentatives de SYNCHRONISATION (remis a zero des que ca marche)
};

ScanRow  g_rows[];
int      g_order[];          // ordre d'affichage, conserve d'un rendu a l'autre
int      g_cursor  = 0;
int      g_nSym    = 0;
int      g_cycles  = 0;
bool     g_cycleJustDone = false;
datetime g_lastWrite = 0;
string   g_rule = "";
string   g_alertMsg[];

//+------------------------------------------------------------------+
//| SENS DU SPIKE des synthetiques a spikes programmes.               |
//|  Sur ces instruments le processus generateur produit des mouvements|
//|  brutaux TOUJOURS DANS LE MEME SENS. Tenir une position contre ce  |
//|  sens, c'est accepter un risque que ni le SL ni la structure ne    |
//|  couvrent : le spike traverse le stop en un tick. La geometrie SMC |
//|  reste valable sur ces actifs, pas la symetrie du risque.          |
//|  Renvoie +1 (spikes vers le haut), -1 (vers le bas), 0 (aucun).    |
//|  Comparaison en MAJUSCULES : c'est le seul garde-fou vraiment      |
//|  critique du fichier, il ne doit pas tomber sur un renommage de    |
//|  casse cote broker ("Skewed Step" vs "Skew Step").                 |
//+------------------------------------------------------------------+
int SpikeDirOf(string sym)
{
   string u = sym;
   StringToUpper(u);

   //--- BOOM et CRASH : aucun mot courant ne les contient, la recherche
   //    par sous-chaine est sans risque et tolere les noms colles.
   if(StringFind(u, "BOOM")  >= 0) return(1);    // spikes haussiers
   if(StringFind(u, "CRASH") >= 0) return(-1);   // spikes baissiers

   //--- DEX, UP et DOWN doivent etre des MOTS ENTIERS. "INDEX" contient
   //    "DEX", et tous les synthetiques Deriv finissent par "Index" :
   //    une recherche par sous-chaine faisait de "USDJPY RSI Trend Down
   //    Index" un instrument a spikes, et surtout captait les
   //    "Skew Step ... Up" avant leur propre regle - ce qui INVERSAIT
   //    leur sens de spike. Un veto inverse est pire que pas de veto :
   //    il autorise precisement le trade que la regle interdit.
   string tok[];
   int nt = StringSplit(u, ' ', tok);
   bool isDex = false, dn = false, up = false;
   for(int i = 0; i < nt; i++)
   {
      if(tok[i] == "DEX")  isDex = true;
      if(tok[i] == "DOWN") dn    = true;
      if(tok[i] == "UP")   up    = true;
   }
   if(isDex)
   {
      if(dn) return(-1);
      if(up) return(1);
   }
   //--- "Skew Step ... Up" = hausse GRADUELLE, chute BRUTALE -> spike vers le bas
   if(StringFind(u, "SKEW") >= 0 && StringFind(u, "STEP") >= 0)
   {
      if(dn) return(1);
      if(up) return(-1);
   }
   return(0);
}

//+------------------------------------------------------------------+
//| DISPONIBILITE REELLE D'UNE SERIE                                   |
//|  MT5 telecharge l'historique de facon ASYNCHRONE : le premier      |
//|  CopyRates ne fait que DECLENCHER le telechargement et renvoie 0   |
//|  bougie. Conclure "historique insuffisant" a cet instant est faux. |
//|  Mais l'inverse est tout aussi faux : une serie SYNCHRONISEE et    |
//|  courte ne grandira jamais, et la declarer "en chargement" cycle   |
//|  apres cycle est un mensonge qui finit par condamner le symbole.   |
//|  Les deux cas sont donc distingues, et seul TF_LOADING justifie    |
//|  d'attendre.                                                       |
//+------------------------------------------------------------------+
int TFState(string sym, ENUM_TIMEFRAMES tf, int minBars, int &avail)
{
   avail = Bars(sym, tf);                       // declenche le chargement si besoin
   long sync = 0;
   bool isSync = SeriesInfoInteger(sym, tf, SERIES_SYNCHRONIZED, sync) && sync != 0;
   if(!isSync)         return(TF_LOADING);
   if(avail < minBars) return(TF_SHORT);
   return(TF_OK);
}

//--- contexte du symbole en cours
string g_sym; int g_dig; double g_point; int g_spikeDir = 0;
int    g_barsW1 = 0, g_barsH4 = 0, g_barsH1 = 0;
TFCtx  g_d1, g_w1, g_h4, g_h1;
Zone   g_poiBuy, g_poiSell;
double g_tgtUp[];  string g_tgtUpTag[];  bool g_tgtUpTaken[];
double g_tgtDn[];  string g_tgtDnTag[];  bool g_tgtDnTaken[];

//+------------------------------------------------------------------+
string P(double v){ return(DoubleToString(v, g_dig)); }

string Fit(string s, int n)
{
   if(StringLen(s) > n) return(StringSubstr(s, 0, n));
   return(s);
}

string Rule(int n)
{
   string s = "";
   for(int i = 0; i < n; i++) s += "-";
   return(s);
}

double WilderATR(const MqlRates &r[], int total, int period)
{
   if(period < 2 || total < period+3) return(0.0);
   int i = total-2; double sum = 0.0; int cnt = 0;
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

double PosOfLevel(double lvl, double rLo, double rHi)
{
   if(rLo <= 0.0 || rHi <= 0.0 || rHi <= rLo) return(50.0);
   return((lvl-rLo)/(rHi-rLo)*100.0);
}
bool   IsDiscount(double p){ return(p >= 0.0   && p < InpDeadZoneLo); }
bool   IsPremium (double p){ return(p <= 100.0 && p > InpDeadZoneHi); }
string ZoneWord(double p)
{
   if(p < 0.0 || p > 100.0) return("HORS RANGE");
   if(IsPremium(p))  return("PREMIUM");
   if(IsDiscount(p)) return("DISCOUNT");
   return("ZONE MORTE");
}
bool PosOKFor(int dir, double p, bool expansion)
{
   if(expansion) return(false);
   if(p < 0.0 || p > 100.0) return(false);
   return((dir > 0 && IsDiscount(p)) || (dir < 0 && IsPremium(p)));
}
string PoiName(int t)
{
   if(t == POI_BRK)  return("Breaker");
   if(t == POI_SCOB) return("SCOB");
   if(t == POI_FVG)  return("FVG");
   return("OB");
}
int PoiRank(int t)
{
   if(t == POI_BRK)  return(3);
   if(t == POI_SCOB) return(2);
   if(t == POI_FVG)  return(1);
   return(0);
}

//+------------------------------------------------------------------+
void PushSwing(Swing &arr[], int idx, double price, bool isHigh)
{
   int n = ArraySize(arr); ArrayResize(arr, n+1);
   arr[n].idx=idx; arr[n].price=price; arr[n].isHigh=isHigh;
   arr[n].broken=false; arr[n].swept=false; arr[n].strong=false;
}

void FindPullbackSwings(const MqlRates &r[], int total, Swing &sw[])
{
   ArrayResize(sw,0);
   if(total < 8) return;
   int start = total-1, ext = start, state = 1;
   for(int i = start-1; i >= 1; i--)
   {
      if(state > 0)
      {
         if(r[i].high >= r[ext].high){ ext = i; continue; }
         if(r[i].low < r[i+1].low){ PushSwing(sw, ext, r[ext].high, true); state = -1; ext = i; }
      }
      else
      {
         if(r[i].low <= r[ext].low){ ext = i; continue; }
         if(r[i].high > r[i+1].high){ PushSwing(sw, ext, r[ext].low, false); state = 1; ext = i; }
      }
   }
   int ns = ArraySize(sw);
   if(ns > 1){ for(int q = 0; q < ns-1; q++) sw[q] = sw[q+1]; ArrayResize(sw, ns-1); }
   else ArrayResize(sw,0);
}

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
         bool pe = (fr[k].isHigh ? (fr[k].price > st[m-1].price) : (fr[k].price < st[m-1].price));
         if(pe){ st[m-1].idx = fr[k].idx; st[m-1].price = fr[k].price; }
      }
      else if(thr <= 0.0 || MathAbs(fr[k].price - st[m-1].price) >= thr)
         PushSwing(st, fr[k].idx, fr[k].price, fr[k].isHigh);
   }
}

void PushBreak(SBreak &arr[], int idx, int dir, double level)
{
   int n = ArraySize(arr); ArrayResize(arr, n+1);
   arr[n].idx=idx; arr[n].dir=dir; arr[n].level=level; arr[n].label="";
}

//  Le niveau a franchir MONTE sur la meche de balayage : apres un sweep,
//  casser le niveau d'origine ne prouve rien, sa liquidite est deja prise.
//
//  NOTE - point volontairement NON modifie. Quand le dernier balayage
//  date de plus de SWEEP_WINDOW bougies, sweepExt est reinitialise a
//  l'extreme de la bougie courante, qui peut etre PLUS BAS que le sweep
//  precedent : le seuil redescend alors sous un sommet deja balaye, ce
//  qui contredit la regle enoncee ci-dessus. Cela peut aussi se lire
//  comme un re-ancrage volontaire (un sweep tres ancien n'engage plus
//  la structure actuelle). Trancher deplacerait BOS, CHoCH, IDM, dealing
//  range et POI sur tous les symboles et tous les TF : la question est
//  posee, la reponse appartient au proprietaire de la strategie.
void ScanStructure(const MqlRates &r[], Swing &st[], SBreak &ev[], int &trend)
{
   ArrayResize(ev,0); trend = 0;
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      double L = st[s].price, sweepExt = L, Lbrk = L;
      int lastSweep = -1;
      st[s].broken=false; st[s].strong=false; st[s].swept=false;
      for(int j = st[s].idx-1; j >= 1; j--)
      {
         bool wick = st[s].isHigh ? (r[j].high  > L)    : (r[j].low   < L);
         bool body = st[s].isHigh ? (r[j].close > Lbrk) : (r[j].close < Lbrk);
         if(body){ PushBreak(ev, j, (st[s].isHigh?1:-1), L); st[s].broken = true; break; }
         if(wick)
         {
            if(lastSweep < 0 || (lastSweep - j) > SWEEP_WINDOW)
               sweepExt = (st[s].isHigh ? r[j].high : r[j].low);
            else
               sweepExt = st[s].isHigh ? MathMax(sweepExt, r[j].high) : MathMin(sweepExt, r[j].low);
            lastSweep = j; st[s].swept = true; Lbrk = sweepExt;
         }
      }
      if(st[s].broken) st[s].swept = false;
   }
   int m = ArraySize(ev);
   for(int a = 0; a < m-1; a++)
      for(int b = a+1; b < m; b++)
         if(ev[b].idx > ev[a].idx){ SBreak t=ev[a]; ev[a]=ev[b]; ev[b]=t; }
   int pending = 0;
   for(int e = 0; e < m; e++)
   {
      int d = ev[e].dir;
      if(trend == 0)        { ev[e].label="BOS";   trend=d; pending=0; }
      else if(d == trend)   { ev[e].label="BOS";   pending=0; }
      else if(pending == d) { ev[e].label="BOS";   trend=d; pending=0; }
      else                  { ev[e].label="CHoCH"; pending=d; }
      int best = -1;
      for(int s = 0; s < n; s++)
      {
         if(st[s].isHigh == (d > 0)) continue;
         if(st[s].idx <= ev[e].idx)  continue;
         if(best < 0 || st[s].idx < st[best].idx) best = s;
      }
      if(best >= 0) st[best].strong = true;
   }
}

void ComputeIDM(const MqlRates &r[], const Swing &fr[], int dir, int anchorIdx,
                double &idm, bool &taken, double &idmLive)
{
   idm = 0.0; taken = false; idmLive = 0.0;
   if(dir == 0) return;
   bool wantHigh = (dir < 0);
   int n = ArraySize(fr), anchor = -1;
   for(int k = n-1; k >= 0; k--)
   {
      if(fr[k].isHigh != wantHigh) continue;
      if(anchorIdx > 0 && fr[k].idx <= anchorIdx) continue;
      anchor = k; break;
   }
   if(anchor < 0)
      for(int k = n-1; k >= 0; k--){ if(fr[k].isHigh == wantHigh){ anchor = k; break; } }
   if(anchor < 0) return;
   idm = fr[anchor].price;
   for(int j = fr[anchor].idx-1; j >= 1; j--)
   {
      if(wantHigh  && r[j].high > idm){ taken = true; break; }
      if(!wantHigh && r[j].low  < idm){ taken = true; break; }
   }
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

void DealingRange(const Swing &st[], double price, double &rHi, double &rLo, bool &expansion)
{
   rHi = 0.0; rLo = 0.0;
   int n = ArraySize(st);
   for(int s = 0; s < n; s++)
   {
      if(st[s].broken) continue;
      if(st[s].isHigh && st[s].price > price){ if(rHi==0.0 || st[s].price < rHi) rHi = st[s].price; }
      if(!st[s].isHigh && st[s].price < price){ if(rLo==0.0 || st[s].price > rLo) rLo = st[s].price; }
   }
   expansion = (rHi <= 0.0 || rLo <= 0.0);
}

void FindLiquidity(const MqlRates &r[], const Swing &fr[], double price, double atr,
                   double &ehL, int &ehC, bool &ehT, double &elL, int &elC, bool &elT)
{
   ehL=0; ehC=0; elL=0; elC=0; ehT=false; elT=false;
   int ehY=-1, elY=-1;
   double tol = (atr > 0) ? atr*InpEQTolATR : price*0.0003;
   int n = ArraySize(fr);
   double ehD = DBL_MAX;
   for(int a = 0; a < n; a++)
   {
      if(!fr[a].isHigh || fr[a].price <= price) continue;
      int cc=1; double sum=fr[a].price; int young=fr[a].idx;
      for(int b = 0; b < n; b++)
      {
         if(b==a || !fr[b].isHigh) continue;
         if(MathAbs(fr[b].price - fr[a].price) < tol){ cc++; sum+=fr[b].price; if(fr[b].idx<young) young=fr[b].idx; }
      }
      if(cc >= 2){ double lvl=sum/cc, dd=lvl-price; if(dd>0 && dd<ehD){ ehD=dd; ehL=lvl; ehC=cc; ehY=young; } }
   }
   double elD = DBL_MAX;
   for(int a = 0; a < n; a++)
   {
      if(fr[a].isHigh || fr[a].price >= price) continue;
      int cc=1; double sum=fr[a].price; int young=fr[a].idx;
      for(int b = 0; b < n; b++)
      {
         if(b==a || fr[b].isHigh) continue;
         if(MathAbs(fr[b].price - fr[a].price) < tol){ cc++; sum+=fr[b].price; if(fr[b].idx<young) young=fr[b].idx; }
      }
      if(cc >= 2){ double lvl=sum/cc, dd=price-lvl; if(dd>0 && dd<elD){ elD=dd; elL=lvl; elC=cc; elY=young; } }
   }
   if(ehL > 0 && ehY > 0) for(int j = ehY-1; j >= 1; j--) if(r[j].high > ehL){ ehT = true; break; }
   if(elL > 0 && elY > 0) for(int j = elY-1; j >= 1; j--) if(r[j].low  < elL){ elT = true; break; }
}

//+------------------------------------------------------------------+
void ResetZone(Zone &z)
{
   z.valid=false; z.type=POI_OB; z.dir=0; z.lo=0; z.hi=0; z.ce=0; z.idx=0; z.score=0;
   z.imb=false; z.liqTaken=false; z.mitig=false; z.sBreak=false; z.conf=0;
   z.posPct=50.0; z.liqBehind=false; z.lqbLvl=0; z.lqbDist=0; z.lqbATR=0;
}

//  Un contexte de TF est GLOBAL et reutilise d'un symbole a l'autre.
//  S'il n'est pas remis a zero quand on renonce a analyser un TF, le
//  contexte du symbole PRECEDENT sert de reponse au symbole courant :
//  la porte P1 repondrait alors sur la tendance W1 d'un autre actif.
void ResetTFCtx(TFCtx &c)
{
   c.ok=false; c.bars=0; c.atr=0; c.trend=0;
   c.lastDir=0; c.lastAge=-1; c.lastLabel="aucune";
   c.rangeLo=0; c.rangeHi=0; c.expansion=true;
   c.idmUp=0; c.idmDn=0; c.idmUpTaken=false; c.idmDnTaken=false;
   c.idmLiveUp=0; c.idmLiveDn=0;
   c.strongHi=0; c.strongLo=0; c.weakHi=0; c.weakLo=0;
   c.eqhLvl=0; c.eqlLvl=0; c.eqhCnt=0; c.eqlCnt=0; c.eqhTaken=false; c.eqlTaken=false;
}

void PushZone(Zone &arr[], Zone &z){ int n=ArraySize(arr); ArrayResize(arr,n+1); arr[n]=z; }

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
int DisplacementAfter(const MqlRates &r[], int i, int dir, int maxBars)
{
   for(int w = 1; w <= maxBars; w++)
   {
      int j = i-w; if(j < 1) break;
      if(dir < 0){ if(r[j].close < r[i].low) return(j); if(r[j].close > r[i].high) return(-1); }
      else       { if(r[j].close > r[i].high) return(j); if(r[j].close < r[i].low)  return(-1); }
   }
   return(-1);
}

//  La zone a-t-elle PRODUIT une cassure de structure dans son sens, dans
//  les bougies qui l'ont suivie ? C'est la difference entre une zone que
//  le prix a traversee et une zone d'ou le marche est reparti en cassant
//  la structure. La seconde porte une empreinte, la premiere non.
bool BreakAfter(const SBreak &ev[], int i, int dir, int maxBars)
{
   int m = ArraySize(ev);
   for(int e = 0; e < m; e++)
      if(ev[e].dir == dir && ev[e].idx < i && ev[e].idx >= i-maxBars) return(true);
   return(false);
}

//+------------------------------------------------------------------+
//| SCORE D'UN POI, sur [0 ; 1]                                        |
//|  Remplace l'ancien bareme, qui donnait 1.00 a TOUT FVG sans le     |
//|  regarder. Consequence mesuree sur un scan reel : 227 des 309 POI  |
//|  retenus etaient des FVG, et 74 d'entre eux etaient si minces que  |
//|  le stop tombait sur son plancher - le R:R affiche ne mesurait     |
//|  alors plus la zone mais le plancher.                              |
//+------------------------------------------------------------------+
double ScoreZone(const Zone &z, double atr)
{
   double s = W_BASE;
   if(z.imb)      s += W_IMB;
   if(z.liqTaken) s += W_LIQ;
   if(z.sBreak)   s += W_BOS;

   //--- EPAISSEUR. Le seuil n'est pas choisi, il se DEDUIT du placement
   //    du stop : l'entree est au milieu de la zone, le stop au-dela du
   //    bord oppose plus le tampon, donc risque = epaisseur/2 + tampon.
   //    Le risque ne depasse le plancher InpSLMinATR qu'a partir de
   //    epaisseur = 2 x (InpSLMinATR - InpSLBufferATR). En dessous, c'est
   //    le plancher qui fixe le risque, pas la zone : le R:R devient
   //    arithmetique et non structurel. Avec les valeurs par defaut :
   //    2 x (0.50 - 0.15) = 0.70 ATR.
   double thickRef = 2.0*(InpSLMinATR - InpSLBufferATR);
   if(thickRef <= 0.0) thickRef = 0.50;
   if(atr > 0.0)
   {
      double t = (z.hi - z.lo)/(thickRef*atr);
      if(t > 1.0) t = 1.0;
      if(t < 0.0) t = 0.0;
      s += W_THICK*t;
   }

   //--- FRAICHEUR. En D1, plein credit jusqu'a un mois, nul au-dela de
   //    six : passe ce delai, le contexte qui a forme la zone a disparu.
   double f = 1.0;
   if(z.idx > POI_FRESH_FULL)
      f = (double)(POI_FRESH_ZERO - z.idx)/(double)(POI_FRESH_ZERO - POI_FRESH_FULL);
   if(f < 0.0) f = 0.0;
   if(f > 1.0) f = 1.0;
   s += W_FRESH*f;

   if(s > 1.0) s = 1.0;
   return(s);
}

//  CONFLUENCE : un FVG loge dans un OB, un OB sur un Breaker. Deux
//  lectures independantes qui designent le meme prix valent mieux qu'une.
//  Se calcule apres coup, une fois toutes les zones construites.
void ApplyConfluence(Zone &zones[])
{
   int n = ArraySize(zones);
   for(int a = 0; a < n; a++)
   {
      if(!zones[a].valid) continue;
      int c = 0;
      for(int b = 0; b < n; b++)
      {
         if(b == a || !zones[b].valid) continue;
         if(zones[b].dir != zones[a].dir) continue;
         if(zones[b].type == zones[a].type) continue;
         if(zones[b].lo <= zones[a].hi && zones[b].hi >= zones[a].lo) c++;
      }
      zones[a].conf = c;
      if(c > 0)
      {
         zones[a].score += (c >= 2) ? W_CONF : W_CONF*0.5;
         if(zones[a].score > 1.0) zones[a].score = 1.0;
      }
   }
}

//  Liquidite intacte DERRIERE le POI : le dernier swing non casse et non
//  balaye au-dela de la zone. C'est ce niveau que le stop doit degager,
//  sans quoi il est pose pile sur la cible du prochain balayage.
void SetLiquidityBehind(const Swing &st[], double level, int dir, double atr, Zone &z)
{
   z.liqBehind=false; z.lqbLvl=0; z.lqbDist=0; z.lqbATR=0;
   if(!InpSLClearSwing) return;          // option inactive : rien a calculer
   double maxD = (atr > 0.0) ? atr*InpLiqBehindATR : 0.0;
   int n = ArraySize(st); double best=0.0, bd=DBL_MAX;
   for(int s = 0; s < n; s++)
   {
      if(st[s].broken || st[s].swept) continue;
      double d = -1.0;
      if(dir > 0 && !st[s].isHigh && st[s].price < level) d = level - st[s].price;
      if(dir < 0 &&  st[s].isHigh && st[s].price > level) d = st[s].price - level;
      if(d < 0.0) continue;
      if(maxD > 0.0 && d > maxD) continue;
      if(d < bd){ bd = d; best = st[s].price; }
   }
   if(best <= 0.0) return;
   z.liqBehind=true; z.lqbLvl=best; z.lqbDist=bd; z.lqbATR=(atr>0.0?bd/atr:0.0);
}

bool ZoneMitigated(const MqlRates &r[], int fromIdx, double lo, double hi)
{
   for(int j = fromIdx; j >= 1; j--) if(r[j].high >= lo && r[j].low <= hi) return(true);
   return(false);
}

void BuildPOI(const MqlRates &r[], int total, double atr,
              const Swing &st[], const SBreak &ev[], double rLo, double rHi,
              Zone &zones[])
{
   ArrayResize(zones,0);
   int scanMax = MathMin(total-5, 250);
   double minGap = (atr > 0) ? atr*InpFVGMinATR : 0.0;

   for(int i = 3; i <= scanMax; i++)
   {
      bool up = (r[i].close > r[i].open), dn = (r[i].close < r[i].open);

      int dispB = (up && r[i-1].close < r[i-1].open) ? DisplacementAfter(r, i, -1, 3) : -1;
      if(dispB > 0)
      {
         Zone z; ResetZone(z);
         z.type=POI_OB; z.dir=-1; z.idx=i;
         z.lo=r[i].low; z.hi=r[i].high; z.ce=(z.lo+z.hi)/2.0;
         z.liqTaken=(r[i].high > r[i+1].high);
         z.imb=HasImbalanceAfter(r,total,i,-1,atr);
         z.sBreak=BreakAfter(ev,i,-1,POI_BOS_WINDOW);
         z.mitig=ZoneMitigated(r,dispB-1,z.lo,z.hi);
         z.posPct=PosOfLevel(z.ce,rLo,rHi);
         SetLiquidityBehind(st,z.hi,-1,atr,z);
         z.score=ScoreZone(z,atr);
         z.valid=true; PushZone(zones,z);

         int fail=-1;
         for(int j = dispB-1; j >= 1; j--) if(r[j].close > z.hi){ fail=j; break; }
         if(fail > 1)
         {
            Zone b; ResetZone(b);
            b.type=POI_BRK; b.dir=1; b.idx=fail;
            b.lo=z.lo; b.hi=z.hi; b.ce=z.ce;
            b.mitig=ZoneMitigated(r,fail-1,b.lo,b.hi);
            b.imb=z.imb; b.liqTaken=z.liqTaken;
            b.sBreak=BreakAfter(ev,fail,b.dir,POI_BOS_WINDOW);
            b.posPct=PosOfLevel(b.ce,rLo,rHi);
            SetLiquidityBehind(st,b.lo,1,atr,b);
            b.score=ScoreZone(b,atr);
            b.valid=true; PushZone(zones,b);
         }
      }

      int dispH = (dn && r[i-1].close > r[i-1].open) ? DisplacementAfter(r, i, 1, 3) : -1;
      if(dispH > 0)
      {
         Zone z; ResetZone(z);
         z.type=POI_OB; z.dir=1; z.idx=i;
         z.lo=r[i].low; z.hi=r[i].high; z.ce=(z.lo+z.hi)/2.0;
         z.liqTaken=(r[i].low < r[i+1].low);
         z.imb=HasImbalanceAfter(r,total,i,1,atr);
         z.sBreak=BreakAfter(ev,i,1,POI_BOS_WINDOW);
         z.mitig=ZoneMitigated(r,dispH-1,z.lo,z.hi);
         z.posPct=PosOfLevel(z.ce,rLo,rHi);
         SetLiquidityBehind(st,z.lo,1,atr,z);
         z.score=ScoreZone(z,atr);
         z.valid=true; PushZone(zones,z);

         int fail=-1;
         for(int j = dispH-1; j >= 1; j--) if(r[j].close < z.lo){ fail=j; break; }
         if(fail > 1)
         {
            Zone b; ResetZone(b);
            b.type=POI_BRK; b.dir=-1; b.idx=fail;
            b.lo=z.lo; b.hi=z.hi; b.ce=z.ce;
            b.mitig=ZoneMitigated(r,fail-1,b.lo,b.hi);
            b.imb=z.imb; b.liqTaken=z.liqTaken;
            b.sBreak=BreakAfter(ev,fail,b.dir,POI_BOS_WINDOW);
            b.posPct=PosOfLevel(b.ce,rLo,rHi);
            SetLiquidityBehind(st,b.hi,-1,atr,b);
            b.score=ScoreZone(b,atr);
            b.valid=true; PushZone(zones,b);
         }
      }
   }

   for(int i = 2; i <= MathMin(total-2, 250); i++)
   {
      if(r[i+1].high < r[i-1].low && (r[i-1].low - r[i+1].high) >= minGap)
      {
         Zone z; ResetZone(z);
         z.type=POI_FVG; z.dir=1; z.idx=i-1;
         z.lo=r[i+1].high; z.hi=r[i-1].low;
         z.imb=true; z.liqTaken=(r[i].low < r[i+1].low);
         //--- REMPLISSAGE PARTIEL. Le prix entre dans un FVG haussier par le
         //    haut : ce qui reste exploitable est la part INTACTE, pas la
         //    largeur d'origine. L'ancienne version gardait la zone entiere
         //    jusqu'au toucher du milieu puis la jetait d'un coup - entree
         //    fausse avant, zone perdue apres. On garde le residu et on le
         //    laisse maigrir : le score d'epaisseur s'en charge.
         double fill = z.hi;
         for(int j = i-2; j >= 1; j--)
            if(r[j].low < fill){ fill = r[j].low; if(fill <= z.lo) break; }
         if(fill <= z.lo)      z.mitig = true;
         else if(fill < z.hi)  z.hi = fill;
         z.ce=(z.lo+z.hi)/2.0;
         z.sBreak=BreakAfter(ev,z.idx,1,POI_BOS_WINDOW);
         z.posPct=PosOfLevel(z.ce,rLo,rHi);
         SetLiquidityBehind(st,z.lo,1,atr,z);
         z.score=ScoreZone(z,atr); z.valid=true; PushZone(zones,z);
      }
      if(r[i+1].low > r[i-1].high && (r[i+1].low - r[i-1].high) >= minGap)
      {
         Zone z; ResetZone(z);
         z.type=POI_FVG; z.dir=-1; z.idx=i-1;
         z.lo=r[i-1].high; z.hi=r[i+1].low;
         z.imb=true; z.liqTaken=(r[i].high > r[i+1].high);
         //--- remplissage partiel, par le bas cette fois
         double fill = z.lo;
         for(int j = i-2; j >= 1; j--)
            if(r[j].high > fill){ fill = r[j].high; if(fill >= z.hi) break; }
         if(fill >= z.hi)      z.mitig = true;
         else if(fill > z.lo)  z.lo = fill;
         z.ce=(z.lo+z.hi)/2.0;
         z.sBreak=BreakAfter(ev,z.idx,-1,POI_BOS_WINDOW);
         z.posPct=PosOfLevel(z.ce,rLo,rHi);
         SetLiquidityBehind(st,z.hi,-1,atr,z);
         z.score=ScoreZone(z,atr); z.valid=true; PushZone(zones,z);
      }
   }

   int ns = ArraySize(st);
   for(int s = 0; s < ns; s++)
   {
      if(st[s].broken) continue;
      for(int j = 1; j < st[s].idx; j++)
      {
         if(j > 60) break;
         bool hit=false; Zone z; ResetZone(z);
         if(!st[s].isHigh && r[j].low < st[s].price && r[j].close > st[s].price)
         {
            z.dir=1; z.lo=r[j].low;
            z.imb=HasImbalanceAfter(r,total,j,1,atr);
            z.hi = z.imb ? r[j].high : MathMin(r[j].open, r[j].close);
            hit=true;
         }
         else if(st[s].isHigh && r[j].high > st[s].price && r[j].close < st[s].price)
         {
            z.dir=-1; z.hi=r[j].high;
            z.imb=HasImbalanceAfter(r,total,j,-1,atr);
            z.lo = z.imb ? r[j].low : MathMax(r[j].open, r[j].close);
            hit=true;
         }
         if(!hit) continue;
         z.type=POI_SCOB; z.idx=j; z.ce=(z.lo+z.hi)/2.0;
         z.liqTaken=true;
         z.mitig=ZoneMitigated(r,j-1,z.lo,z.hi);
         z.sBreak=BreakAfter(ev,j,z.dir,POI_BOS_WINDOW);
         z.posPct=PosOfLevel(z.ce,rLo,rHi);
         SetLiquidityBehind(st,(z.dir>0?z.lo:z.hi),z.dir,atr,z);
         z.score=ScoreZone(z,atr);
         z.valid=true; PushZone(zones,z);
         break;
      }
   }
}

bool PoiUsable(const Zone &z)
{
   if(!z.valid || z.mitig) return(false);
   if(z.hi <= z.lo)        return(false);   // entierement comblee
   return(true);
}

//+------------------------------------------------------------------+
//| CHOIX DU POI : qualite CONTRE distance                             |
//|  L'ancienne selection prenait la zone la PLUS PROCHE parmi celles  |
//|  d'un rang donne, sans jamais regarder leur score. Comme tout FVG  |
//|  valait 1.00 d'office, cela revenait a "le premier trou de trois  |
//|  bougies rencontre" - d'ou 227 FVG sur 309 POI retenus, dont un   |
//|  tiers trop minces pour porter un stop.                            |
//|                                                                    |
//|  Desormais : rang = score / (1 + distance_ATR / InpPOIProxATR).    |
//|  Une zone deux fois plus loin doit etre deux fois meilleure. La    |
//|  distance se mesure au BORD de la zone, nulle si le prix est       |
//|  dedans : une zone large ne doit pas etre penalisee pour sa        |
//|  largeur.                                                          |
//+------------------------------------------------------------------+
bool SelectPOI(const Zone &zones[], int dir, double price, double atr, Zone &out)
{
   ResetZone(out);
   int n = ArraySize(zones), best = -1;
   double bestRank = -1.0;
   double prox = (InpPOIProxATR > 0.0) ? InpPOIProxATR : 3.0;

   for(int k = 0; k < n; k++)
   {
      if(zones[k].dir != dir || !PoiUsable(zones[k])) continue;
      if(dir > 0 && zones[k].lo >= price) continue;
      if(dir < 0 && zones[k].hi <= price) continue;
      double d = 0.0;
      if(price < zones[k].lo)      d = zones[k].lo - price;
      else if(price > zones[k].hi) d = price - zones[k].hi;
      double dATR = (atr > 0.0) ? d/atr : 0.0;
      double rank = zones[k].score/(1.0 + dATR/prox);
      if(rank > bestRank){ bestRank = rank; best = k; }
   }
   if(best < 0) return(false);

   //--- a zone superposee et score au moins egal, le type le plus fort
   //    prime : Breaker > SCOB > FVG > OB.
   int chosen = best, upgType = PoiRank(zones[chosen].type), upg = -1;
   for(int k = 0; k < n; k++)
   {
      if(k == chosen || zones[k].dir != dir || !PoiUsable(zones[k])) continue;
      if(dir > 0 && zones[k].lo >= price) continue;
      if(dir < 0 && zones[k].hi <= price) continue;
      if(zones[k].lo > zones[chosen].hi || zones[k].hi < zones[chosen].lo) continue;
      if(zones[k].score < zones[chosen].score) continue;
      if(PoiRank(zones[k].type) > upgType){ upgType = PoiRank(zones[k].type); upg = k; }
   }
   if(upg >= 0) best = upg;

   out = zones[best];
   return(true);
}

//+------------------------------------------------------------------+
void PushTgtUp(double lvl, string tag, bool taken)
{
   if(lvl <= 0) return;
   for(int i = 0; i < ArraySize(g_tgtUp); i++) if(MathAbs(g_tgtUp[i]-lvl) < g_point) return;
   int n = ArraySize(g_tgtUp);
   ArrayResize(g_tgtUp,n+1); ArrayResize(g_tgtUpTag,n+1); ArrayResize(g_tgtUpTaken,n+1);
   g_tgtUp[n]=lvl; g_tgtUpTag[n]=tag; g_tgtUpTaken[n]=taken;
}
void PushTgtDn(double lvl, string tag, bool taken)
{
   if(lvl <= 0) return;
   for(int i = 0; i < ArraySize(g_tgtDn); i++) if(MathAbs(g_tgtDn[i]-lvl) < g_point) return;
   int n = ArraySize(g_tgtDn);
   ArrayResize(g_tgtDn,n+1); ArrayResize(g_tgtDnTag,n+1); ArrayResize(g_tgtDnTaken,n+1);
   g_tgtDn[n]=lvl; g_tgtDnTag[n]=tag; g_tgtDnTaken[n]=taken;
}

//+------------------------------------------------------------------+
//| Analyse d'un TF. wantFull=false -> structure + hauts/bas forts et  |
//| faibles, ce qui evite le O(n2) de la liquidite et la construction  |
//| des POI sur les trois TF ou ils ne servent pas. Sur 600 symboles,  |
//| la difference se compte en minutes.                                |
//| Les hauts/bas FAIBLES, eux, restent calcules dans les deux modes : |
//| ce sont des cibles, et les exclure du mode leger revenait a les    |
//| perdre silencieusement pour W1 - donc a priver de cible des plans  |
//| parfaitement valides.                                              |
//+------------------------------------------------------------------+
bool AnalyzeTF(ENUM_TIMEFRAMES tf, double sig0, int wantBars, int minBars, double refPrice,
               TFCtx &c, Zone &poiBuy, Zone &poiSell, bool wantFull)
{
   ResetTFCtx(c);

   int need = (minBars > MIN_BARS_ABS) ? minBars : MIN_BARS_ABS;
   MqlRates r[]; ArraySetAsSeries(r,true);
   int total = CopyRates(g_sym, tf, 0, wantBars, r);
   if(total < need) return(false);
   double atr = WilderATR(r, total, InpATRPeriod);
   if(atr <= 0) return(false);
   c.atr = atr; c.bars = total;

   Swing fr[], st[]; SBreak ev[];
   FindPullbackSwings(r, total, fr);
   double sig = sig0;
   AggregateSwings(fr, sig*atr, st);
   int calDir = 0;
   for(int it = 0; it < 20; it++)
   {
      int nc = ArraySize(st);
      double dens = (nc > 0 ? (double)total/nc : 1.0e9);
      int d2;
      if(calDir == 0) d2 = (dens < DENS_TRIG_MIN ? 1 : (dens > DENS_TRIG_MAX ? -1 : 0));
      else            d2 = (dens < DENS_MIN      ? 1 : (dens > DENS_MAX      ? -1 : 0));
      if(d2 == 0) break;
      if(calDir != 0 && d2 != calDir) break;
      double sigNew = (d2 > 0) ? sig*DENS_STEP_UP : sig*DENS_STEP_DOWN;
      if(sigNew > 25.0 || sigNew < 0.4) break;
      sig = sigNew; calDir = d2;
      AggregateSwings(fr, sig*atr, st);
   }

   int trend = 0;
   ScanStructure(r, st, ev, trend);
   c.trend = trend;
   int nEv = ArraySize(ev);
   if(nEv > 0)
   {
      c.lastDir=ev[nEv-1].dir; c.lastAge=ev[nEv-1].idx;
      c.lastLabel=ev[nEv-1].label;
   }

   //--- hauts / bas forts et faibles : cibles et plafond de cible
   int nSt = ArraySize(st);
   for(int s = 0; s < nSt; s++)
   {
      if(st[s].broken) continue;
      if(st[s].isHigh && st[s].price > refPrice)
      {
         if(st[s].strong){ if(c.strongHi==0 || st[s].price < c.strongHi) c.strongHi = st[s].price; }
         else if(c.weakHi==0 || st[s].price < c.weakHi) c.weakHi = st[s].price;
      }
      if(!st[s].isHigh && st[s].price < refPrice)
      {
         if(st[s].strong){ if(c.strongLo==0 || st[s].price > c.strongLo) c.strongLo = st[s].price; }
         else if(c.weakLo==0 || st[s].price > c.weakLo) c.weakLo = st[s].price;
      }
   }

   if(!wantFull){ c.ok = true; return(true); }

   DealingRange(st, refPrice, c.rangeHi, c.rangeLo, c.expansion);

   int evUp=-1, evDn=-1;
   for(int e = nEv-1; e >= 0; e--)
   {
      if(evUp < 0 && ev[e].dir > 0) evUp = ev[e].idx;
      if(evDn < 0 && ev[e].dir < 0) evDn = ev[e].idx;
      if(evUp >= 0 && evDn >= 0) break;
   }
   if(evUp >= 0) ComputeIDM(r, fr,  1, evUp, c.idmUp, c.idmUpTaken, c.idmLiveUp);
   if(evDn >= 0) ComputeIDM(r, fr, -1, evDn, c.idmDn, c.idmDnTaken, c.idmLiveDn);

   FindLiquidity(r, fr, refPrice, atr, c.eqhLvl, c.eqhCnt, c.eqhTaken,
                 c.eqlLvl, c.eqlCnt, c.eqlTaken);

   Zone zones[];
   BuildPOI(r, total, atr, st, ev, c.rangeLo, c.rangeHi, zones);
   ApplyConfluence(zones);
   SelectPOI(zones,  1, refPrice, atr, poiBuy);
   SelectPOI(zones, -1, refPrice, atr, poiSell);

   c.ok = true;
   return(true);
}

//+------------------------------------------------------------------+
double CalcLots(double slDist, double &riskReal, string &warn, int &volDigits)
{
   riskReal=0; warn=""; volDigits=2;
   if(slDist <= 0) return(0.0);
   double tv=SymbolInfoDouble(g_sym,SYMBOL_TRADE_TICK_VALUE);
   double ts=SymbolInfoDouble(g_sym,SYMBOL_TRADE_TICK_SIZE);
   double vmin=SymbolInfoDouble(g_sym,SYMBOL_VOLUME_MIN);
   double vmax=SymbolInfoDouble(g_sym,SYMBOL_VOLUME_MAX);
   double vstep=SymbolInfoDouble(g_sym,SYMBOL_VOLUME_STEP);
   double bal=AccountInfoDouble(ACCOUNT_BALANCE);
   if(vstep > 0.0) volDigits = (int)MathMax(0, MathRound(-MathLog10(vstep)));
   //--- SYMBOL_TRADE_TICK_VALUE est deja exprime dans la DEVISE DU COMPTE,
   //    pour un lot : tv/ts donne donc directement la valeur d'une unite de
   //    prix, conversion de devise comprise.
   //
   //    L'ancien repli sur SYMBOL_TRADE_CONTRACT_SIZE quand le rapport
   //    valUnit/contrat sortait de [0.2 ; 5] cassait exactement les paires
   //    dont la devise de cotation est loin du dollar. Sur EURJPY il
   //    remplacait 645 par 100 000, soit un facteur 155 - le taux USDJPY -
   //    et annoncait 41.95 % de risque la ou il y en avait 0.26 %. Meme
   //    effet sur HKD (facteur 7.8), ZAR (18), THB, MXN. Le repli ne
   //    corrigeait rien : il introduisait l'erreur.
   double valUnit = (ts > 0.0) ? tv/ts : 0.0;
   if(valUnit <= 0){ warn="valeur/point indisponible"; return(0.0); }
   if(bal <= 0){ warn="solde indisponible"; return(0.0); }
   double lots = (bal*InpRiskPercent/100.0)/(slDist*valUnit);
   if(vstep > 0) lots = MathFloor(lots/vstep + 1e-9)*vstep;
   lots = NormalizeDouble(lots, volDigits);
   if(vmax > 0.0 && lots > vmax){ lots = NormalizeDouble(vmax,volDigits); riskReal = lots*slDist*valUnit/bal*100.0; warn="plafonne volume_max"; return(lots); }
   if(lots < vmin){ lots = NormalizeDouble(vmin,volDigits); riskReal = lots*slDist*valUnit/bal*100.0;
                    warn=StringFormat("volume_min -> risque reel %.2f%%", riskReal); return(lots); }
   riskReal = lots*slDist*valUnit/bal*100.0;
   return(lots);
}

void ConsiderClear(double v, string tag, int dir, double entry, double lim,
                   double &best, string &bestTag)
{
   if(v <= 0.0) return;
   if(dir > 0){ if(v >= entry || v <= lim) return; if(best <= 0.0 || v < best){ best=v; bestTag=tag; } }
   else       { if(v <= entry || v >= lim) return; if(best <= 0.0 || v > best){ best=v; bestTag=tag; } }
}

//+------------------------------------------------------------------+
struct Eval
{
   bool hasPOI, inPOI; int state;
   bool g1,g2,g3,g4,g5; int gates;
   double entry, entryEff, sl, risk, riskATR, rr1, distATR, score;
   double tp[3]; int ntp;
   string missing, poiName, trigTag;
};

void EvalDirection(int dir, double bid, double spread, double stopsLvl, Eval &e)
{
   e.hasPOI=false; e.inPOI=false; e.state=ST_NO_POI;
   e.g1=false; e.g2=false; e.g3=false; e.g4=false; e.g5=false; e.gates=0;
   e.ntp=0; e.rr1=0; e.missing="-"; e.poiName="-"; e.trigTag="-";
   e.entry=0; e.entryEff=0; e.sl=0; e.risk=0; e.riskATR=0; e.distATR=0; e.score=0;

   Zone z; ResetZone(z);
   if(dir > 0) z = g_poiBuy; else z = g_poiSell;
   if(!z.valid) return;
   e.hasPOI=true; e.poiName=PoiName(z.type); e.score=z.score;

   double atr = g_d1.atr;
   double tol = InpPOITolATR*atr;
   e.inPOI  = (bid >= z.lo - tol && bid <= z.hi + tol);
   e.distATR= (atr > 0) ? MathAbs(bid - z.ce)/atr : 0.0;

   e.g1 = (g_w1.ok && g_w1.trend == dir);
   double idmSide      = (dir > 0) ? g_d1.idmUp      : g_d1.idmDn;
   bool   idmSideTaken = (dir > 0) ? g_d1.idmUpTaken : g_d1.idmDnTaken;
   e.g2 = (idmSide > 0 && idmSideTaken);
   e.g3 = (!z.mitig && z.imb && z.score >= InpPOIMinScore);
   e.g4 = PosOKFor(dir, z.posPct, g_d1.expansion);
   bool t4 = (g_h4.ok && g_h4.lastDir == dir && g_h4.lastAge >= 0 && g_h4.lastAge <= InpTriggerMaxAge);
   bool t1 = (g_h1.ok && g_h1.lastDir == dir && g_h1.lastAge >= 0 && g_h1.lastAge <= InpTriggerMaxAge);
   e.g5 = (t4 || t1);
   //--- d'ou vient le declencheur, et depuis combien de bougies. A
   //    l'execution, un BOS H1 de 2 bougies et un BOS H4 de 9 ne se
   //    jouent pas de la meme facon : le premier est chaud, le second
   //    a deja consomme une partie du mouvement.
   if(t4)      e.trigTag = StringFormat("H4 %db%s", g_h4.lastAge, (t1 ? "+" : ""));
   else if(t1) e.trigTag = StringFormat("H1 %db", g_h1.lastAge);
   else        e.trigTag = "-";
   e.gates = (e.g1?1:0)+(e.g2?1:0)+(e.g3?1:0)+(e.g4?1:0)+(e.g5?1:0);

   double buffer = MathMax(InpSLBufferATR*atr, MathMax(3.0*spread, stopsLvl));
   e.entry    = z.ce;
   e.sl       = (dir > 0) ? z.lo - buffer : z.hi + buffer;
   e.entryEff = (dir > 0) ? e.entry + spread : e.entry - spread;
   e.risk     = (dir > 0) ? (e.entryEff - e.sl) : (e.sl - e.entryEff);
   if(e.risk <= 0){ e.missing = "SL invalide"; return; }

   double clearLvl=0.0; string clearTag="";
   if(InpSLClearATR > 0.0 && atr > 0.0)
   {
      double lim = (dir > 0) ? e.sl - InpSLClearATR*atr : e.sl + InpSLClearATR*atr;
      if(dir > 0)
      {
         if(!g_d1.idmUpTaken) ConsiderClear(g_d1.idmUp,"IDM D1",dir,e.entry,lim,clearLvl,clearTag);
         ConsiderClear(g_d1.idmLiveUp,"IDM courant D1",dir,e.entry,lim,clearLvl,clearTag);
         if(g_d1.eqlCnt >= 2 && !g_d1.eqlTaken) ConsiderClear(g_d1.eqlLvl,"EQL D1",dir,e.entry,lim,clearLvl,clearTag);
      }
      else
      {
         if(!g_d1.idmDnTaken) ConsiderClear(g_d1.idmDn,"IDM D1",dir,e.entry,lim,clearLvl,clearTag);
         ConsiderClear(g_d1.idmLiveDn,"IDM courant D1",dir,e.entry,lim,clearLvl,clearTag);
         if(g_d1.eqhCnt >= 2 && !g_d1.eqhTaken) ConsiderClear(g_d1.eqhLvl,"EQH D1",dir,e.entry,lim,clearLvl,clearTag);
      }
      //--- le swing intact juste derriere le POI : la cible du prochain
      //    balayage, donc l'endroit ou un stop ne doit jamais dormir
      if(z.liqBehind) ConsiderClear(z.lqbLvl,"swing intact D1",dir,e.entry,lim,clearLvl,clearTag);

      if(clearLvl > 0.0)
      {
         double slNew = (dir > 0) ? clearLvl - buffer : clearLvl + buffer;
         bool wider = (dir > 0) ? (slNew < e.sl) : (slNew > e.sl);
         if(wider){ e.sl=slNew; e.risk=(dir>0)?(e.entryEff-e.sl):(e.sl-e.entryEff); }
      }
   }
   double slMin = InpSLMinATR*atr;
   if(slMin > 0.0 && e.risk < slMin){ e.risk=slMin; e.sl=(dir>0)?e.entryEff-e.risk:e.entryEff+e.risk; }
   e.riskATR = (atr > 0) ? e.risk/atr : 0.0;

   double cap = (dir > 0) ? g_d1.strongHi : g_d1.strongLo;
   double lv[]; bool tk[];
   int src = (dir > 0) ? ArraySize(g_tgtUp) : ArraySize(g_tgtDn);
   for(int i = 0; i < src; i++)
   {
      double v = (dir > 0) ? g_tgtUp[i] : g_tgtDn[i];
      bool   q = (dir > 0) ? g_tgtUpTaken[i] : g_tgtDnTaken[i];
      if(dir > 0 && v <= e.entryEff) continue;
      if(dir < 0 && v >= e.entryEff) continue;
      if(cap > 0 && ((dir > 0 && v > cap) || (dir < 0 && v < cap))) continue;
      int n=ArraySize(lv); ArrayResize(lv,n+1); ArrayResize(tk,n+1);
      lv[n]=v; tk[n]=q;
   }
   int nl = ArraySize(lv);
   for(int a = 0; a < nl-1; a++)
      for(int b = a+1; b < nl; b++)
      {
         bool sw = (dir > 0) ? (lv[b] < lv[a]) : (lv[b] > lv[a]);
         if(sw){ double t1=lv[a]; lv[a]=lv[b]; lv[b]=t1; bool t3=tk[a]; tk[a]=tk[b]; tk[b]=t3; }
      }
   double minSpace = MathMax(atr, 0.8*e.risk), lastTP = e.entryEff;
   for(int pass = 0; pass < 2 && e.ntp == 0; pass++)
   {
      lastTP = e.entryEff; e.ntp = 0;
      for(int i = 0; i < nl && e.ntp < 3; i++)
      {
         if(pass == 0 && tk[i]) continue;
         if(MathAbs(lv[i]-e.entryEff) < 0.9*e.risk) continue;
         if(e.ntp > 0 && MathAbs(lv[i]-lastTP) < minSpace) continue;
         e.tp[e.ntp]=lv[i]; lastTP=lv[i]; e.ntp++;
      }
   }
   if(e.ntp > 0) e.rr1 = (dir > 0) ? (e.tp[0]-e.entryEff)/e.risk : (e.entryEff-e.tp[0])/e.risk;

   //--- un spread qui mange le plan le disqualifie avant toute porte
   bool spreadOK = (InpMaxSpreadATR <= 0.0 || atr <= 0.0 || spread <= InpMaxSpreadATR*atr);
   //--- veto anti-spike : sur Boom/Crash/DEX/Skew, un plan pris CONTRE le
   //    sens du spike ne peut jamais etre arme, quelles que soient les portes
   bool spikeOK = (!InpVetoAntiSpike || g_spikeDir == 0 || dir == g_spikeDir);

   bool structOK = (e.g1 && e.g2 && e.g3 && e.g4 && e.ntp > 0 && e.rr1 >= InpMinRR && spreadOK && spikeOK);
   if(!e.inPOI)       e.state = (structOK ? ST_READY : ST_APPROACH);
   else if(!structOK) e.state = ST_IN_NOTARM;
   else if(e.g5)      e.state = ST_FIRED;
   else               e.state = ST_ARMED;

   //--- "P1" et "P1(W1 39b)" ne disent PAS la meme chose : le premier est
   //    un refus structurel, le second un trou de donnee. Les confondre
   //    revient a presenter une absence d'information comme une opposition
   //    du marche. Meme distinction pour une W1 lisible mais sans tendance
   //    etablie : ce n'est pas un desaccord, c'est une indetermination.
   string miss = "";
   if(!e.g1)
   {
      if(!g_w1.ok)               miss += StringFormat("P1(W1 %db) ", g_barsW1);
      else if(g_w1.trend == 0)   miss += "P1(W1 sans tendance) ";
      else                       miss += "P1 ";
   }
   if(!e.g2) miss += "P2 ";
   if(!e.g3) miss += "P3 ";
   if(!e.g4)
   {
      if(g_d1.expansion) miss += "P4(pas de range D1) ";
      else               miss += StringFormat("P4(%.0f%% %s) ", z.posPct, ZoneWord(z.posPct));
   }
   if(e.ntp == 0) miss += "no-cible ";
   else if(e.rr1 < InpMinRR) miss += StringFormat("RR%.2f ", e.rr1);
   if(!spreadOK) miss += "spread ";
   if(!spikeOK)  miss += StringFormat("SPIKE-%s! ", (g_spikeDir > 0 ? "HAUT" : "BAS"));
   if(!e.g5) miss += ((g_h4.ok || g_h1.ok) ? "P5 " : "P5(LTF indispo) ");
   if(miss == "") miss = "-";
   e.missing = miss;
}

//+------------------------------------------------------------------+
//| Construction de la liste de symboles                              |
//+------------------------------------------------------------------+
bool PassesFilter(string sym)
{
   if(InpFilterInclude != "" && StringFind(sym, InpFilterInclude) < 0) return(false);
   if(InpFilterExclude != "")
   {
      string parts[];
      int np = StringSplit(InpFilterExclude, ',', parts);
      for(int i = 0; i < np; i++)
      {
         string p = parts[i];
         StringTrimLeft(p); StringTrimRight(p);
         if(p != "" && StringFind(sym, p) >= 0) return(false);
      }
   }
   return(true);
}

void BuildSymbolList()
{
   ArrayResize(g_rows, 0);
   int tot = SymbolsTotal(!InpScanAll);      // false = tous, true = Market Watch
   for(int i = 0; i < tot && ArraySize(g_rows) < InpMaxSymbols; i++)
   {
      string sym = SymbolName(i, !InpScanAll);
      if(sym == "" || !PassesFilter(sym)) continue;
      if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(sym, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED) continue;
      int n = ArraySize(g_rows); ArrayResize(g_rows, n+1);
      g_rows[n].sym = sym;
      g_rows[n].state = ST_NODATA;
      g_rows[n].prevState = -1;
      g_rows[n].dir = 0; g_rows[n].hasPlan = false;
      g_rows[n].entry=0; g_rows[n].sl=0; g_rows[n].tp1=0; g_rows[n].rr=0;
      g_rows[n].lots=0; g_rows[n].riskReal=0; g_rows[n].distATR=0;
      g_rows[n].riskATR=0; g_rows[n].gates=0; g_rows[n].volDig=2; g_rows[n].score=0;
      g_rows[n].poiName="-"; g_rows[n].missing="-"; g_rows[n].note="en attente";
      g_rows[n].lotWarn=""; g_rows[n].trigTag="-";
      g_rows[n].updated = 0; g_rows[n].everScanned = false;
      g_rows[n].hasVerdict = false; g_rows[n].tries = 0;
   }
   g_nSym = ArraySize(g_rows);
   g_cursor = 0;
   ArrayResize(g_order, g_nSym);
   for(int k = 0; k < g_nSym; k++) g_order[k] = k;
}

//+------------------------------------------------------------------+
void PushAlert(string m)
{
   int n = ArraySize(g_alertMsg);
   ArrayResize(g_alertMsg, n+1);
   g_alertMsg[n] = m;
}

//  Toutes les transitions d'un meme reveil partent ENSEMBLE. La version
//  precedente etranglait les alertes a une toutes les 5 secondes alors
//  que dix symboles sont traites dans la meme seconde : les suivantes
//  etaient perdues, et definitivement, puisque prevState avait deja ete
//  mis a jour - la transition ne se reproduirait jamais.
void FlushAlerts()
{
   int n = ArraySize(g_alertMsg);
   if(n == 0) return;
   string all = "";
   for(int i = 0; i < n; i++)
   {
      if(i > 0) all += "\n";
      all += g_alertMsg[i];
   }
   Alert(all);
   if(InpPushNotif)
   {
      string p = all;
      if(StringLen(p) > 250) p = StringSubstr(p, 0, 250);
      SendNotification(p);
   }
   ArrayResize(g_alertMsg, 0);
}

//+------------------------------------------------------------------+
//| Traitement d'UN symbole                                           |
//+------------------------------------------------------------------+
void ScanOne(int idx)
{
   g_sym   = g_rows[idx].sym;
   g_dig   = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   g_point = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   if(g_point <= 0) g_point = 0.00001;
   g_spikeDir = SpikeDirOf(g_sym);

   //--- l'historique n'est lisible que si le symbole est selectionne
   if(!(bool)SymbolInfoInteger(g_sym, SYMBOL_SELECT))
   {
      SymbolSelect(g_sym, true);
      g_rows[idx].note = "selection du symbole";
      return;                                  // repris au tour suivant
   }

   int bD1=0, bW1=0, bH4=0, bH1=0;
   int sD1 = TFState(g_sym, PERIOD_D1, InpMinBarsD1, bD1);
   int sW1 = TFState(g_sym, PERIOD_W1, InpMinBarsW1, bW1);
   int sH4 = TFState(g_sym, PERIOD_H4, InpMinBarsH4, bH4);
   int sH1 = TFState(g_sym, PERIOD_H1, InpMinBarsH1, bH1);
   g_barsW1 = bW1; g_barsH4 = bH4; g_barsH1 = bH1;

   //--- (a) une serie n'est pas encore synchronisee : la donnee ARRIVE,
   //    on repasse. C'est le seul cas qui consomme un essai.
   if(sD1 == TF_LOADING || sW1 == TF_LOADING || sH4 == TF_LOADING || sH1 == TF_LOADING)
   {
      g_rows[idx].tries++;
      if(g_rows[idx].tries < InpMaxLoadTries)
      {
         g_rows[idx].note = StringFormat("synchronisation %d/%d  (D1 %d, W1 %d, H4 %d, H1 %d)",
                              g_rows[idx].tries, InpMaxLoadTries, bD1, bW1, bH4, bH1);
         return;
      }
      g_rows[idx].note = StringFormat("non synchronise apres %d essais (D1 %d, W1 %d, H4 %d, H1 %d)",
                           g_rows[idx].tries, bD1, bW1, bH4, bH1);
      g_rows[idx].state = ST_NODATA;
      g_rows[idx].updated = TimeCurrent();
      g_rows[idx].everScanned = true;
      return;
   }

   //--- tout est synchronise : le compteur d'essais n'a plus de raison
   //    d'etre. Sans cette remise a zero, un symbole ayant connu une
   //    coupure reseau finissait par etre condamne pour de bon.
   g_rows[idx].tries = 0;

   //--- (c) D1 est la seule serie obligatoire
   if(sD1 == TF_SHORT)
   {
      g_rows[idx].note = StringFormat("D1 trop court : %d bougies (minimum %d)", bD1, InpMinBarsD1);
      g_rows[idx].state = ST_NODATA;
      g_rows[idx].updated = TimeCurrent();
      g_rows[idx].everScanned = true;
      return;
   }

   double bid = SymbolInfoDouble(g_sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(g_sym, SYMBOL_ASK);
   if(bid <= 0 || ask <= 0){ g_rows[idx].note = "pas de cotation"; return; }
   double spread   = ask - bid;
   double stopsLvl = (double)SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL)*g_point;

   ArrayResize(g_tgtUp,0); ArrayResize(g_tgtUpTag,0); ArrayResize(g_tgtUpTaken,0);
   ArrayResize(g_tgtDn,0); ArrayResize(g_tgtDnTag,0); ArrayResize(g_tgtDnTaken,0);
   ResetZone(g_poiBuy); ResetZone(g_poiSell);

   Zone dz1, dz2; ResetZone(dz1); ResetZone(dz2);
   if(!AnalyzeTF(PERIOD_D1, InpSigD1, InpBarsD1, InpMinBarsD1, bid, g_d1, g_poiBuy, g_poiSell, true))
   {
      g_rows[idx].note = StringFormat("D1 inexploitable (%d bougies lues)", bD1);
      g_rows[idx].state = ST_NODATA;
      g_rows[idx].updated = TimeCurrent();
      g_rows[idx].everScanned = true;
      return;
   }

   //--- (b) W1/H4/H1 facultatifs : trop courts -> contexte remis a zero,
   //    la porte concernee le dira. Sans ce reset, le contexte du symbole
   //    PRECEDENT servirait de reponse.
   if(sW1 == TF_OK) AnalyzeTF(PERIOD_W1, InpSigW1, InpBarsHTF, InpMinBarsW1, bid, g_w1, dz1, dz2, false);
   else             ResetTFCtx(g_w1);
   if(sH4 == TF_OK) AnalyzeTF(PERIOD_H4, InpSigH4, InpBarsHTF, InpMinBarsH4, bid, g_h4, dz1, dz2, false);
   else             ResetTFCtx(g_h4);
   if(sH1 == TF_OK) AnalyzeTF(PERIOD_H1, InpSigH1, InpBarsHTF, InpMinBarsH1, bid, g_h1, dz1, dz2, false);
   else             ResetTFCtx(g_h1);

   //--- cibles de rang D1 ou superieur
   MqlRates dd[], ww[], mm[];
   ArraySetAsSeries(dd,true); ArraySetAsSeries(ww,true); ArraySetAsSeries(mm,true);
   if(CopyRates(g_sym, PERIOD_D1, 0, 3, dd) >= 2)
   {
      double h=iHigh(g_sym,PERIOD_D1,0), l=iLow(g_sym,PERIOD_D1,0);
      if(dd[1].high > bid) PushTgtUp(dd[1].high,"PDH",(h > dd[1].high));
      if(dd[1].low  < bid) PushTgtDn(dd[1].low ,"PDL",(l > 0 && l < dd[1].low));
   }
   if(CopyRates(g_sym, PERIOD_W1, 0, 3, ww) >= 2)
   {
      double h=iHigh(g_sym,PERIOD_W1,0), l=iLow(g_sym,PERIOD_W1,0);
      if(ww[1].high > bid) PushTgtUp(ww[1].high,"PWH",(h > ww[1].high));
      if(ww[1].low  < bid) PushTgtDn(ww[1].low ,"PWL",(l > 0 && l < ww[1].low));
   }
   if(CopyRates(g_sym, PERIOD_MN1, 0, 3, mm) >= 2)
   {
      double h=iHigh(g_sym,PERIOD_MN1,0), l=iLow(g_sym,PERIOD_MN1,0);
      if(mm[1].high > bid) PushTgtUp(mm[1].high,"PMH",(h > mm[1].high));
      if(mm[1].low  < bid) PushTgtDn(mm[1].low ,"PML",(l > 0 && l < mm[1].low));
   }
   if(g_d1.weakHi > 0) PushTgtUp(g_d1.weakHi,"haut FAIBLE D1",false);
   if(g_d1.weakLo > 0) PushTgtDn(g_d1.weakLo,"bas FAIBLE D1", false);
   if(g_d1.eqhCnt >= 2) PushTgtUp(g_d1.eqhLvl,"EQH D1",g_d1.eqhTaken);
   if(g_d1.eqlCnt >= 2) PushTgtDn(g_d1.eqlLvl,"EQL D1",g_d1.eqlTaken);
   if(g_w1.ok)
   {
      if(g_w1.weakHi > 0) PushTgtUp(g_w1.weakHi,"haut FAIBLE W1",false);
      if(g_w1.weakLo > 0) PushTgtDn(g_w1.weakLo,"bas FAIBLE W1", false);
   }

   Eval eb, es;
   EvalDirection( 1, bid, spread, stopsLvl, eb);
   EvalDirection(-1, bid, spread, stopsLvl, es);

   //--- a etat egal, ne pas privilegier l'achat par simple ordre du code :
   //    departager sur les portes ouvertes, puis le R:R, puis la distance.
   Eval e; int dir;
   bool takeSell;
   if(es.state != eb.state)           takeSell = (es.state > eb.state);
   else if(es.gates != eb.gates)      takeSell = (es.gates > eb.gates);
   else if(MathAbs(es.rr1 - eb.rr1) > 0.005) takeSell = (es.rr1 > eb.rr1);
   else                               takeSell = (es.distATR < eb.distATR);
   if(takeSell){ e = es; dir = -1; } else { e = eb; dir = 1; }
   if(!eb.hasPOI && !es.hasPOI){ e = eb; dir = 0; e.state = ST_NO_POI; e.missing = "-"; }

   //--- le dimensionnement ne concerne que le sens retenu : le calculer
   //    pour les deux sens de 600 symboles etait du travail jete.
   double lots = 0.0, riskReal = 0.0;
   string lotWarn = ""; int volDig = 2;
   if(e.hasPOI && e.risk > 0) lots = CalcLots(e.risk, riskReal, lotWarn, volDig);

   g_rows[idx].prevState = (g_rows[idx].hasVerdict ? g_rows[idx].state : -1);
   g_rows[idx].state    = e.state;
   g_rows[idx].dir      = dir;
   g_rows[idx].hasPlan  = (e.hasPOI && e.risk > 0);
   g_rows[idx].entry    = e.entry;
   g_rows[idx].sl       = e.sl;
   g_rows[idx].tp1      = (e.ntp > 0 ? e.tp[0] : 0);
   g_rows[idx].rr       = e.rr1;
   g_rows[idx].lots     = lots;
   g_rows[idx].riskReal = riskReal;
   g_rows[idx].distATR  = e.distATR;
   g_rows[idx].riskATR  = e.riskATR;
   g_rows[idx].gates    = e.gates;
   g_rows[idx].score    = e.score;
   g_rows[idx].volDig   = volDig;
   g_rows[idx].lotWarn  = lotWarn;
   g_rows[idx].trigTag  = e.trigTag;
   g_rows[idx].poiName  = e.poiName;
   g_rows[idx].missing  = e.missing;
   g_rows[idx].note     = "";
   g_rows[idx].updated  = TimeCurrent();
   g_rows[idx].everScanned = true;
   g_rows[idx].hasVerdict  = true;

   //--- alerte a la TRANSITION seulement, et jamais sur l'arrivee des
   //    donnees : prevState reste a -1 tant qu'aucune porte n'a ete
   //    evaluee, sans quoi le premier scan reussi d'un symbole se
   //    presenterait comme un evenement de marche.
   int st = g_rows[idx].state, pv = g_rows[idx].prevState;
   if(pv >= 0 && st != pv)
   {
      bool fire = (st == ST_FIRED && InpAlertOnFire);
      bool arm  = (st == ST_ARMED && InpAlertOnArm);
      bool rdy  = (st == ST_READY && InpAlertOnReady);
      if(fire || arm || rdy)
      {
         string tag = (st == ST_FIRED ? "DECLENCHE" : (st == ST_ARMED ? "ARME" : "PRET"));
         PushAlert(StringFormat("SMC D1 %s : %s (%s)  E %s  SL %s  TP1 %s  R:R %.2f  dATR %.2f",
                     g_sym, tag, (dir > 0 ? "achat" : "vente"),
                     P(e.entry), P(e.sl), (e.ntp > 0 ? P(e.tp[0]) : "-"), e.rr1, e.distATR));
      }
   }
}

//+------------------------------------------------------------------+
string StateTag(int st)
{
   switch(st)
   {
      case ST_FIRED:     return("DECLENCHE");
      case ST_ARMED:     return("ARME");
      case ST_READY:     return("PRET");
      case ST_IN_NOTARM: return("DANS/NON");
      case ST_APPROACH:  return("APPROCHE");
      case ST_NO_POI:    return("AUCUN POI");
   }
   return("---");
}

//+------------------------------------------------------------------+
//| ORDRE D'AFFICHAGE                                                  |
//|  Le critere de classement change avec l'etat, parce que la question|
//|  posee change. Prix DANS le POI : c'est la qualite du plan qui     |
//|  tranche (R:R). Prix DEHORS : c'est la distance, car un plan       |
//|  parfait a dix ATR n'est pas une opportunite, c'est une hypothese. |
//|  Classer tout le monde au R:R faisait remonter les zones les plus  |
//|  LOINTAINES - le R:R croit mecaniquement avec la distance de la    |
//|  cible et avec la finesse de la zone, qui rabat le stop sur son    |
//|  plancher. Le tableau recompensait donc l'inaccessible.            |
//+------------------------------------------------------------------+
bool RowBefore(int x, int y)
{
   if(x == y) return(false);
   int sx = g_rows[x].state, sy = g_rows[y].state;
   if(sx != sy) return(sx > sy);

   if(sx == ST_FIRED || sx == ST_ARMED || sx == ST_IN_NOTARM)
   {
      if(MathAbs(g_rows[x].rr - g_rows[y].rr) > 0.005)           return(g_rows[x].rr > g_rows[y].rr);
      if(MathAbs(g_rows[x].distATR - g_rows[y].distATR) > 0.005) return(g_rows[x].distATR < g_rows[y].distATR);
      return(x < y);
   }
   if(sx == ST_READY)
   {
      if(MathAbs(g_rows[x].distATR - g_rows[y].distATR) > 0.005) return(g_rows[x].distATR < g_rows[y].distATR);
      if(MathAbs(g_rows[x].rr - g_rows[y].rr) > 0.005)           return(g_rows[x].rr > g_rows[y].rr);
      return(x < y);
   }
   if(g_rows[x].gates != g_rows[y].gates)                        return(g_rows[x].gates > g_rows[y].gates);
   if(MathAbs(g_rows[x].distATR - g_rows[y].distATR) > 0.005)    return(g_rows[x].distATR < g_rows[y].distATR);
   if(MathAbs(g_rows[x].rr - g_rows[y].rr) > 0.005)              return(g_rows[x].rr > g_rows[y].rr);
   return(x < y);
}

//  Tri par insertion sur un ordre CONSERVE d'un rendu a l'autre : entre
//  deux rendus le classement ne bouge presque pas, l'insertion est donc
//  quasi lineaire. L'ancien tri a bulles etait recalcule de zero, et
//  DEUX fois par rendu - une fois pour l'ecran, une fois pour le fichier.
void SortOrder()
{
   int n = ArraySize(g_order);
   for(int i = 1; i < n; i++)
   {
      int key = g_order[i];
      int j = i-1;
      while(j >= 0 && RowBefore(key, g_order[j])){ g_order[j+1] = g_order[j]; j--; }
      g_order[j+1] = key;
   }
}

//  Cette ligne doit-elle etre affichee ? Un simple seuil ne suffisait pas :
//  il ne savait dire que "a partir de tel etat", jamais "cet etat et lui
//  seul". Or PRET seul et PRET-et-mieux repondent a deux usages differents :
//  le premier construit une liste de niveaux a mettre sous alerte, le second
//  surveille tout ce qui est deja jouable.
bool EtatAffiche(int st)
{
   switch(InpFiltre)
   {
      case AFF_PRET_PLUS: return(st >= ST_READY);
      case AFF_ARME_PLUS: return(st >= ST_ARMED);
      case AFF_PRET_SEUL: return(st == ST_READY);
      case AFF_ARME_SEUL: return(st == ST_ARMED);
      case AFF_DECLENCHE: return(st == ST_FIRED);
      case AFF_DANS_SEUL: return(st == ST_IN_NOTARM);
   }
   return(true);                       // AFF_TOUT
}

bool FiltreActif(){ return(InpFiltre != AFF_TOUT); }

void CountStates(int &nFired, int &nArmed, int &nReady)
{
   nFired = 0; nArmed = 0; nReady = 0;
   for(int i = 0; i < ArraySize(g_rows); i++)
   {
      if(g_rows[i].state == ST_FIRED)      nFired++;
      else if(g_rows[i].state == ST_ARMED) nArmed++;
      else if(g_rows[i].state == ST_READY) nReady++;
   }
}

//+------------------------------------------------------------------+
string TableHeader(bool full)
{
   string s = StringFormat("%-28s %-9s %-5s %-8s %5s %-12s %-12s %-12s %6s %6s %6s %-7s  ",
                "SYMBOLE","ETAT","SENS","POI","SCORE","ENTREE","SL","TP1","R:R","dATR","PORTES","DECL");
   if(full) s += StringFormat("%9s %7s %6s  ", "LOTS", "RISQUE", "SLatr");
   s += "MANQUE\n";
   return(s);
}

string BuildTable(bool full)
{
   int n = ArraySize(g_order);
   string s = TableHeader(full);
   s += g_rule + "\n";

   int shown = 0;
   int limit = full ? n : InpShowRows;
   for(int i = 0; i < n && shown < limit; i++)
   {
      int k = g_order[i];
      if(!g_rows[k].everScanned && g_rows[k].note == "en attente") continue;
      if(!EtatAffiche(g_rows[k].state)) continue;
      g_dig = (int)SymbolInfoInteger(g_rows[k].sym, SYMBOL_DIGITS);
      if(g_rows[k].note != "")
      {
         s += StringFormat("%-28s %-9s  %s\n", Fit(g_rows[k].sym,28), "...", g_rows[k].note);
         shown++; continue;
      }
      string row = StringFormat("%-28s %-9s %-5s %-8s %5s %-12s %-12s %-12s %6.2f %6.2f %6s %-7s  ",
             Fit(g_rows[k].sym,28), StateTag(g_rows[k].state),
             (g_rows[k].dir > 0 ? "ACHAT" : (g_rows[k].dir < 0 ? "VENTE" : "-")),
             Fit(g_rows[k].poiName,8),
             (g_rows[k].score > 0 ? DoubleToString(g_rows[k].score,2) : "-"),
             (g_rows[k].hasPlan ? P(g_rows[k].entry) : "-"),
             (g_rows[k].hasPlan ? P(g_rows[k].sl)    : "-"),
             (g_rows[k].tp1 > 0 ? P(g_rows[k].tp1)   : "-"),
             g_rows[k].rr, g_rows[k].distATR,
             StringFormat("%d/5", g_rows[k].gates), g_rows[k].trigTag);
      if(full)
         row += StringFormat("%9s %7s %6s  ",
                  (g_rows[k].lots > 0 ? DoubleToString(g_rows[k].lots, g_rows[k].volDig) : "-"),
                  (g_rows[k].lots > 0 ? StringFormat("%.2f%%", g_rows[k].riskReal) : "-"),
                  (g_rows[k].riskATR > 0 ? StringFormat("%.2f", g_rows[k].riskATR) : "-"));
      row += g_rows[k].missing;
      //--- volume_min qui force un risque superieur a celui demande :
      //    l'info doit sortir, sinon la taille de position ment.
      if(full && g_rows[k].lotWarn != "") row += "  [" + g_rows[k].lotWarn + "]";
      row += "\n";
      s += row;
      shown++;
   }
   if(shown == 0)
   {
      if(FiltreActif())
      {
         int nf, na, nr; CountStates(nf, na, nr);
         s += StringFormat("  (rien a ce niveau pour l'instant - masques par le filtre : %d DECLENCHE, %d ARME, %d PRET)\n",
                nf, na, nr);
      }
      else s += "  (aucune ligne a afficher pour l'instant)\n";
   }
   return(s);
}

void Render()
{
   SortOrder();

   int nFired = 0, nArmed = 0, nReady = 0;
   CountStates(nFired, nArmed, nReady);
   string tbl = BuildTable(false);
   int scanned = 0;
   for(int i = 0; i < ArraySize(g_rows); i++) if(g_rows[i].everScanned) scanned++;

   string s = "";
   s += "=============== SMC D1 - SCANNER DE POI ARMES ===============\n";
   s += StringFormat("%d symboles | %d analyses | cycle %d | curseur %d\n",
          g_nSym, scanned, g_cycles, g_cursor);
   s += StringFormat("DECLENCHE : %d   |   ARME : %d   |   PRET : %d\n",
          nFired, nArmed, nReady);
   s += "ARME = P1-P4 ouvertes + R:R valide, prix dans le POI, manque le declencheur H4/H1.\n";
   s += "PRET = meme plan valide, mais le prix n'est pas encore dans le POI (voir dATR).\n";
   s += "DANS/NON = le prix EST dans le POI mais une porte est fermee (colonne MANQUE).\n";
   s += g_rule + "\n";
   s += tbl;
   s += "=============================================================\n";
   s += "Lecture seule - aucun ordre n'est envoye. Conformite n'est pas probabilite.";
   Comment(s);

   //--- le fichier n'a aucune raison d'etre reecrit toutes les 3 secondes :
   //    600 lignes a chaque reveil pour quelques cellules qui changent.
   if(!InpWriteFile) return;
   bool due = g_cycleJustDone || (g_lastWrite == 0) ||
              (InpWriteEverySec > 0 && (TimeCurrent() - g_lastWrite) >= InpWriteEverySec);
   if(!due) return;

   int fh = FileOpen(InpFileName, FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(fh == INVALID_HANDLE) return;
   string body = "";
   body += "=============== SMC D1 - SCANNER DE POI ARMES ===============\n";
   body += StringFormat("Compte %.2f %s | risque %.2f%% | plancher R:R %.2f\n",
             AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoString(ACCOUNT_CURRENCY),
             InpRiskPercent, InpMinRR);
   body += StringFormat("Heure serveur : %s | %d symboles | %d analyses | cycle %d\n",
             TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS), g_nSym, scanned, g_cycles);
   body += "ARME = P1-P4 ouvertes + R:R valide, prix dans le POI, manque le declencheur H4/H1.\n";
   body += "PRET = meme plan valide, prix pas encore dans le POI (colonne dATR).\n";
   body += "PORTES = nombre de portes ouvertes sur 5 (P1 W1, P2 IDM, P3 POI, P4 zone, P5 declencheur).\n";
   body += "Les colonnes ENTREE / SL / TP1 / LOTS sont des niveaux calcules, PAS des ordres.\n";
   body += "SL pose au-dela de la liquidite intacte ; premium/discount mesure AU POI.\n\n";
   body += BuildTable(true);
   body += "\nLecture seule - aucun ordre n'est envoye par cet outil.\n";
   FileWriteString(fh, body);
   FileClose(fh);
   g_lastWrite = TimeCurrent();
}

//+------------------------------------------------------------------+
void OnTimerWork()
{
   if(g_nSym == 0) return;
   g_cycleJustDone = false;
   int done = 0;
   while(done < InpPerTick && done < g_nSym)
   {
      ScanOne(g_cursor);
      g_cursor++;
      if(g_cursor >= g_nSym){ g_cursor = 0; g_cycles++; g_cycleJustDone = true; }
      done++;
   }
   Render();
   FlushAlerts();
}

//+------------------------------------------------------------------+
int OnInit()
{
   g_rule = Rule(148);
   ArrayResize(g_alertMsg, 0);
   g_lastWrite = 0;
   BuildSymbolList();
   if(g_nSym == 0)
   {
      Comment("SMC D1 SCANNER : aucun symbole ne passe les filtres.");
      return(INIT_SUCCEEDED);
   }
   Comment(StringFormat("SMC D1 SCANNER : %d symboles a analyser, demarrage...", g_nSym));
   EventSetTimer(MathMax(1, InpRefreshSec));
   return(INIT_SUCCEEDED);
}
void OnDeinit(const int reason){ EventKillTimer(); Comment(""); }
void OnTimer(){ OnTimerWork(); }
int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[], const double &high[],
                const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   return(rates_total);
}
//+------------------------------------------------------------------+
