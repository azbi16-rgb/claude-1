//+------------------------------------------------------------------+
//|                              MTF_Wyckoff_Exporter_v1.03.mq5       |
//|       Analyse WYCKOFF Multi-Timeframe (MN1 -> M1)                |
//|       Exporte un fichier TXT interpretable par Claude            |
//+------------------------------------------------------------------+
//  CHANGEMENTS v1.02 -> v1.03 (correction d'un audit Wyckoff)
//
//  1. TRADING RANGE VALIDE, PLUS DEDUIT
//     v1.02 declarait "range" des que le deplacement net sur W bougies
//     restait sous 3 x ATR(14). Ce test comparait 60 bougies a un ATR de
//     14 : le resultat dependait de InpRangeWindow, pas du marche. v1.03
//     valide le range par trois criteres explicites : largeur bornee en
//     ATR, chaque borne touchee au moins InpMinTouches fois (touches
//     DISTINCTES, des bougies consecutives comptent pour une seule), et
//     absence de tendance mesuree par |z| < InpTrendZ face a la
//     VOLATILITE REALISEE de la meme fenetre. Un troisieme etat existe
//     desormais : INDETERMINE, quand ce n'est ni un range valide ni une
//     tendance statistiquement nette.
//
//  2. BORNES ROBUSTES : L'ICE EST UN NIVEAU, PAS UN EXTREME
//     Un spring perce l'ice par definition. Si la borne est l'extreme brut
//     de la fenetre, le spring la deplace, elle n'est plus touchee qu'une
//     seule fois et le range s'auto-invalide. v1.03 ecarte les
//     InpOutlierPct % de bougies les plus extremes de chaque cote : l'ice
//     et le creek deviennent les niveaux qui TIENNENT.
//
//  3. SPRING / UPTHRUST : POSITION, PENETRATION, VOLUME, TEST
//     v1.02 comparait chaque bougie aux seules bougies PLUS ANCIENNES :
//     la fenetre de reference retrecissait avec l'anciennete et tout
//     nouveau plus bas devenait un "spring". v1.03 exige que la bougie soit
//     l'extreme de la fenetre, que la penetration sous l'ice soit NETTE
//     (InpSpringMinPen) mais MESUREE (InpSpringMaxPen), que la cloture
//     reintegre le range, que le volume ne soit pas nul, et cherche le TEST
//     de suivi sur volume decroissant (phase C confirmee).
//     Mesure (indicateurs/validation/valider-detection.py, 200 cas) : le TEST
//     ressort 184 fois quand un vrai spring est present et 0 fois quand il n'y
//     en a pas. Le spring seul sort encore 38 fois sur 200 sans cause reelle :
//     d'ou l'ecart de score entre spring teste (+1.50) et non teste (+0.60).
//     Sur une tendance haussiere pure, la v1.02 imprimait un UPTHRUST dans
//     189 cas sur 200 ; la v1.03 : aucun.
//
//  4. EVENEMENTS DE RANGE CONDITIONNES AU RANGE
//     Spring, upthrust, SOS et SOW ne sont plus detectes qu'a l'interieur
//     d'un range valide. En markup/markdown ces evenements n'existent pas
//     dans la theorie. Les climax (SC/BC) restent detectes partout : ce
//     sont eux qui arretent une tendance et creent le range.
//
//  5. FRAICHEUR EN TEMPS REEL
//     "il y a 10 bougies" valait 5 heures en M30 et 10 mois en MN1.
//     Un evenement est desormais frais s'il respecte A LA FOIS un nombre
//     de bougies et une duree calendaire. Chaque evenement affiche son age
//     en clair (min / h / j / mois).
//
//  6. SCORE REEQUILIBRE ET NORMALISE
//     v1.02 additionnait etat + evenements : un markup cumulait +1.25 et
//     +0.5 de SOS, et une accumulation en phase C ne valait que +0.5. Le
//     score est desormais issu d'un ARBRE DE PHASE unique (pas de double
//     comptage), la phase C testee prime sur le markup, SC/BC sont scores,
//     le total est divise par la somme des poids et les TF inferieurs a H1
//     sont plafonnes car ils repetent la meme information.
//
//  7. PLANS DE TRADE FILTRES
//     Un setup dont le R:R sur TP1 est inferieur a InpMinRR est REJETE au
//     lieu d'etre imprime. Les stops s'appuient sur un vrai swing fractal,
//     plus sur l'extreme de la fenetre de 60 bougies. Un spring ou un UTAD
//     NON teste ne donne plus d'entree : il passe en SURVEILLANCE, avec la
//     condition exacte qui le transformerait en signal.
//
//  Corrections techniques : ATR stocke apres son repli, position dans le
//  range bornee et signalee quand le prix sort du range, moyenne de volume
//  purgee des bougies tronquees (seance du dimanche, jours feries), plus
//  de sur-lecture de bougies en W1/MN1, confluence filtree par distance,
//  ecriture atomique du fichier, anti-rafale sur les mises a jour.
//
//  NOTE : le volume utilise est le TICK VOLUME (seul disponible en
//  CFD/crypto MT5) - fiable en tendance, a relativiser le week-end.
//+------------------------------------------------------------------+
//  INSTALLATION :
//   1. Copier ce fichier dans :  MQL5/Indicators/
//   2. MetaEditor -> Compiler (F7)
//   3. Glisser l'indicateur sur le graphique du symbole voulu
//   4. Le fichier TXT est genere dans :  MQL5/Files/
//+------------------------------------------------------------------+
#property copyright "Wyckoff Exporter"
#property version   "1.03"
#property description "Analyse Wyckoff multi-timeframe (ranges valides, springs testes, upthrusts, climax, effort/resultat) et exporte un TXT pour Claude."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

//--- Parametres generaux
input string  InpFileName       = "Wyckoff_Analysis.txt"; // Nom du fichier de sortie
input int     InpBars           = 300;   // Nb de bougies analysees par timeframe
input int     InpRangeWindow    = 60;    // Fenetre du trading range (bougies)
input int     InpMaxLookbackDays= 730;   // Plafond calendaire de la fenetre (jours)
input int     InpEventLookback  = 40;    // Bougies scannees pour les evenements
input int     InpATRPeriod      = 14;    // Periode ATR
//--- Validation du trading range (v1.03)
input double  InpOutlierPct     = 0.05;  // Part des bougies autorisee hors des bornes
input double  InpMaxRangeATR    = 12.0;  // Largeur max d'un range (x ATR)
input int     InpMinTouches     = 2;     // Touches minimum de CHAQUE borne
input double  InpTouchTolPct    = 0.15;  // Tolerance d'une touche (x largeur)
input double  InpTrendZ         = 1.50;  // Z-score mini pour parler de tendance
//--- Evenements (v1.03)
input double  InpClimaxVolMult  = 2.0;   // Volume climax (x moyenne)
input double  InpEventVolMult   = 0.8;   // Volume mini d'un spring/UT (x moyenne)
input double  InpBreakVolMult   = 1.2;   // Volume minimum d'un SOS/SOW (x moyenne)
input double  InpSpringMinPen   = 0.25;  // Penetration MINI sous l'ice (x ATR)
input double  InpSpringMaxPen   = 1.0;   // Penetration MAXI sous l'ice (x ATR)
input double  InpTestTolATR     = 0.5;   // Tolerance du test du spring/UT (x ATR)
input double  InpTestVolRatio   = 0.8;   // Volume du test / volume du spring
//--- Fraicheur des evenements (v1.03)
input int     InpAlertMaxBars   = 10;    // Age max d'une alerte (bougies)
input int     InpAlertMaxDays   = 30;    // Age max d'une alerte (jours calendaires)
//--- Plan de trade (v1.03)
input double  InpMinRR          = 1.0;   // R:R minimum sur TP1, sinon setup rejete
input int     InpSwingStrength  = 2;     // Force du swing fractal pour les stops
input double  InpConfMaxPct     = 5.0;   // Distance max d'une zone de confluence (%)
input bool    InpAddConfluence  = true;  // Zones de confluence multi-TF
input bool    InpAddTradePlan   = true;  // Plan de trade Wyckoff
//--- Mise a jour / sortie
input int     InpUpdateSeconds  = 15;    // Frequence de mise a jour (secondes)
input bool    InpUpdateOnNewBar = true;  // Mise a jour aussi a chaque nouvelle bougie M1
input bool    InpUseCommonFolder= false; // Enregistrer dans le dossier commun (partage)
input bool    InpShowComment    = true;  // Afficher un resume sur le graphique

//--- Timeframes analyses
ENUM_TIMEFRAMES g_tfs[]     = {PERIOD_MN1,PERIOD_W1,PERIOD_D1,PERIOD_H4,PERIOD_H1,PERIOD_M30,PERIOD_M15,PERIOD_M5,PERIOD_M1};
string          g_tfNames[] = {"MN1","W1","D1","H4","H1","M30","M15","M5","M1"};
#define TF_COUNT 9
//--- Index des timeframes utilises par les plans
#define IDX_D1 2
#define IDX_H4 3
#define IDX_H1 4

//--- Confluence
double g_confLvl[];
string g_confTag[];

//--- Donnees par TF pour les plans (indices alignes sur g_tfs)
// stateCode : 0=range neutre, 1=accumulation, 2=distribution,
//             3=markup, 4=markdown, 5=indetermine
int    g_state[TF_COUNT];
double g_trHi[TF_COUNT], g_trLo[TF_COUNT];
double g_springLo[TF_COUNT], g_utHi[TF_COUNT];
double g_atrTF[TF_COUNT], g_scTF[TF_COUNT];
double g_swingLo[TF_COUNT], g_swingHi[TF_COUNT];
bool   g_isRange[TF_COUNT], g_breaking[TF_COUNT];
int    g_breakDir[TF_COUNT], g_springAge[TF_COUNT], g_utAge[TF_COUNT];
bool   g_hasSpring[TF_COUNT], g_hasUT[TF_COUNT];
bool   g_hasSpringTest[TF_COUNT], g_hasUTTest[TF_COUNT];
bool   g_hasSOS[TF_COUNT], g_hasSOW[TF_COUNT];
string g_alerts = "";
datetime g_lastWrite = 0;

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
         // v1.03 : anti-rafale. OnTimer et OnCalculate declenchaient tous
         // deux une relecture complete des 9 timeframes ; sur une nouvelle
         // bougie M1 arrivant juste apres un timer, le fichier etait
         // reecrit deux fois en une seconde.
         if(TimeCurrent() - g_lastWrite >= 2)
            WriteAnalysis();
      }
   }
   return(rates_total);
}

//+------------------------------------------------------------------+
//| ATR sur les bougies CLOSES (rates[0] exclu)                      |
//+------------------------------------------------------------------+
double CalcATR(const MqlRates &rates[], int total, int period)
{
   if(total < period+2) period = total-2;
   if(period < 1) return(0.0);
   double sum = 0.0;
   for(int i = 1; i <= period; i++)
   {
      double prevClose = rates[i+1].close;
      double tr = MathMax(rates[i].high - rates[i].low,
                  MathMax(MathAbs(rates[i].high - prevClose),
                          MathAbs(rates[i].low  - prevClose)));
      sum += tr;
   }
   return(sum/period);
}

//+------------------------------------------------------------------+
//| Volume moyen, bougies tronquees exclues                          |
//| Une seance du dimanche ou un jour ferie affiche quelques pourcent |
//| du volume habituel. Incluse dans la moyenne, elle l'ecrase et     |
//| transforme des bougies ordinaires en "climax".                    |
//+------------------------------------------------------------------+
double AverageVolume(const MqlRates &rates[], int total, int period, int &skipped)
{
   skipped = 0;
   int n = MathMin(total-1, period);
   if(n < 1) return(1.0);

   double raw = 0;
   for(int i = 1; i <= n; i++) raw += (double)rates[i].tick_volume;
   raw /= n;
   if(raw <= 0) return(1.0);

   double sum = 0; int cnt = 0;
   for(int i = 1; i <= n; i++)
   {
      double v = (double)rates[i].tick_volume;
      if(v < raw*0.2){ skipped++; continue; }
      sum += v; cnt++;
   }
   if(cnt < 3) return(raw);
   return(sum/cnt);
}

//+------------------------------------------------------------------+
//| Ecart-type realise des variations de cloture sur la fenetre      |
//| Sert a juger si un deplacement net sort du bruit. L'ATR(14) ne    |
//| convient pas : il mesure la volatilite RECENTE et sur-estime      |
//| fortement celle du debut d'une fenetre longue (MN1 surtout).      |
//+------------------------------------------------------------------+
double RealizedSigma(const MqlRates &rates[], int W)
{
   double sumSq = 0; int n = 0;
   for(int i = 1; i <= W; i++)
   {
      double d = rates[i].close - rates[i+1].close;
      sumSq += d*d; n++;
   }
   if(n < 2) return(0.0);
   return(MathSqrt(sumSq/n));
}

//+------------------------------------------------------------------+
//| Nombre de TOUCHES distinctes d'une borne                         |
//| Des bougies consecutives comptent pour une seule touche : un      |
//| range Wyckoff se reconnait a des tests SEPARES dans le temps.     |
//+------------------------------------------------------------------+
int CountTouches(const MqlRates &rates[], int W, double level, double tol, bool useHigh)
{
   int touches = 0, lastIdx = -100;
   for(int i = 1; i <= W; i++)
   {
      double v    = useHigh ? rates[i].high : rates[i].low;
      bool   near = useHigh ? ((level - v) <= tol) : ((v - level) <= tol);
      if(near)
      {
         if(i - lastIdx > 2) touches++;
         lastIdx = i;
      }
   }
   return(touches);
}

//+------------------------------------------------------------------+
//| Dernier swing fractal (le plus recent d'abord)                   |
//+------------------------------------------------------------------+
bool FindLastSwing(const MqlRates &rates[], int to, int k, bool isLow, int &idx, double &lvl)
{
   idx = -1; lvl = 0;
   for(int i = k+1; i <= to-k; i++)
   {
      bool ok = true;
      for(int j = 1; j <= k && ok; j++)
      {
         if(isLow)
         {
            if(rates[i].low  > rates[i-j].low  || rates[i].low  > rates[i+j].low)  ok = false;
         }
         else
         {
            if(rates[i].high < rates[i-j].high || rates[i].high < rates[i+j].high) ok = false;
         }
      }
      if(ok){ idx = i; lvl = isLow ? rates[i].low : rates[i].high; return(true); }
   }
   return(false);
}

//+------------------------------------------------------------------+
//| Age d'un evenement en unites lisibles                            |
//+------------------------------------------------------------------+
string FormatAge(ENUM_TIMEFRAMES tf, int bars)
{
   long sec = (long)PeriodSeconds(tf) * bars;
   if(sec < 3600)          return(StringFormat("%d min", (int)(sec/60)));
   if(sec < 86400)         return(StringFormat("%.0f h", sec/3600.0));
   if(sec < 86400*60)      return(StringFormat("%.0f j", sec/86400.0));
   return(StringFormat("%.0f mois", sec/(86400.0*30.0)));
}

//+------------------------------------------------------------------+
//| Fraicheur : un nombre de bougies ET une duree calendaire         |
//| 10 bougies valent 10 minutes en M1 et 10 mois en MN1 : le seul    |
//| compteur de bougies ne peut pas servir de critere de fraicheur.   |
//+------------------------------------------------------------------+
bool IsFreshEvent(ENUM_TIMEFRAMES tf, int bars)
{
   if(bars <= 0)                  return(false);
   if(bars > InpAlertMaxBars)     return(false);
   return((long)PeriodSeconds(tf)*bars <= (long)InpAlertMaxDays*86400);
}

//+------------------------------------------------------------------+
//| Prix de reference de l'analyse                                   |
//| Toute l'analyse est batie sur les BOUGIES. Si le flux de ticks du |
//| terminal se fige (symbole non selectionne au Market Watch, feed   |
//| interrompu), SYMBOL_BID reste bloque sur sa derniere valeur alors |
//| que l'historique continue d'avancer, et plans et distances de     |
//| confluence sont calcules contre un prix faux. Observe le          |
//| 10/08/2026 sur XAUUSD : Bid fige a 4337.44 pendant 36 minutes     |
//| pendant que les bougies M1 montaient a 4394.98. Les 57 points     |
//| d'ecart inversaient le signe de 3 zones de confluence sur 4 :     |
//| des niveaux SOUS le prix etaient annonces au-DESSUS.              |
//| On prend donc la cloture de la bougie en cours comme reference,   |
//| et on signale l'ecart au lieu de le subir.                        |
//+------------------------------------------------------------------+
double ReferencePrice(double bid, double &gap)
{
   gap = 0.0;
   double barPrice = iClose(_Symbol, PERIOD_M1, 0);
   if(barPrice <= 0) barPrice = iClose(_Symbol, _Period, 0);
   if(barPrice <= 0) return(bid);          // pas d'historique : on subit le tick
   if(bid > 0) gap = bid - barPrice;
   return(barPrice);
}

//+------------------------------------------------------------------+
//| Diagnostic du flux de ticks                                      |
//| Signaler l'ecart ne suffit pas : il faut dire OU chercher. On     |
//| interroge le terminal sur les trois causes possibles - symbole    |
//| absent du Market Watch, terminal deconnecte, symbole desactive -  |
//| et on date le dernier tick recu.                                  |
//+------------------------------------------------------------------+
string TickDiagnostic()
{
   string s = "";
   bool selected  = (SymbolInfoInteger(_Symbol, SYMBOL_SELECT) != 0);
   bool connected = (TerminalInfoInteger(TERMINAL_CONNECTED) != 0);
   long tradeMode = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE);

   s += StringFormat("  - Symbole %s dans le Market Watch : %s\n", _Symbol, (selected ? "OUI" : "NON  <== cause probable"));
   s += StringFormat("  - Terminal connecte au serveur : %s\n", (connected ? "OUI" : "NON  <== cause probable"));
   s += StringFormat("  - Mode de trading du symbole : %s\n",
          (tradeMode == SYMBOL_TRADE_MODE_DISABLED ? "DESACTIVE  <== cause probable" :
          (tradeMode == SYMBOL_TRADE_MODE_CLOSEONLY ? "cloture uniquement" :
          (tradeMode == SYMBOL_TRADE_MODE_LONGONLY  ? "achat uniquement" :
          (tradeMode == SYMBOL_TRADE_MODE_SHORTONLY ? "vente uniquement" : "complet")))));

   MqlTick tick;
   if(SymbolInfoTick(_Symbol, tick) && tick.time > 0)
   {
      long age = (long)TimeCurrent() - (long)tick.time;
      s += StringFormat("  - Dernier tick recu : %s (il y a %d s)%s\n",
             TimeToString(tick.time, TIME_DATE|TIME_SECONDS), (int)age,
             (age > 120 ? "  <== flux arrete" : ""));
   }
   else
      s += "  - Aucun tick disponible pour ce symbole  <== cause probable\n";

   if(selected && connected)
      s += "  - Si tout est OK ci-dessus : graphique hors ligne ou symbole personnalise ?\n";
   return(s);
}

//+------------------------------------------------------------------+
//| Poids des timeframes                                             |
//| v1.03 : M30..M1 fortement reduits. Ces quatre TF sont presque     |
//| parfaitement correles entre eux : en v1.02 ils pesaient 2.0 au    |
//| total, autant que le MN1, pour une seule et meme information.     |
//+------------------------------------------------------------------+
double TFWeight(ENUM_TIMEFRAMES tf)
{
   switch(tf)
   {
      case PERIOD_MN1: return(2.00);
      case PERIOD_W1:  return(1.80);
      case PERIOD_D1:  return(1.60);
      case PERIOD_H4:  return(1.30);
      case PERIOD_H1:  return(1.00);
      case PERIOD_M30: return(0.50);
      case PERIOD_M15: return(0.35);
      case PERIOD_M5:  return(0.20);
      case PERIOD_M1:  return(0.10);
      default:         return(1.00);
   }
}

//+------------------------------------------------------------------+
//| Confluence                                                       |
//+------------------------------------------------------------------+
void PushConf(double lvl, string tag)
{
   if(lvl <= 0) return;
   int n = ArraySize(g_confLvl);
   ArrayResize(g_confLvl, n+1);
   ArrayResize(g_confTag, n+1);
   g_confLvl[n] = lvl;
   g_confTag[n] = tag;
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
string BuildConfluence(double price)
{
   int n = ArraySize(g_confLvl);
   if(n < 2) return("Aucune zone de confluence detectee.\n");

   int idx[]; ArrayResize(idx, n);
   for(int i = 0; i < n; i++) idx[i] = i;
   for(int a = 0; a < n-1; a++)
      for(int b = a+1; b < n; b++)
         if(g_confLvl[idx[b]] < g_confLvl[idx[a]]){ int t=idx[a]; idx[a]=idx[b]; idx[b]=t; }

   double thr = price*0.0008; if(thr <= 0) thr = _Point*50;

   string out = ""; int zones = 0, dropped = 0;
   int i = 0;
   while(i < n)
   {
      int j = i;
      double sum = g_confLvl[idx[i]];
      int cnt = 1;
      string tfs = " " + g_confTag[idx[i]] + " ";
      while(j+1 < n && (g_confLvl[idx[j+1]] - g_confLvl[idx[j]]) <= thr)
      {
         j++;
         sum += g_confLvl[idx[j]];
         cnt++;
         if(StringFind(tfs, " "+g_confTag[idx[j]]+" ") < 0) tfs += g_confTag[idx[j]] + " ";
      }
      int distinct = CountTokens(tfs);
      if(distinct >= 2)
      {
         double center = sum/cnt;
         double dist   = center - price;
         // v1.03 : une zone a 29% du prix n'est pas une zone de trading.
         if(price > 0 && MathAbs(dist)/price*100.0 > InpConfMaxPct)
         {
            dropped++;
         }
         else
         {
            zones++;
            string distStr = (dist>=0 ? "+" : "") + DoubleToString(dist,_Digits);
            out += StringFormat("  Zone %d : ~%s  (%d niveaux / %d TF :%s)  dist %s (%.2f%%)\n",
                     zones, DoubleToString(center,_Digits), cnt, distinct, tfs,
                     distStr, dist/price*100.0);
         }
      }
      i = j+1;
   }
   if(zones == 0) out = "Aucune zone de confluence multi-TF a moins de " + DoubleToString(InpConfMaxPct,1) + "% du prix.\n";
   if(dropped > 0) out += StringFormat("  (%d zone(s) ecartee(s) : au-dela de %.1f%% du prix)\n", dropped, InpConfMaxPct);
   return(out);
}

//+------------------------------------------------------------------+
//| Analyse Wyckoff d'un timeframe                                   |
//+------------------------------------------------------------------+
string AnalyzeWyckoff(int tfIndex, ENUM_TIMEFRAMES tf, string tfName, double &biasScore, double &atrOut)
{
   biasScore = 0; atrOut = 0;
   MqlRates rates[];
   ArraySetAsSeries(rates,true);

   // v1.03 : on demande exactement ce dont on a besoin. La v1.02 chargeait
   // toutes les bougies disponibles en W1/MN1 (501 en W1) pour n'en
   // exploiter que InpRangeWindow.
   int want = MathMax(InpBars, 2*InpRangeWindow + InpATRPeriod + 5);
   int total = CopyRates(_Symbol, tf, 0, want, rates);
   int minBars = (tf >= PERIOD_W1) ? 20 : 30;
   if(total < minBars)
      return(StringFormat("================ %s ================\nDonnees insuffisantes (%d bougies, minimum %d).\n\n",
             tfName, total, minBars));

   double price = rates[0].close;

   // ----- ATR : le repli est applique AVANT le stockage -----
   // v1.02 stockait g_atrTF avant le repli : un ATR nul donnait ensuite un
   // stop colle au spring, sans la moindre marge.
   double atr = CalcATR(rates, total, MathMin(InpATRPeriod, total-2));
   if(atr <= 0) atr = price*0.001;
   atrOut = atr;
   g_atrTF[tfIndex] = atr;

   // ----- Volume moyen (tick volume), bougies tronquees exclues -----
   int stubs = 0;
   double vAvg = AverageVolume(rates, total, 20, stubs);
   if(vAvg <= 0) vAvg = 1;
   double vLast     = (double)rates[1].tick_volume;
   bool   lastIsStub = (vLast < vAvg*0.2);

   // ----- Bornes ROBUSTES de la fenetre -----
   // L'ice et le creek ne sont PAS les extremes bruts. Un range Wyckoff est
   // defini par le niveau qui TIENT, et un spring perce ce niveau : si la
   // borne est l'extreme brut, le spring la deplace, la borne n'est plus
   // touchee qu'une fois et le range s'auto-invalide. On ecarte donc les
   // InpOutlierPct % de bougies les plus extremes. Sans cette borne robuste,
   // injecter un vrai spring faisait tomber la validation du range de 200/200
   // a 112/200 : le spring detruisait le range qu'il est cense confirmer.
   // Plafond CALENDAIRE. 60 bougies ne signifient pas la meme chose partout :
   // en MN1 cela fait cinq ans, et ce timeframe pese 2.00 sur une somme de
   // poids de 8.85. Une lecture de tendance a cinq ans representait ainsi plus
   // de 40 % de la masse du score global (mesure du 10/08 : MN1 apportait
   // +1.70 sur +2.64) alors que son horizon n'est pas celui d'un trade H1.
   // Le plafond ne touche que le MN1 (60 -> 24 bougies a 730 jours) : partout
   // ailleurs 60 bougies restent en deca de deux ans.
   int W = MathMin(total-2, InpRangeWindow);
   int barsPerCap = (PeriodSeconds(tf) > 0)
                    ? (int)((long)InpMaxLookbackDays*86400 / PeriodSeconds(tf)) : W;
   if(barsPerCap >= 12 && barsPerCap < W) W = barsPerCap;
   double lowsArr[], highsArr[];
   ArrayResize(lowsArr, W); ArrayResize(highsArr, W);
   for(int i = 1; i <= W; i++)
   {
      lowsArr[i-1]  = rates[i].low;
      highsArr[i-1] = rates[i].high;
   }
   ArraySort(lowsArr); ArraySort(highsArr);      // ordre croissant
   int kOut = (int)MathMax(1.0, MathFloor(W*InpOutlierPct));
   if(kOut > W/4) kOut = W/4;
   if(kOut < 1)   kOut = 1;
   double trLo   = lowsArr[kOut];                // ice robuste
   double trHi   = highsArr[W-1-kOut];           // creek robuste
   double hardLo = lowsArr[0];                   // extremes bruts (report)
   double hardHi = highsArr[W-1];
   double width  = trHi - trLo;
   if(width <= 0){ trLo = hardLo; trHi = hardHi; width = trHi - trLo; }

   // ----- Validation du trading range -----
   double netMove  = rates[1].close - rates[W].close;
   double sigmaBar = RealizedSigma(rates, W);
   double sigmaNet = sigmaBar*MathSqrt((double)W);
   double zMove    = (sigmaNet > 0) ? netMove/sigmaNet : 0.0;

   double tol   = width*InpTouchTolPct;
   int touchHi  = CountTouches(rates, W, trHi, tol, true);
   int touchLo  = CountTouches(rates, W, trLo, tol, false);
   bool widthOK = (width > 0 && width <= InpMaxRangeATR*atr);
   bool touchOK = (touchHi >= InpMinTouches && touchLo >= InpMinTouches);
   // Pas de critere de "deplacement net faible devant la largeur" : il faisait
   // doublon avec le z-test tout en etant faux au sens de Wyckoff. Un range
   // parcouru du bas vers le haut reste un range - c'est meme le cas normal
   // d'une accumulation qui aboutit. Sur le rapport XAUUSD du 10/08, ce seul
   // critere rejetait le M30 (largeur 4.0 ATR, 3 touches en haut, 4 en bas,
   // z = +0.36) : un range de manuel refuse pour 0.57 au lieu de 0.50.
   // L'absence de tendance se mesure par |z| < InpTrendZ, et rien d'autre.
   bool trendOK = (MathAbs(zMove) < InpTrendZ);
   bool isRange = (widthOK && touchOK && trendOK);

   string rangeDiag = StringFormat("largeur %.1f ATR %s | touches haut %d / bas %d %s | z %+.2f %s",
        (atr>0 ? width/atr : 0), (widthOK ? "OK" : "REFUS"),
        touchHi, touchLo, (touchOK ? "OK" : "REFUS"),
        zMove, (trendOK ? "OK (pas de tendance)" : "REFUS (tendance)"));

   // ----- Contexte -----
   int Wprev = MathMin(total-2, W*2);
   double prevMove  = rates[W].close - rates[Wprev].close;
   double prevSigma = sigmaBar*MathSqrt((double)MathMax(Wprev-W, 1));

   // Le prix a-t-il deja quitte le range ? Annoncer "DISTRIBUTION potentielle"
   // alors que le prix est 22% de largeur AU-DESSUS du creek est contradictoire :
   // le rapport disait a la fois "RANGE VALIDE" et "le range est CASSE". Tant
   // qu'aucune cloture ne confirme la cassure (SOS/SOW), la lecture
   // directionnelle du range est SUSPENDUE, pas inversee.
   int rangeBreak = 0;
   if(isRange)
   {
      if(price > trHi)      rangeBreak = +1;
      else if(price < trLo) rangeBreak = -1;
   }

   int stateCode; string state;
   if(isRange)
   {
      // A priori seulement : il sera reexamine une fois les evenements connus.
      if(prevMove < -prevSigma)     { stateCode = 1; state = "ACCUMULATION potentielle (range valide apres baisse)"; }
      else if(prevMove > prevSigma) { stateCode = 2; state = "DISTRIBUTION potentielle (range valide apres hausse)"; }
      else                          { stateCode = 0; state = "RANGE valide / consolidation neutre"; }
   }
   else if(zMove >= InpTrendZ)   { stateCode = 3; state = "MARKUP (tendance haussiere en cours)"; }
   else if(zMove <= -InpTrendZ)  { stateCode = 4; state = "MARKDOWN (tendance baissiere en cours)"; }
   else                          { stateCode = 5; state = "INDETERMINE (ni range valide, ni tendance significative)"; }

   // ----- Position dans la fenetre -----
   // Hors range valide, mesurer la position contre des bornes robustes n'a pas
   // de sens : les bougies extremes ayant ete ecartees, le prix sort
   // couramment de l'intervalle et on affichait des "138%" qui ne veulent rien
   // dire. On se rabat alors sur les extremes bruts, qui bornent la fenetre.
   double posRef = (isRange || (hardHi-hardLo) <= 0) ? width : (hardHi-hardLo);
   double posBase = (isRange || (hardHi-hardLo) <= 0) ? trLo : hardLo;
   double posRaw = (posRef > 0) ? (price-posBase)/posRef*100.0 : 50.0;
   string posTxt;
   if(!isRange)
      posTxt = "indicatif, dans l'amplitude brute (pas de range valide : creek/ice non definis)";
   else if(posRaw > 100.0)
      posTxt = "AU-DESSUS du creek : le range est CASSE (sortie haussiere, pas 'haut de range')";
   else if(posRaw < 0.0)
      posTxt = "SOUS l'ice : le range est CASSE (sortie baissiere, pas 'bas de range')";
   else if(posRaw > 75.0)
      posTxt = "proche du HAUT du range (creek / resistance)";
   else if(posRaw < 25.0)
      posTxt = "proche du BAS du range (ice / support)";
   else
      posTxt = "milieu du range (no trade zone)";
   double pos = MathMax(0.0, MathMin(100.0, posRaw));

   // ----- Evenements -----
   int scan = MathMin(W-1, InpEventLookback);
   string events = "";

   // Climax (SC / BC) : detectes dans TOUS les etats, ce sont eux qui
   // arretent une tendance et donnent naissance au range (phase A).
   int scIdx = -1, bcIdx = -1;
   for(int i = 1; i <= scan; i++)
   {
      double rng = rates[i].high - rates[i].low;
      double vol = (double)rates[i].tick_volume;
      if(vol >= vAvg*InpClimaxVolMult && rng >= atr*1.5)
      {
         bool down = rates[i].close < rates[i].open;
         if(down  && width > 0 && (rates[i].low - trLo) < width*0.25 && scIdx < 0) scIdx = i;
         if(!down && width > 0 && (trHi - rates[i].high) < width*0.25 && bcIdx < 0) bcIdx = i;
      }
   }
   if(scIdx > 0) events += StringFormat("SC (Selling Climax) il y a %d bougie(s) [%s] pres du bas ; ",
                              scIdx, FormatAge(tf, scIdx));
   if(bcIdx > 0) events += StringFormat("BC (Buying Climax) il y a %d bougie(s) [%s] pres du haut ; ",
                              bcIdx, FormatAge(tf, bcIdx));

   // Spring / Upthrust / SOS / SOW : uniquement DANS un range valide.
   int springIdx = -1, utIdx = -1, sosIdx = -1, sowIdx = -1;
   int springTestIdx = -1, utTestIdx = -1;
   double springLow = 0, utHigh = 0, springRef = 0, utRef = 0;
   double springVol = 0, utVol = 0;
   int scanBrk = MathMin(10, scan);

   if(isRange)
   {
      springRef = trLo; utRef = trHi;
      for(int i = 1; i <= scan; i++)
      {
         // La bougie doit etre l'EXTREME de la fenetre : on la compare a
         // toutes les AUTRES bougies. v1.02 ne regardait que les bougies plus
         // anciennes, si bien que la fenetre de reference retrecissait avec
         // l'anciennete et que tout nouveau plus bas devenait un "spring".
         double othLo = DBL_MAX, othHi = -DBL_MAX;
         for(int j = 1; j <= W; j++)
         {
            if(j == i) continue;
            if(rates[j].low  < othLo) othLo = rates[j].low;
            if(rates[j].high > othHi) othHi = rates[j].high;
         }
         double vol = (double)rates[i].tick_volume;

         // SPRING : extreme de la fenetre, penetration NETTE mais mesuree
         // sous l'ice qui tenait, cloture reintegree au-dessus, volume reel.
         // Le plancher InpSpringMinPen elimine la simple meche de bruit qui
         // depasse d'un tick : c'est lui qui fait tomber les faux positifs.
         if(springIdx < 0)
         {
            double pen = trLo - rates[i].low;
            if(rates[i].low < othLo
               && pen >= InpSpringMinPen*atr && pen <= InpSpringMaxPen*atr
               && rates[i].close > trLo
               && vol >= vAvg*InpEventVolMult)
            {
               springIdx = i; springLow = rates[i].low; springVol = vol;
            }
         }
         // UPTHRUST : symetrique au-dessus du creek
         if(utIdx < 0)
         {
            double pen = rates[i].high - trHi;
            if(rates[i].high > othHi
               && pen >= InpSpringMinPen*atr && pen <= InpSpringMaxPen*atr
               && rates[i].close < trHi
               && vol >= vAvg*InpEventVolMult)
            {
               utIdx = i; utHigh = rates[i].high; utVol = vol;
            }
         }
         // SOS / SOW : cassure CLOTUREE au-dela de la borne, avec volume
         if(i <= scanBrk)
         {
            if(sosIdx < 0 && rates[i].close > trHi && vol >= vAvg*InpBreakVolMult) sosIdx = i;
            if(sowIdx < 0 && rates[i].close < trLo && vol >= vAvg*InpBreakVolMult) sowIdx = i;
         }
      }

      // Exclusion mutuelle : un spring et un upthrust ne peuvent pas etre
      // actifs simultanement. v1.02 additionnait les deux (+0.75 -0.75) et
      // annulait le signal au lieu de trancher. Seul le dernier test compte.
      if(springIdx > 0 && utIdx > 0)
      {
         if(springIdx < utIdx)
         {
            events += StringFormat("[UPTHRUST anterieur il y a %d bougie(s) neutralise par le spring plus recent] ; ", utIdx);
            utIdx = -1; utHigh = 0;
         }
         else
         {
            events += StringFormat("[SPRING anterieur il y a %d bougie(s) neutralise par l'upthrust plus recent] ; ", springIdx);
            springIdx = -1; springLow = 0;
         }
      }

      // TEST du spring : retour sur la zone du spring, sans la casser,
      // sur volume decroissant. C'est lui qui valide la phase C.
      if(springIdx > 0)
         for(int j = 1; j < springIdx; j++)
            if(rates[j].low >= springLow
               && rates[j].low <= springLow + InpTestTolATR*atr
               && rates[j].close > springRef
               && (double)rates[j].tick_volume <= springVol*InpTestVolRatio)
            { springTestIdx = j; break; }

      if(utIdx > 0)
         for(int j = 1; j < utIdx; j++)
            if(rates[j].high <= utHigh
               && rates[j].high >= utHigh - InpTestTolATR*atr
               && rates[j].close < utRef
               && (double)rates[j].tick_volume <= utVol*InpTestVolRatio)
            { utTestIdx = j; break; }
   }
   else
   {
      events += "[pas de range valide : spring / upthrust / SOS / SOW non applicables] ; ";
   }

   if(springIdx > 0)
      events += StringFormat("SPRING il y a %d bougie(s) [%s] (bas %s, penetration %.2f ATR)%s ; ",
                   springIdx, FormatAge(tf, springIdx), DoubleToString(springLow,_Digits),
                   (springRef-springLow)/atr,
                   (springTestIdx > 0 ? StringFormat(" + TEST confirme il y a %d bougie(s)", springTestIdx)
                                      : " (NON teste)"));
   if(utIdx > 0)
      events += StringFormat("UPTHRUST il y a %d bougie(s) [%s] (haut %s, penetration %.2f ATR)%s ; ",
                   utIdx, FormatAge(tf, utIdx), DoubleToString(utHigh,_Digits),
                   (utHigh-utRef)/atr,
                   (utTestIdx > 0 ? StringFormat(" + TEST confirme il y a %d bougie(s)", utTestIdx)
                                  : " (NON teste)"));
   if(sosIdx > 0) events += StringFormat("SOS (cassure haussiere du creek avec volume) il y a %d bougie(s) [%s] ; ",
                                sosIdx, FormatAge(tf, sosIdx));
   if(sowIdx > 0) events += StringFormat("SOW (cassure baissiere de l'ice avec volume) il y a %d bougie(s) [%s] ; ",
                                sowIdx, FormatAge(tf, sowIdx));
   if(events == "") events = "aucun evenement marquant recent";

   // ----- Reconciliation : les EVENEMENTS priment sur l'anteriorite -----
   // Le mouvement precedent n'est qu'un a priori. En Wyckoff, ce qui distingue
   // une re-accumulation d'une distribution, ce ne sont pas les bougies d'avant
   // le range, ce sont les evenements DEDANS : un spring au plancher signe une
   // absorption, un upthrust au plafond signe une offre. Le rapport du 10/08
   // 20:05 annoncait "DISTRIBUTION potentielle" sur un M30 qui contenait un
   // spring a 4313.47 et dont le prix venait de franchir le creek : la
   // sequence d'une re-accumulation, etiquetee a l'envers.
   if(isRange && springIdx > 0 && utIdx < 0 && stateCode != 1)
   {
      stateCode = 1;
      state = "RE-ACCUMULATION (SPRING dans le range : l'evenement prime sur le mouvement anterieur)";
   }
   else if(isRange && utIdx > 0 && springIdx < 0 && stateCode != 2)
   {
      stateCode = 2;
      state = "RE-DISTRIBUTION (UPTHRUST dans le range : l'evenement prime sur le mouvement anterieur)";
   }
   if(rangeBreak > 0) state += " -- MAIS le prix est DEJA AU-DESSUS du creek : lecture suspendue";
   if(rangeBreak < 0) state += " -- MAIS le prix est DEJA SOUS l'ice : lecture suspendue";

   // ----- Effort vs resultat (3 dernieres bougies) -----
   string effort = "normal";
   double effortScore = 0;
   if(total > 5)
   {
      double v3 = (double)rates[1].tick_volume + (double)rates[2].tick_volume + (double)rates[3].tick_volume;
      double move3 = MathAbs(rates[1].close - rates[4].close);
      if(v3 >= 3.0*vAvg*1.3 && move3 <= atr*0.5)
      {
         effort = "EFFORT ELEVE SANS RESULTAT (absorption probable)";
         // Le signe n'a de sens qu'aux bornes d'un range VALIDE.
         if(isRange)
         {
            if(pos > 75.0)      effortScore = -0.30;  // offre absorbee au plafond
            else if(pos < 25.0) effortScore = +0.30;  // demande absorbee au plancher
         }
      }
      else if(v3 <= 3.0*vAvg*0.7 && move3 >= atr*1.2)
         effort = "mouvement sans volume (poussee fragile)";
   }

   // ----- Dominance demande / offre (30 dernieres bougies) -----
   double vUp = 0, vDn = 0;
   // Meme raison : 30 bougies MN1 feraient 30 mois de "volume recent". La
   // dominance ne regarde jamais plus loin que la fenetre d'analyse elle-meme.
   int domN = MathMin(MathMin(total-1, 30), W);
   for(int i = 1; i <= domN; i++)
   {
      double v = (double)rates[i].tick_volume;
      if(v < vAvg*0.2) continue;                 // bougie tronquee ignoree
      if(rates[i].close > rates[i].open)      vUp += v;
      else if(rates[i].close < rates[i].open) vDn += v;
   }
   string dom = "equilibre";
   double domScore = 0;
   if(vUp > vDn*1.2){ dom = "DEMANDE dominante (volume haussier superieur)"; domScore = +0.25; }
   else if(vDn > vUp*1.2){ dom = "OFFRE dominante (volume baissier superieur)"; domScore = -0.25; }

   // ----- Phase + score : un seul arbre, pas de double comptage -----
   string phase = "";
   double phaseScore = 0;
   if(rangeBreak != 0)              // RANGE EN COURS DE RESOLUTION
   {
      // Le prix est hors des bornes. Deux cas seulement : la cassure est
      // confirmee par une cloture avec volume (SOS/SOW, phase D), ou elle ne
      // l'est pas et l'on n'a rien a dire. Pas de biais directionnel herite
      // d'un contexte que le prix vient de quitter.
      // Une sortie non confirmee n'est pas une page blanche : si le range
      // contient un evenement qui va DANS LE SENS de la sortie (spring puis
      // franchissement du creek = jump across the creek), la sequence est
      // coherente et vaut mieux qu'un zero. Elle reste inferieure a un SOS
      // confirme, et un spring non teste sort encore 38 fois sur 200 sans
      // cause reelle : d'ou +0.30 seulement, +0.60 si le spring est teste.
      if(rangeBreak > 0)
      {
         if(sosIdx > 0)
         { phase = "phase D (SOS confirme : sortie haussiere du range)"; phaseScore = +1.20; }
         else if(springIdx > 0)
         { phase = StringFormat("sortie haussiere NON CONFIRMEE, mais le range contient un SPRING%s : "
                                "sequence d'accumulation coherente (jump across the creek) - "
                                "confirmation = cloture au-dessus du creek avec volume",
                    (springTestIdx > 0 ? " TESTE" : " non teste"));
           phaseScore = (springTestIdx > 0 ? +0.60 : +0.30); }
         else
         { phase = "sortie haussiere NON CONFIRMEE (aucune cloture au-dela du creek "
                   "avec volume) : attendre le SOS ou le retour dans le range"; phaseScore = 0.00; }
      }
      else
      {
         if(sowIdx > 0)
         { phase = "phase D (SOW confirme : sortie baissiere du range)"; phaseScore = -1.20; }
         else if(utIdx > 0)
         { phase = StringFormat("sortie baissiere NON CONFIRMEE, mais le range contient un UPTHRUST%s : "
                                "sequence de distribution coherente - "
                                "confirmation = cloture sous l'ice avec volume",
                    (utTestIdx > 0 ? " TESTE" : " non teste"));
           phaseScore = (utTestIdx > 0 ? -0.60 : -0.30); }
         else
         { phase = "sortie baissiere NON CONFIRMEE (aucune cloture au-dela de l'ice "
                   "avec volume) : attendre le SOW ou le retour dans le range"; phaseScore = 0.00; }
      }
   }
   else if(stateCode == 1)          // ACCUMULATION
   {
      // L'ecart entre spring teste (+1.50) et spring non teste (+0.60) est
      // mesure, pas arbitraire : sur 200 ranges synthetiques, le TEST ressort
      // 184 fois quand un vrai spring est present et 0 fois quand il n'y en a
      // pas. Un spring non teste, lui, sort encore 38 fois sur 200 sans cause
      // reelle : il vaut une surveillance, pas une conviction.
      if(sosIdx > 0)                     { phase = "phase D (SOS : sortie de range en cours)";                 phaseScore = +1.20; }
      else if(springIdx>0 && springTestIdx>0){ phase = "phase C CONFIRMEE (spring teste sur volume decroissant)"; phaseScore = +1.50; }
      else if(springIdx > 0)             { phase = "phase C (spring non teste : attendre le test)";            phaseScore = +0.60; }
      else if(scIdx > 0)                 { phase = "phase A/B (climax puis construction de cause)";            phaseScore = +0.40; }
      else                               { phase = "phase B (construction de cause)";                          phaseScore = +0.30; }
      if(utIdx > 0){ phase += " [UTAD present : accumulation contestee]"; phaseScore -= 0.60; }
   }
   else if(stateCode == 2)          // DISTRIBUTION
   {
      if(sowIdx > 0)                     { phase = "phase D (SOW : sortie de range en cours)";                 phaseScore = -1.20; }
      else if(utIdx>0 && utTestIdx>0)    { phase = "phase C CONFIRMEE (UTAD teste sur volume decroissant)";    phaseScore = -1.50; }
      else if(utIdx > 0)                 { phase = "phase C (UTAD non teste : attendre le LPSY)";              phaseScore = -0.60; }
      else if(bcIdx > 0)                 { phase = "phase A/B (climax puis construction)";                     phaseScore = -0.40; }
      else                               { phase = "phase B (construction de cause)";                          phaseScore = -0.30; }
      if(springIdx > 0){ phase += " [SPRING present : distribution contestee]"; phaseScore += 0.60; }
   }
   else if(stateCode == 0)          // RANGE sans contexte directionnel
   {
      phase = "range sans contexte directionnel (cause en construction)";
      if(springIdx > 0) phaseScore += (springTestIdx > 0 ? 0.90 : 0.35);
      if(utIdx > 0)     phaseScore -= (utTestIdx > 0 ? 0.90 : 0.35);
      if(sosIdx > 0)    phaseScore += 0.40;
      if(sowIdx > 0)    phaseScore -= 0.40;
   }
   else if(stateCode == 3)          // MARKUP
   {
      // Phase E : la cause se consomme. Deliberement plus faible qu'une
      // phase C/D d'accumulation : Wyckoff achete la cause, pas l'effet.
      phase = "phase E (markup : la cause se consomme a la hausse)";
      phaseScore = +0.60;
   }
   else if(stateCode == 4)
   {
      phase = "phase E (markdown : la cause se consomme a la baisse)";
      phaseScore = -0.60;
   }
   else
   {
      phase = "hors cadre Wyckoff exploitable (pas de structure lisible)";
      phaseScore = 0.0;
   }

   // Climax scores, uniquement s'ils sont FRAIS.
   double climaxScore = 0;
   if(IsFreshEvent(tf, scIdx)) climaxScore += 0.50;
   if(IsFreshEvent(tf, bcIdx)) climaxScore -= 0.50;

   double sc = phaseScore + climaxScore + domScore + effortScore;
   biasScore = sc;

   // ----- Swings reels (pour les stops des plans) -----
   int swLoIdx, swHiIdx; double swLo = 0, swHi = 0;
   FindLastSwing(rates, W, InpSwingStrength, true,  swLoIdx, swLo);
   FindLastSwing(rates, W, InpSwingStrength, false, swHiIdx, swHi);

   // ----- Stockage plan + confluence + alertes -----
   g_state[tfIndex]        = stateCode;
   g_isRange[tfIndex]      = isRange;
   g_breaking[tfIndex]     = (rangeBreak != 0);
   g_breakDir[tfIndex]     = rangeBreak;
   g_springAge[tfIndex]    = (springIdx > 0 ? springIdx : 0);
   g_utAge[tfIndex]        = (utIdx > 0 ? utIdx : 0);
   g_trHi[tfIndex]         = trHi;
   g_trLo[tfIndex]         = trLo;
   g_scTF[tfIndex]         = sc;
   g_swingLo[tfIndex]      = swLo;
   g_swingHi[tfIndex]      = swHi;
   g_springLo[tfIndex]     = (springIdx > 0 ? springLow : 0);
   g_utHi[tfIndex]         = (utIdx > 0 ? utHigh : 0);
   g_hasSpring[tfIndex]    = (springIdx > 0);
   g_hasUT[tfIndex]        = (utIdx > 0);
   g_hasSpringTest[tfIndex]= (springTestIdx > 0);
   g_hasUTTest[tfIndex]    = (utTestIdx > 0);
   g_hasSOS[tfIndex]       = (sosIdx > 0);
   g_hasSOW[tfIndex]       = (sowIdx > 0);

   if(InpAddConfluence)
   {
      // Un extreme d'impulsion n'est pas un creek/ice : hors range valide
      // on publie les swings reels plutot que les bornes de la fenetre.
      if(isRange){ PushConf(trHi, tfName); PushConf(trLo, tfName); }
      else       { PushConf(swHi, tfName); PushConf(swLo, tfName); }
      if(springIdx > 0) PushConf(springLow, tfName);
      if(utIdx > 0)     PushConf(utHigh, tfName);
   }

   if(IsFreshEvent(tf, springIdx))
      g_alerts += StringFormat("  - %s : SPRING recent (%s)%s -> signal haussier%s\n",
                     tfName, FormatAge(tf, springIdx),
                     (springTestIdx > 0 ? " + test confirme" : ""),
                     (springTestIdx > 0 ? " FORT" : " a confirmer par le test"));
   if(IsFreshEvent(tf, utIdx))
      g_alerts += StringFormat("  - %s : UPTHRUST recent (%s)%s -> signal baissier%s\n",
                     tfName, FormatAge(tf, utIdx),
                     (utTestIdx > 0 ? " + test confirme" : ""),
                     (utTestIdx > 0 ? " FORT" : " a confirmer par le LPSY"));
   if(IsFreshEvent(tf, scIdx))
      g_alerts += StringFormat("  - %s : Selling Climax recent (%s) -> fin de baisse possible\n", tfName, FormatAge(tf, scIdx));
   if(IsFreshEvent(tf, bcIdx))
      g_alerts += StringFormat("  - %s : Buying Climax recent (%s) -> fin de hausse possible\n", tfName, FormatAge(tf, bcIdx));
   if(StringFind(effort,"absorption") >= 0)
      g_alerts += StringFormat("  - %s : effort sans resultat (%s)\n", tfName, posTxt);
   if(stubs > 3)
      g_alerts += StringFormat("  - %s : %d bougie(s) tronquee(s) ecartee(s) du calcul de volume\n", tfName, stubs);

   // ----- Bloc texte -----
   string s = "";
   s += "================ " + tfName + " ================\n";
   s += StringFormat("Bougies analysees : %d | fenetre d'analyse : %d bougies (%s)\n",
          total, W, FormatAge(tf, W));
   s += StringFormat("Contexte Wyckoff : %s\n", state);
   s += StringFormat("Phase estimee : %s\n", phase);
   s += StringFormat("Validation du range : %s -> %s\n", rangeDiag, (isRange ? "RANGE VALIDE" : "PAS DE RANGE"));
   if(isRange)
      s += StringFormat("Trading range (%d bougies) : ice %s / creek %s | largeur %s (%.1f ATR)\n",
             W, DoubleToString(trLo,_Digits), DoubleToString(trHi,_Digits),
             DoubleToString(width,_Digits), (atr > 0 ? width/atr : 0));
   else
      s += StringFormat("Bornes de la fenetre (%d bougies, NON structurelles) : bas %s / haut %s | amplitude %s (%.1f ATR)\n",
             W, DoubleToString(trLo,_Digits), DoubleToString(trHi,_Digits),
             DoubleToString(width,_Digits), (atr > 0 ? width/atr : 0));
   s += StringFormat("Extremes bruts de la fenetre : %s / %s (bornes robustes : %d bougie(s) extremes ecartee(s) de chaque cote)\n",
          DoubleToString(hardLo,_Digits), DoubleToString(hardHi,_Digits), kOut);
   s += StringFormat("Derniers swings : bas %s / haut %s\n",
          (swLo>0?DoubleToString(swLo,_Digits):"n/a"), (swHi>0?DoubleToString(swHi,_Digits):"n/a"));
   s += StringFormat("Position : %.1f%% -> %s\n", posRaw, posTxt);
   s += StringFormat("Deplacement net %d bougies : %s | z = %+.2f (seuil tendance %.2f)%s | precedent : %s\n",
          W, DoubleToString(netMove,_Digits), zMove, InpTrendZ,
          (MathAbs(MathAbs(zMove)-InpTrendZ) < 0.20 ? "  [PROCHE DU SEUIL : etat instable d'une bougie a l'autre]" : ""),
          DoubleToString(prevMove,_Digits));
   s += StringFormat("Evenements : %s\n", events);
   s += StringFormat("Effort vs resultat : %s\n", effort);
   s += StringFormat("Dominance volume (30 bougies) : %s\n", dom);
   s += StringFormat("Volume derniere bougie close : %.0f (moy20 hors tronquees : %.0f -> %.0f%%)%s\n",
          vLast, vAvg, vLast/vAvg*100.0,
          (lastIsStub ? "  [BOUGIE TRONQUEE : lecture volume non representative]" : ""));
   s += StringFormat("ATR(%d) : %s\n", MathMin(InpATRPeriod,total-2), DoubleToString(atr,_Digits));
   s += StringFormat("Score Wyckoff : %+.2f  (phase %+.2f | climax %+.2f | dominance %+.2f | effort %+.2f)\n\n",
          sc, phaseScore, climaxScore, domScore, effortScore);
   return(s);
}

//+------------------------------------------------------------------+
//| Formatage d'un setup avec controle du R:R                        |
//| v1.03 : un setup dont TP1 rapporte moins que le risque n'est plus |
//| imprime comme actionnable, il est explicitement REJETE.           |
//+------------------------------------------------------------------+
string FormatSetup(string title, bool isBuy, double entry, double sl, double tp1, double tp2, string note)
{
   double risk = isBuy ? (entry-sl) : (sl-entry);
   if(risk <= 0)
      return(StringFormat("%s : SETUP REJETE (stop du mauvais cote de l'entree).\n", title));

   double rr1 = isBuy ? (tp1-entry)/risk : (entry-tp1)/risk;
   double rr2 = isBuy ? (tp2-entry)/risk : (entry-tp2)/risk;
   if(rr1 < InpMinRR)
      return(StringFormat("%s : SETUP REJETE -> R:R sur TP1 = %.2f, en dessous du minimum %.2f.\n"
                          "    (entree %s | SL %s | TP1 %s : le risque depasse le gain vise)\n",
             title, rr1, InpMinRR,
             DoubleToString(entry,_Digits), DoubleToString(sl,_Digits), DoubleToString(tp1,_Digits)));

   string s = StringFormat("%s : entree ~%s | SL %s | TP1 %s (R:R %.2f)",
         title, DoubleToString(entry,_Digits), DoubleToString(sl,_Digits),
         DoubleToString(tp1,_Digits), rr1);
   if(rr2 > rr1) s += StringFormat(" | TP2 measured move %s (R:R %.2f)", DoubleToString(tp2,_Digits), rr2);
   s += "\n";
   if(note != "") s += "    " + note + "\n";
   return(s);
}

//+------------------------------------------------------------------+
//| Plan de confluence D1/H4/H1 (support / resistance)               |
//+------------------------------------------------------------------+
string BuildHTFPlan(double price, double htfBias)
{
   string s = "\n========== PLAN D1/H4/H1 CONFLUENCE ==========\n";
   double rD1 = g_trHi[IDX_D1], rH4 = g_trHi[IDX_H4], rH1 = g_trHi[IDX_H1];
   double sD1 = g_trLo[IDX_D1], sH4 = g_trLo[IDX_H4], sH1 = g_trLo[IDX_H1];

   s += StringFormat("Resistances HTF : D1 %s | H4 %s | H1 %s\n",
        (rD1>0?DoubleToString(rD1,_Digits):"n/a"),(rH4>0?DoubleToString(rH4,_Digits):"n/a"),(rH1>0?DoubleToString(rH1,_Digits):"n/a"));
   s += StringFormat("Supports HTF    : D1 %s | H4 %s | H1 %s\n",
        (sD1>0?DoubleToString(sD1,_Digits):"n/a"),(sH4>0?DoubleToString(sH4,_Digits):"n/a"),(sH1>0?DoubleToString(sH1,_Digits):"n/a"));

   // v1.03 : le biais HTF est normalise par la somme des poids, le seuil
   // de 1.0 de la v1.02 portait sur une echelle allant jusqu'a ~11.
   int dir = (htfBias > 0.50) ? 1 : ((htfBias < -0.50) ? -1 : 0);
   if(dir == 0)
   {
      s += StringFormat("Biais D1/H4/H1 normalise : %+.2f -> NEUTRE : ATTENTE (pas de trade HTF net).\n", htfBias);
      return(s);
   }

   if(dir > 0)
   {
      double entry = 0; double cand[3]; cand[0]=sH1; cand[1]=sH4; cand[2]=sD1;
      for(int i=0;i<3;i++) if(cand[i]>0 && cand[i]<price && cand[i]>entry) entry = cand[i];
      if(entry == 0) entry = price;
      // Stop sous un VRAI swing D1, pas sous le plus bas des 60 derniers
      // jours : c'est ce qui donnait 300+ points de risque en v1.02.
      double ref = (g_swingLo[IDX_D1] > 0 && g_swingLo[IDX_D1] < entry) ? g_swingLo[IDX_D1] : entry - 1.0*g_atrTF[IDX_D1];
      double sl  = ref - 0.3*g_atrTF[IDX_D1];
      double tp1 = 0; double r2[3]; r2[0]=rH1; r2[1]=rH4; r2[2]=rD1;
      for(int i=0;i<3;i++) if(r2[i]>entry && (tp1==0||r2[i]<tp1)) tp1 = r2[i];
      if(tp1 == 0) tp1 = entry + 2.0*g_atrTF[IDX_D1];
      double tp2 = (rD1 > tp1) ? rD1 : tp1;
      s += StringFormat("Biais D1/H4/H1 normalise : %+.2f -> ACHAT sur support HTF\n", htfBias);
      s += FormatSetup("  ACHAT HTF", true, entry, sl, tp1, tp2,
             "Stop sous le dernier swing D1 (swing reel, pas l'extreme de fenetre).");
   }
   else
   {
      double entry = 0; double cand[3]; cand[0]=rH1; cand[1]=rH4; cand[2]=rD1;
      for(int i=0;i<3;i++) if(cand[i]>price && (entry==0||cand[i]<entry)) entry = cand[i];
      if(entry == 0) entry = price;
      double ref = (g_swingHi[IDX_D1] > entry) ? g_swingHi[IDX_D1] : entry + 1.0*g_atrTF[IDX_D1];
      double sl  = ref + 0.3*g_atrTF[IDX_D1];
      double tp1 = 0; double s2[3]; s2[0]=sH1; s2[1]=sH4; s2[2]=sD1;
      for(int i=0;i<3;i++) if(s2[i]>0 && s2[i]<entry && s2[i]>tp1) tp1 = s2[i];
      if(tp1 == 0) tp1 = entry - 2.0*g_atrTF[IDX_D1];
      double tp2 = (sD1 > 0 && sD1 < tp1) ? sD1 : tp1;
      s += StringFormat("Biais D1/H4/H1 normalise : %+.2f -> VENTE sur resistance HTF\n", htfBias);
      s += FormatSetup("  VENTE HTF", false, entry, sl, tp1, tp2,
             "Stop au-dessus du dernier swing D1 (swing reel, pas l'extreme de fenetre).");
   }
   return(s);
}

//+------------------------------------------------------------------+
//| Plan de trade Wyckoff                                            |
//| v1.03 : le range du TF le PLUS HAUT est prioritaire (D1 > H4 >   |
//| H1). La v1.02 partait de H1 tout en annoncant un plan D1/H4/H1.  |
//+------------------------------------------------------------------+
string BuildWyckoffPlan(double price, double totalBias)
{
   string s = "\n----- PLAN DE TRADE WYCKOFF (D1 > H4 > H1) -----\n";
   bool any = false;

   // ----- ACHAT : accumulation valide + spring ou SOS
   // Un range que le prix a deja quitte ne fournit pas de setup : ses bornes
   // ne sont plus des references d'entree tant que la cassure n'est pas
   // tranchee (confirmee par un SOS/SOW, ou annulee par un retour dedans).
   int buyTF = -1;
   for(int k = IDX_D1; k <= IDX_H1; k++)
      if(g_state[k] == 1 && !g_breaking[k] && g_hasSpring[k] && g_hasSpringTest[k]){ buyTF = k; break; }
   if(buyTF < 0)
      for(int k = IDX_D1; k <= IDX_H1; k++)
         if(g_state[k] == 1 && !g_breaking[k] && (g_hasSpring[k] || g_hasSOS[k])){ buyTF = k; break; }

   if(buyTF >= 0)
   {
      any = true;
      double lo = g_trLo[buyTF], hi = g_trHi[buyTF], w = hi - lo;
      double entry=0, sl=0, tp1=0, tp2=0; string note="";
      if(g_hasSOS[buyTF])
      {
         // Phase D : l'achat se fait sur le back-up / LPS au retest du creek.
         entry = hi;
         double ref = (g_swingLo[buyTF] > 0 && g_swingLo[buyTF] < entry) ? g_swingLo[buyTF] : hi - 0.35*w;
         sl    = ref - 0.3*g_atrTF[buyTF];
         tp1   = hi + 0.5*w;
         tp2   = hi + w;
         note  = "SOS imprime -> achat sur back-up (LPS) au retest du creek.";
      }
      else if(!g_hasSpringTest[buyTF])
      {
         // Un spring non teste sort encore 47 fois sur 200 sans cause reelle :
         // il ne justifie pas une entree, seulement une mise sous surveillance.
         entry = 0;
         s += StringFormat("SURVEILLANCE ACHAT (accumulation + SPRING NON TESTE) %s : spring a %s.\n"
                           "    Pas d'entree tant que le test n'est pas imprime (retour sur %s sans le casser, volume < %.0f%% du spring).\n",
                g_tfNames[buyTF], DoubleToString(g_springLo[buyTF],_Digits),
                DoubleToString(g_springLo[buyTF],_Digits), InpTestVolRatio*100.0);
      }
      else
      {
         entry = lo + 0.15*w;                       // entree au-dessus de l'ice
         sl    = (g_springLo[buyTF] > 0 ? g_springLo[buyTF] : lo) - 0.5*g_atrTF[buyTF];
         tp1   = hi;
         tp2   = hi + w;
         note  = "Spring TESTE sur volume decroissant : phase C confirmee, meilleur point d'entree Wyckoff.";
      }
      if(entry > 0)
         s += FormatSetup(StringFormat("ACHAT (accumulation%s) %s",
                   (g_hasSpringTest[buyTF] ? " + SPRING TESTE" : " + SOS"), g_tfNames[buyTF]),
                true, entry, sl, tp1, tp2, note);
   }

   // ----- VENTE : distribution valide + upthrust ou SOW
   int sellTF = -1;
   for(int k = IDX_D1; k <= IDX_H1; k++)
      if(g_state[k] == 2 && !g_breaking[k] && g_hasUT[k] && g_hasUTTest[k]){ sellTF = k; break; }
   if(sellTF < 0)
      for(int k = IDX_D1; k <= IDX_H1; k++)
         if(g_state[k] == 2 && !g_breaking[k] && (g_hasUT[k] || g_hasSOW[k])){ sellTF = k; break; }

   if(sellTF >= 0)
   {
      any = true;
      double lo = g_trLo[sellTF], hi = g_trHi[sellTF], w = hi - lo;
      double entry=0, sl=0, tp1=0, tp2=0; string note="";
      if(g_hasSOW[sellTF])
      {
         entry = lo;
         double ref = (g_swingHi[sellTF] > entry) ? g_swingHi[sellTF] : lo + 0.35*w;
         sl    = ref + 0.3*g_atrTF[sellTF];
         tp1   = lo - 0.5*w;
         tp2   = lo - w;
         note  = "SOW imprime -> vente sur retest de l'ice casse (LPSY).";
      }
      else if(!g_hasUTTest[sellTF])
      {
         s += StringFormat("SURVEILLANCE VENTE (distribution + UTAD NON TESTE) %s : upthrust a %s.\n"
                           "    Pas d'entree tant que le LPSY n'est pas imprime (retour sur %s sans le depasser, volume < %.0f%% de l'UT).\n",
                g_tfNames[sellTF], DoubleToString(g_utHi[sellTF],_Digits),
                DoubleToString(g_utHi[sellTF],_Digits), InpTestVolRatio*100.0);
      }
      else
      {
         entry = hi - 0.15*w;
         sl    = (g_utHi[sellTF] > 0 ? g_utHi[sellTF] : hi) + 0.5*g_atrTF[sellTF];
         tp1   = lo;
         tp2   = lo - w;
         note  = "UTAD TESTE sur volume decroissant : phase C confirmee.";
      }
      if(entry > 0)
         s += FormatSetup(StringFormat("VENTE (distribution%s) %s",
                   (g_hasUTTest[sellTF] ? " + UTAD TESTE" : " + SOW"), g_tfNames[sellTF]),
                false, entry, sl, tp1, tp2, note);
   }

   // ----- Tendance en cours (du TF le plus haut au plus bas)
   for(int k = IDX_D1; k <= IDX_H1; k++)
   {
      if(g_state[k] == 3)
      {
         any = true;
         s += StringFormat("MARKUP %s en cours : pas de contre-tendance ; acheter les re-accumulations (ranges valides dans la tendance)\n", g_tfNames[k]);
         break;
      }
      if(g_state[k] == 4)
      {
         any = true;
         s += StringFormat("MARKDOWN %s en cours : pas de contre-tendance ; vendre les re-distributions (ranges valides dans la tendance)\n", g_tfNames[k]);
         break;
      }
   }
   for(int k = IDX_D1; k <= IDX_H1; k++)
      if(g_breaking[k])
      {
         any = true;
         s += StringFormat("RANGE %s EN RESOLUTION (%s) : le prix a quitte les bornes (%s / %s) sans cloture de confirmation.\n",
                g_tfNames[k], (g_breakDir[k] > 0 ? "par le HAUT" : "par le BAS"),
                DoubleToString(g_trLo[k],_Digits), DoubleToString(g_trHi[k],_Digits));
         if(g_breakDir[k] > 0 && g_hasSpring[k])
            s += StringFormat("    Le range contient un SPRING a %s%s : sequence d'accumulation coherente.\n"
                              "    Declencheur = cloture au-dessus de %s avec volume (SOS). Invalidation = retour sous %s.\n",
                   DoubleToString(g_springLo[k],_Digits), (g_hasSpringTest[k] ? " TESTE" : " non teste"),
                   DoubleToString(g_trHi[k],_Digits), DoubleToString(g_springLo[k],_Digits));
         else if(g_breakDir[k] < 0 && g_hasUT[k])
            s += StringFormat("    Le range contient un UPTHRUST a %s%s : sequence de distribution coherente.\n"
                              "    Declencheur = cloture sous %s avec volume (SOW). Invalidation = retour au-dessus de %s.\n",
                   DoubleToString(g_utHi[k],_Digits), (g_hasUTTest[k] ? " TESTE" : " non teste"),
                   DoubleToString(g_trLo[k],_Digits), DoubleToString(g_utHi[k],_Digits));
         else
            s += "    Aucun setup tant que la cassure n'est pas tranchee : SOS/SOW la confirme, un retour dans le range l'annule.\n";
      }
   if(!any) s += "Aucun setup Wyckoff exploitable sur D1/H4/H1 pour le moment.\n";

   s += StringFormat("Biais Wyckoff normalise : %+.2f / 2.55 -> %s\n", totalBias,
          (totalBias > 1.00 ? "ACHAT franc" :
          (totalBias > 0.40 ? "penchant ACHAT (exiger la confirmation)" :
          (totalBias < -1.00 ? "VENTE franche" :
          (totalBias < -0.40 ? "penchant VENTE (exiger la confirmation)" : "NEUTRE : attendre")))));
   s += "Rappel : valider chaque entree par la loi effort/resultat (volume) sur le test.\n";
   return(s);
}

//+------------------------------------------------------------------+
//| Genere le rapport et l'ecrit dans le fichier TXT                 |
//+------------------------------------------------------------------+
void WriteAnalysis()
{
   double   bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double   ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double   tickGap = 0.0;
   double   price   = ReferencePrice(bid, tickGap);   // reference = les bougies
   datetime now  = TimeCurrent();

   ArrayResize(g_confLvl,0);
   ArrayResize(g_confTag,0);
   g_alerts = "";
   for(int z = 0; z < TF_COUNT; z++)
   {
      g_state[z]=5; g_isRange[z]=false; g_breaking[z]=false;
      g_breakDir[z]=0; g_springAge[z]=0; g_utAge[z]=0;
      g_trHi[z]=0; g_trLo[z]=0; g_springLo[z]=0; g_utHi[z]=0;
      g_atrTF[z]=0; g_scTF[z]=0; g_swingLo[z]=0; g_swingHi[z]=0;
      g_hasSpring[z]=false; g_hasUT[z]=false;
      g_hasSpringTest[z]=false; g_hasUTTest[z]=false;
      g_hasSOS[z]=false; g_hasSOW[z]=false;
   }

   MqlDateTime dtNow; TimeToStruct(now, dtNow);
   string dayNames[7] = {"Dimanche","Lundi","Mardi","Mercredi","Jeudi","Vendredi","Samedi"};
   if(dtNow.day_of_week == 5 && dtNow.hour >= 20)
      g_alerts += "  - Vendredi soir : liquidite reduite, tick volume moins representatif\n";
   if(dtNow.day_of_week == 6 || dtNow.day_of_week == 0)
      g_alerts += "  - Week-end : liquidite reduite, analyse volume a relativiser\n";

   string body = "";
   body += "############################################################\n";
   body += "#  ANALYSE WYCKOFF MULTI-TIMEFRAME (v1.03)\n";
   body += "#  A interpreter par Claude pour generer un signal de trading\n";
   body += "############################################################\n";
   body += StringFormat("Symbole : %s\n", _Symbol);
   body += StringFormat("Date/Heure serveur : %s (%s)\n", TimeToString(now, TIME_DATE|TIME_SECONDS), dayNames[dtNow.day_of_week]);
   body += StringFormat("Prix de reference (cloture bougie en cours) : %s\n", DoubleToString(price,_Digits));
   body += StringFormat("Tick terminal : Bid %s | Ask %s\n", DoubleToString(bid,_Digits), DoubleToString(ask,_Digits));
   if(price > 0 && MathAbs(tickGap) > price*0.001)
   {
      body += StringFormat("ATTENTION : le tick du terminal s'ecarte de %+.2f des bougies (%.2f%%).\n"
                           "L'analyse utilise les bougies ; ne pas se fier au Bid ci-dessus.\n"
                           "Diagnostic du flux :\n",
                tickGap, tickGap/price*100.0);
      body += TickDiagnostic();
   }
   body += "\nLEGENDE WYCKOFF : SC/BC=Selling/Buying Climax (volume extreme aux bornes).\n";
   body += "Spring=faux depassement du bas du range puis reintegration (piege baissier).\n";
   body += "Upthrust (UT/UTAD)=faux depassement du haut puis reintegration (piege haussier).\n";
   body += "TEST=retour sur la zone du spring/UT sur volume DECROISSANT : c'est lui qui\n";
   body += "confirme la phase C. Un spring non teste reste une hypothese.\n";
   body += "SOS/SOW=Sign of Strength/Weakness (cassure de borne avec volume).\n";
   body += "Creek=resistance du range, Ice=support du range. Measured move=largeur projetee.\n";
   body += "Phases : A=arret de la tendance, B=construction, C=test final (spring/UT),\n";
   body += "D=sortie du range (SOS/SOW), E=tendance (markup/markdown).\n";
   body += "Loi effort/resultat : volume eleve sans progression = absorption (retournement).\n";
   body += "\nMETHODE (v1.03) : un TRADING RANGE n'est retenu que s'il est VALIDE\n";
   body += "(largeur bornee en ATR, chaque borne touchee plusieurs fois de maniere\n";
   body += "DISTINCTE, et absence de tendance mesuree par le z-score). L'ice et le\n";
   body += "creek sont des bornes ROBUSTES :\n";
   body += "les bougies les plus extremes sont ecartees, sinon un spring deplacerait\n";
   body += "la borne qu'il est cense percer. Hors range valide, spring / upthrust /\n";
   body += "SOS / SOW ne sont PAS recherches : ces evenements n'existent que dans un\n";
   body += "range. La tendance n'est declaree que si le deplacement net depasse le\n";
   body += "seuil z face a la volatilite REALISEE de la meme fenetre. Sinon l'etat\n";
   body += "est INDETERMINE et le score vaut 0 : l'outil dit qu'il ne sait pas.\n";
   body += "Le score de chaque TF vient d'un arbre de phase unique (pas de cumul\n";
   body += "etat + evenement) et le total est divise par la somme des poids.\n";
   body += "Un spring ou un UTAD NON teste ne donne PAS d'entree : il apparait en\n";
   body += "SURVEILLANCE. Seul le test sur volume decroissant confirme la phase C.\n";
   body += "NOTE : volume = tick volume MT5.\n\n";

   double weighted = 0, sumW = 0;
   string biasTable = "";
   int bullCount = 0, bearCount = 0, flatCount = 0;
   string mtf = "";
   for(int k = 0; k < TF_COUNT; k++)
   {
      double sc = 0, atrv = 0;
      mtf += AnalyzeWyckoff(k, g_tfs[k], g_tfNames[k], sc, atrv);
      double w = TFWeight(g_tfs[k]);
      weighted += sc * w;
      sumW     += w;
      biasTable += StringFormat("  %-4s : score %+.2f  x poids %.2f = %+.2f\n", g_tfNames[k], sc, w, sc*w);
      if(sc > 0.10) bullCount++; else if(sc < -0.10) bearCount++; else flatCount++;
   }
   double totalBias = (sumW > 0) ? weighted/sumW : 0.0;

   string biasTxt;
   if(totalBias > 1.00)       biasTxt = "BIAIS WYCKOFF GLOBAL : HAUSSIER FRANC";
   else if(totalBias > 0.40)  biasTxt = "BIAIS WYCKOFF GLOBAL : legerement HAUSSIER";
   else if(totalBias < -1.00) biasTxt = "BIAIS WYCKOFF GLOBAL : BAISSIER FRANC";
   else if(totalBias < -0.40) biasTxt = "BIAIS WYCKOFF GLOBAL : legerement BAISSIER";
   else                       biasTxt = "BIAIS WYCKOFF GLOBAL : NEUTRE / MIXTE";

   body += "==================== SYNTHESE WYCKOFF ====================\n";
   body += StringFormat("Score normalise (echelle -2.55 .. +2.55) : %+.2f\n", totalBias);
   body += StringFormat("  (somme ponderee %+.2f / somme des poids %.2f)\n", weighted, sumW);
   body += biasTxt + "\n";
   body += StringFormat("TF alignes -> Haussiers : %d  |  Baissiers : %d  |  Neutres : %d\n", bullCount, bearCount, flatCount);
   body += "Detail du score par timeframe :\n";
   body += biasTable;

   if(g_alerts != "")
   {
      body += "\n----- ALERTES (evenements FRAIS uniquement) -----\n";
      body += g_alerts;
   }
   else
   {
      body += "\n----- ALERTES -----\n  Aucun evenement frais.\n";
   }

   if(InpAddConfluence)
   {
      body += "\n----- CONFLUENCE DES NIVEAUX (multi-TF) -----\n";
      body += BuildConfluence(price);
   }

   body += "\n----- EVENEMENTS DE RANGE (tous timeframes) -----\n";
   {
      string evLines = "";
      for(int k = 0; k < TF_COUNT; k++)
      {
         if(!g_isRange[k]) continue;
         if(g_hasSpring[k])
         {
            evLines += StringFormat("  %-4s SPRING a %s (%s)%s | range %s / %s | %s\n",
                 g_tfNames[k], DoubleToString(g_springLo[k],_Digits),
                 FormatAge(g_tfs[k], g_springAge[k]),
                 (g_hasSpringTest[k] ? " + TEST CONFIRME" : " non teste"),
                 DoubleToString(g_trLo[k],_Digits), DoubleToString(g_trHi[k],_Digits),
                 (g_breakDir[k] > 0 ? "prix DEJA au-dessus du creek : sequence d'accumulation coherente"
                 : (g_breakDir[k] < 0 ? "prix sous l'ice : spring invalide" : "prix dans le range")));
            // Les niveaux qui transforment l'hypothese en signal, ou la tuent.
            // Le plan ne couvre que D1/H4/H1 : sans cette ligne, un spring sur
            // un autre timeframe restait sans declencheur exploitable.
            evLines += StringFormat("       declencheur : cloture > %s avec volume (SOS)  |  invalidation : cloture < %s\n",
                 DoubleToString(g_trHi[k],_Digits), DoubleToString(g_springLo[k],_Digits));
            if(!g_hasSpringTest[k])
               evLines += StringFormat("       spring NON teste : un test (retour vers %s sur volume < %.0f%% du spring) le confirmerait\n",
                    DoubleToString(g_springLo[k],_Digits), InpTestVolRatio*100.0);
         }
         if(g_hasUT[k])
         {
            evLines += StringFormat("  %-4s UPTHRUST a %s (%s)%s | range %s / %s | %s\n",
                 g_tfNames[k], DoubleToString(g_utHi[k],_Digits),
                 FormatAge(g_tfs[k], g_utAge[k]),
                 (g_hasUTTest[k] ? " + TEST CONFIRME" : " non teste"),
                 DoubleToString(g_trLo[k],_Digits), DoubleToString(g_trHi[k],_Digits),
                 (g_breakDir[k] < 0 ? "prix DEJA sous l'ice : sequence de distribution coherente"
                 : (g_breakDir[k] > 0 ? "prix au-dessus du creek : upthrust invalide" : "prix dans le range")));
            evLines += StringFormat("       declencheur : cloture < %s avec volume (SOW)  |  invalidation : cloture > %s\n",
                 DoubleToString(g_trLo[k],_Digits), DoubleToString(g_utHi[k],_Digits));
            if(!g_hasUTTest[k])
               evLines += StringFormat("       UTAD NON teste : un LPSY (retour vers %s sur volume < %.0f%% de l'UT) le confirmerait\n",
                    DoubleToString(g_utHi[k],_Digits), InpTestVolRatio*100.0);
         }
         if(g_hasSOS[k]) evLines += StringFormat("  %-4s SOS confirme (cassure du creek %s avec volume)\n", g_tfNames[k], DoubleToString(g_trHi[k],_Digits));
         if(g_hasSOW[k]) evLines += StringFormat("  %-4s SOW confirme (cassure de l'ice %s avec volume)\n", g_tfNames[k], DoubleToString(g_trLo[k],_Digits));
      }
      body += (evLines != "" ? evLines : "  Aucun evenement de range detecte (aucun range valide, ou range sans evenement).\n");
   }

   if(InpAddTradePlan)
   {
      double wHtf = TFWeight(PERIOD_D1)+TFWeight(PERIOD_H4)+TFWeight(PERIOD_H1);
      double htfBias = (g_scTF[IDX_D1]*TFWeight(PERIOD_D1)
                      + g_scTF[IDX_H4]*TFWeight(PERIOD_H4)
                      + g_scTF[IDX_H1]*TFWeight(PERIOD_H1)) / wHtf;
      body += BuildHTFPlan(price, htfBias);
      body += BuildWyckoffPlan(price, totalBias);
   }
   body += "==================================================\n\n";

   body += mtf;

   body += "############################################################\n";
   body += "# FIN DU RAPPORT\n";
   body += "# Demande suggeree a Claude :\n";
   body += "# \"Analyse ce rapport Wyckoff multi-timeframe et donne-moi\n";
   body += "#  un signal (ACHAT / VENTE / ATTENTE). Tiens compte du\n";
   body += "#  contexte (accumulation/distribution/markup/markdown),\n";
   body += "#  de la phase estimee, de la validation du range, des\n";
   body += "#  evenements FRAIS (climax, spring teste, upthrust, SOS/SOW),\n";
   body += "#  de la loi effort/resultat et de la dominance du volume.\n";
   body += "#  Ignore les setups marques REJETE. Donne une entree, un stop\n";
   body += "#  derriere le spring/upthrust et des objectifs (borne opposee\n";
   body += "#  puis measured move) avec le ratio R:R.\"\n";
   body += "############################################################\n";

   // ----- Ecriture atomique -----
   // v1.02 ouvrait le fichier final en FILE_WRITE (troncature immediate) :
   // une lecture concurrente pouvait tomber sur un fichier vide ou coupe.
   int flags = FILE_WRITE|FILE_TXT|FILE_ANSI;
   if(InpUseCommonFolder) flags |= FILE_COMMON;
   string tmpName = InpFileName + ".tmp";
   int fh = FileOpen(tmpName, flags);
   if(fh == INVALID_HANDLE)
   {
      Print("Erreur ouverture fichier : ", GetLastError());
      return;
   }
   FileWriteString(fh, body);
   FileClose(fh);

   int moveFlags = FILE_REWRITE;
   if(InpUseCommonFolder) moveFlags |= FILE_COMMON;
   if(!FileMove(tmpName, (InpUseCommonFolder ? FILE_COMMON : 0), InpFileName, moveFlags))
      Print("Erreur renommage fichier : ", GetLastError());

   g_lastWrite = TimeCurrent();

   if(InpShowComment)
      Comment(StringFormat("Wyckoff Exporter v1.03\nSymbole : %s\n%s\nScore normalise : %+.2f  (H:%d B:%d N:%d)\nFichier : %s\nDerniere maj : %s",
              _Symbol, biasTxt, totalBias, bullCount, bearCount, flatCount,
              InpFileName, TimeToString(now, TIME_SECONDS)));
}
//+------------------------------------------------------------------+
