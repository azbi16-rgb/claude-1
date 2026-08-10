/**
 * Outils de donnees de marche. Aucun ne modifie quoi que ce soit et aucun
 * n'exige de jeton API : ils fonctionnent avec le seul app_id.
 */

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { z } from "zod";
import { CANDLE_GRANULARITIES } from "../constants.js";
import type { DerivClient } from "../deriv-client.js";
import { compact, guard, ok, paginate, toIso } from "../format.js";

const READ_ONLY = {
  readOnlyHint: true,
  destructiveHint: false,
  idempotentHint: true,
  openWorldHint: true,
} as const;

const limitSchema = (max: number, byDefault: number) =>
  z.number().int().min(1).max(max).default(byDefault).describe(`Nombre maximal de resultats (1-${max})`);

const offsetSchema = z.number().int().min(0).default(0).describe("Nombre de resultats a sauter, pour la pagination");

interface ActiveSymbol {
  symbol: string;
  display_name: string;
  market: string;
  market_display_name: string;
  submarket: string;
  submarket_display_name: string;
  exchange_is_open: number;
  is_trading_suspended: number;
  pip: number;
  symbol_type: string;
}

export function registerMarketTools(server: McpServer, client: DerivClient): void {
  server.registerTool(
    "deriv_ping",
    {
      title: "Deriv - etat de la connexion",
      description: `Verifie que le serveur MCP joint bien l'API Deriv et renvoie l'heure serveur.

A utiliser en premier pour diagnostiquer un probleme : jeton absent, app_id refuse, reseau bloque.

Arguments : aucun.

Retourne :
{
  "endpoint": string,          // URL WebSocket utilisee
  "app_id": string,            // app_id actif
  "authenticated": boolean,    // un jeton API est configure
  "trading_enabled": boolean,  // les outils d'ordre sont exposes
  "server_time": number,       // heure Deriv, epoch en secondes
  "server_time_iso": string,   // meme heure en ISO 8601 UTC
  "latency_ms": number         // aller-retour mesure
}`,
      inputSchema: {},
      annotations: READ_ONLY,
    },
    guard(async () => {
      const started = Date.now();
      const response = await client.send({ time: 1 });
      return ok({
        endpoint: client.endpoint,
        app_id: client.appId,
        authenticated: client.hasToken,
        trading_enabled: process.env.DERIV_ENABLE_TRADING === "1" || process.env.DERIV_ENABLE_TRADING === "true",
        server_time: response.time,
        server_time_iso: toIso(response.time),
        latency_ms: Date.now() - started,
      });
    }),
  );

  server.registerTool(
    "deriv_active_symbols",
    {
      title: "Deriv - symboles negociables",
      description: `Liste les symboles disponibles sur Deriv, avec leur marche et leur etat d'ouverture.

Point de depart oblige : c'est ici qu'on trouve le code exact d'un actif avant tout autre appel (R_75 pour Volatility 75, frxXAUUSD pour l'or, BOOM1000, CRASH500...).

Arguments :
  - market (string, optionnel) : filtre exact sur le marche, par exemple "synthetic_index", "forex", "indices", "cryptocurrency"
  - submarket (string, optionnel) : filtre exact sur le sous-marche, par exemple "random_index", "major_pairs"
  - search (string, optionnel) : filtre libre sur le code ou le nom affiche, insensible a la casse
  - only_open (boolean, defaut false) : ne garder que les marches ouverts a l'instant
  - detail ("brief" | "full", defaut "brief") : niveau de detail renvoye par Deriv
  - limit (number, defaut 50, max 500) et offset (number, defaut 0) : pagination

Retourne :
{
  "markets": string[],      // marches presents dans le resultat complet
  "total": number, "count": number, "offset": number,
  "has_more": boolean, "next_offset": number,
  "items": [ { "symbol": string, "display_name": string, "market": string,
               "submarket": string, "exchange_is_open": 0|1,
               "is_trading_suspended": 0|1, "pip": number } ]
}

Exemples : "quels indices synthetiques sont ouverts" -> market="synthetic_index", only_open=true ;
"le code de l'or" -> search="XAU".`,
      inputSchema: {
        market: z.string().optional().describe("Marche exact, par exemple synthetic_index ou forex"),
        submarket: z.string().optional().describe("Sous-marche exact, par exemple random_index"),
        search: z.string().optional().describe("Filtre libre sur le code ou le nom affiche"),
        only_open: z.boolean().default(false).describe("Ne garder que les marches ouverts"),
        detail: z.enum(["brief", "full"]).default("brief").describe("Niveau de detail Deriv"),
        limit: limitSchema(500, 50),
        offset: offsetSchema,
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const response = await client.send({ active_symbols: args.detail, product_type: "basic" });
      const all = (response.active_symbols as ActiveSymbol[] | undefined) ?? [];
      const needle = args.search?.toLowerCase();

      const filtered = all.filter((entry) => {
        if (args.market && entry.market?.toLowerCase() !== args.market.toLowerCase()) return false;
        if (args.submarket && entry.submarket?.toLowerCase() !== args.submarket.toLowerCase()) return false;
        if (args.only_open && entry.exchange_is_open !== 1) return false;
        if (!needle) return true;
        return (
          entry.symbol?.toLowerCase().includes(needle) ||
          entry.display_name?.toLowerCase().includes(needle)
        );
      });

      const page = paginate(filtered, args.limit, args.offset);
      return ok({
        markets: [...new Set(filtered.map((entry) => entry.market))].sort(),
        ...page,
      });
    }),
  );

  server.registerTool(
    "deriv_ticks_history",
    {
      title: "Deriv - historique des prix",
      description: `Recupere l'historique d'un symbole, en bougies OHLC ou en ticks bruts.

C'est la source des donnees d'analyse : structure, ATR, moyennes, zones. Les bougies sont classees de la plus ancienne a la plus recente.

Arguments :
  - symbol (string, requis) : code exact du symbole, obtenu via deriv_active_symbols
  - style ("candles" | "ticks", defaut "candles")
  - granularity (number, defaut 3600) : taille de bougie en secondes, parmi 60, 120, 180, 300, 600, 900, 1800, 3600, 7200, 14400, 28800, 86400. Ignore en style "ticks"
  - count (number, defaut 100, max 5000) : nombre de bougies ou de ticks
  - start (number, optionnel) : epoch de debut en secondes
  - end (number, optionnel) : epoch de fin en secondes ; par defaut la derniere valeur connue

Retourne, en style "candles" :
{ "symbol": string, "style": "candles", "granularity": number, "count": number,
  "candles": [ { "epoch": number, "time": string, "open": number, "high": number,
                 "low": number, "close": number } ] }

Retourne, en style "ticks" :
{ "symbol": string, "style": "ticks", "count": number,
  "ticks": [ { "epoch": number, "time": string, "quote": number } ] }

Exemples : 200 bougies H1 sur le V75 -> symbol="R_75", granularity=3600, count=200 ;
60 bougies journalieres sur l'or -> symbol="frxXAUUSD", granularity=86400, count=60.

Erreurs : "InvalidSymbol" si le code n'existe pas, "MarketIsClosed" hors seance pour un actif non synthetique.`,
      inputSchema: {
        symbol: z.string().min(1).describe("Code du symbole, par exemple R_75 ou frxXAUUSD"),
        style: z.enum(["candles", "ticks"]).default("candles").describe("Bougies OHLC ou ticks bruts"),
        granularity: z
          .number()
          .int()
          .refine((value) => (CANDLE_GRANULARITIES as readonly number[]).includes(value), {
            message: `Granularite acceptee : ${CANDLE_GRANULARITIES.join(", ")}`,
          })
          .default(3600)
          .describe("Taille de bougie en secondes"),
        count: z.number().int().min(1).max(5000).default(100).describe("Nombre de bougies ou de ticks"),
        start: z.number().int().positive().optional().describe("Epoch de debut, en secondes"),
        end: z.number().int().positive().optional().describe("Epoch de fin, en secondes"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const response = await client.send(
        compact({
          ticks_history: args.symbol,
          style: args.style,
          granularity: args.style === "candles" ? args.granularity : undefined,
          count: args.count,
          start: args.start,
          end: args.end ?? "latest",
          adjust_start_time: 1,
        }),
      );

      if (args.style === "candles") {
        const raw = (response.candles as Array<Record<string, number>> | undefined) ?? [];
        const candles = raw.map((candle) => ({
          epoch: candle.epoch,
          time: toIso(candle.epoch),
          open: candle.open,
          high: candle.high,
          low: candle.low,
          close: candle.close,
        }));
        return ok({
          symbol: args.symbol,
          style: "candles",
          granularity: args.granularity,
          count: candles.length,
          candles,
        });
      }

      const history = (response.history as { prices?: number[]; times?: number[] } | undefined) ?? {};
      const prices = history.prices ?? [];
      const times = history.times ?? [];
      const ticks = prices.map((quote, index) => ({
        epoch: times[index],
        time: toIso(times[index]),
        quote,
      }));
      return ok({ symbol: args.symbol, style: "ticks", count: ticks.length, ticks });
    }),
  );

  server.registerTool(
    "deriv_latest_tick",
    {
      title: "Deriv - prix courant",
      description: `Donne le dernier prix connu d'un symbole, avec bid, ask et spread.

Seule source du spread : l'historique (deriv_ticks_history) ne renvoie que des prix moyens. A utiliser pour tout ce qui touche au cout d'entree ou au placement d'un stop.

Arguments :
  - symbol (string, requis) : code exact du symbole

Retourne :
{ "symbol": string, "epoch": number, "time": string, "quote": number,
  "bid": number, "ask": number, "spread": number, "spread_pips": number,
  "pip_size": number }

Exemple : "ou en est le V75" -> symbol="R_75".

Erreurs : "MarketIsClosed" si le marche est ferme ; les indices synthetiques cotent en continu.`,
      inputSchema: {
        symbol: z.string().min(1).describe("Code du symbole, par exemple R_75 ou frxXAUUSD"),
      },
      annotations: { ...READ_ONLY, idempotentHint: false },
    },
    guard(async (args) => {
      const response = await client.subscribeOnce({ ticks: args.symbol });
      const tick = (response.tick as Record<string, number> | undefined) ?? {};
      const bid = tick.bid;
      const ask = tick.ask;
      const pipSize = tick.pip_size;
      const spread = typeof bid === "number" && typeof ask === "number" ? ask - bid : undefined;
      return ok(
        compact({
          symbol: args.symbol,
          epoch: tick.epoch,
          time: toIso(tick.epoch),
          quote: tick.quote,
          bid,
          ask,
          spread: spread === undefined ? undefined : Number(spread.toFixed(10)),
          spread_pips:
            spread === undefined || !pipSize ? undefined : Number((spread / 10 ** -pipSize).toFixed(2)),
          pip_size: pipSize,
        }),
      );
    }),
  );

  server.registerTool(
    "deriv_contracts_for",
    {
      title: "Deriv - contrats disponibles",
      description: `Liste les types de contrat proposes sur un symbole, avec leurs durees et barrieres admises.

A consulter avant deriv_proposal ou deriv_buy_contract : c'est ce qui evite les erreurs "ContractValidationError" sur une duree ou un type refuse.

Arguments :
  - symbol (string, requis) : code exact du symbole
  - currency (string, defaut "USD") : devise de cotation
  - product_type ("basic", defaut "basic")

Retourne :
{ "symbol": string, "currency": string, "open": number, "close": number,
  "spot": number,
  "available": [ { "contract_type": string, "contract_category_display": string,
                   "min_contract_duration": string, "max_contract_duration": string,
                   "barriers": number, "barrier_category": string } ] }`,
      inputSchema: {
        symbol: z.string().min(1).describe("Code du symbole"),
        currency: z.string().default("USD").describe("Devise de cotation"),
        product_type: z.enum(["basic"]).default("basic").describe("Famille de produits"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const response = await client.send({
        contracts_for: args.symbol,
        currency: args.currency,
        product_type: args.product_type,
      });
      const payload = (response.contracts_for as Record<string, unknown> | undefined) ?? {};
      return ok({ symbol: args.symbol, currency: args.currency, ...payload });
    }),
  );

  server.registerTool(
    "deriv_trading_times",
    {
      title: "Deriv - horaires de cotation",
      description: `Donne les horaires d'ouverture des marches pour une date donnee.

Arguments :
  - date (string, optionnel) : date au format AAAA-MM-JJ ; par defaut aujourd'hui en UTC
  - market (string, optionnel) : filtre libre sur le nom du marche, insensible a la casse

Retourne :
{ "date": string,
  "markets": [ { "name": string,
                 "submarkets": [ { "name": string,
                                   "symbols": [ { "symbol": string, "display_name": string,
                                                  "times": object, "events": object[] } ] } ] } ] }`,
      inputSchema: {
        date: z
          .string()
          .regex(/^\d{4}-\d{2}-\d{2}$/, "Format attendu : AAAA-MM-JJ")
          .optional()
          .describe("Date au format AAAA-MM-JJ"),
        market: z.string().optional().describe("Filtre libre sur le nom du marche"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const date = args.date ?? new Date().toISOString().slice(0, 10);
      const response = await client.send({ trading_times: date });
      const payload = (response.trading_times as { markets?: Array<{ name: string }> } | undefined) ?? {};
      const markets = payload.markets ?? [];
      const needle = args.market?.toLowerCase();
      return ok({
        date,
        markets: needle ? markets.filter((entry) => entry.name?.toLowerCase().includes(needle)) : markets,
      });
    }),
  );

  server.registerTool(
    "deriv_asset_index",
    {
      title: "Deriv - index des actifs",
      description: `Croise chaque symbole avec les types de contrat et les durees minimales et maximales disponibles.

Vue d'ensemble complementaire de deriv_contracts_for, qui, lui, ne couvre qu'un symbole.

Arguments :
  - search (string, optionnel) : filtre libre sur le code ou le nom affiche
  - landing_company (string, optionnel) : entite Deriv, par exemple "svg"
  - limit (number, defaut 25, max 200) et offset (number, defaut 0) : pagination

Retourne :
{ "total": number, "count": number, "offset": number, "has_more": boolean, "next_offset": number,
  "items": [ { "symbol": string, "display_name": string,
               "contracts": [ { "contract_type": string, "display_name": string,
                                "min_duration": string, "max_duration": string } ] } ] }`,
      inputSchema: {
        search: z.string().optional().describe("Filtre libre sur le code ou le nom affiche"),
        landing_company: z.string().optional().describe("Entite Deriv, par exemple svg"),
        limit: limitSchema(200, 25),
        offset: offsetSchema,
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const response = await client.send(
        compact({ asset_index: 1, landing_company: args.landing_company }),
      );
      // Deriv renvoie des tableaux positionnels : [symbole, nom, [[type, nom, min, max], ...]].
      const raw = (response.asset_index as Array<[string, string, Array<[string, string, string, string]>]>) ?? [];
      const needle = args.search?.toLowerCase();
      const items = raw
        .filter(([symbol, displayName]) =>
          needle
            ? symbol?.toLowerCase().includes(needle) || displayName?.toLowerCase().includes(needle)
            : true,
        )
        .map(([symbol, displayName, contracts]) => ({
          symbol,
          display_name: displayName,
          contracts: (contracts ?? []).map(([contractType, name, minDuration, maxDuration]) => ({
            contract_type: contractType,
            display_name: name,
            min_duration: minDuration,
            max_duration: maxDuration,
          })),
        }));
      return ok({ ...paginate(items, args.limit, args.offset) });
    }),
  );

  server.registerTool(
    "deriv_exchange_rates",
    {
      title: "Deriv - taux de change",
      description: `Donne les taux de change Deriv depuis une devise de base.

Arguments :
  - base_currency (string, defaut "USD") : devise de base, par exemple USD, EUR, BTC
  - target_currency (string, optionnel) : limite le resultat a une seule devise cible

Retourne : { "base_currency": string, "date": number, "rates": { "<devise>": number } }`,
      inputSchema: {
        base_currency: z.string().min(2).max(10).default("USD").describe("Devise de base"),
        target_currency: z.string().min(2).max(10).optional().describe("Devise cible unique"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      const response = await client.send(
        compact({
          exchange_rates: 1,
          base_currency: args.base_currency,
          target_currency: args.target_currency,
        }),
      );
      return ok((response.exchange_rates as Record<string, unknown> | undefined) ?? {});
    }),
  );

  server.registerTool(
    "deriv_website_status",
    {
      title: "Deriv - statut de la plateforme",
      description: `Etat de la plateforme Deriv : messages de maintenance, devises supportees, pays d'appel.

Arguments : aucun.

Retourne : { "site_status": string, "message": string, "currencies_config": object, "api_call_limits": object }`,
      inputSchema: {},
      annotations: READ_ONLY,
    },
    guard(async () => {
      const response = await client.send({ website_status: 1 });
      return ok((response.website_status as Record<string, unknown> | undefined) ?? {});
    }),
  );

  server.registerTool(
    "deriv_proposal",
    {
      title: "Deriv - cotation d'un contrat",
      description: `Cote un contrat sans le passer : prix demande, gain potentiel, spot de reference.

Aucun ordre n'est envoye. C'est l'outil a utiliser pour chiffrer un scenario avant decision. Le champ "id" renvoye peut ensuite servir a deriv_buy_contract, si le trading est active.

Arguments :
  - symbol (string, requis), contract_type (string, requis, par exemple "CALL", "PUT", "MULTUP", "MULTDOWN")
  - amount (number, requis) : mise ou gain vise, selon basis
  - basis ("stake" | "payout", defaut "stake")
  - currency (string, defaut "USD")
  - duration (number, optionnel) et duration_unit ("t"|"s"|"m"|"h"|"d", defaut "m")
  - date_expiry (number, optionnel) : epoch d'expiration, alternative a duration
  - barrier (string, optionnel), barrier2 (string, optionnel)
  - multiplier (number, optionnel) : pour les contrats a multiplicateur

Retourne :
{ "id": string, "ask_price": number, "display_value": string, "payout": number,
  "spot": number, "spot_time": number, "date_start": number, "longcode": string }

Erreurs : "ContractValidationError" si la duree ou le type ne convient pas ; verifier avec deriv_contracts_for.`,
      inputSchema: {
        symbol: z.string().min(1).describe("Code du symbole"),
        contract_type: z.string().min(1).describe("Type de contrat, par exemple CALL ou PUT"),
        amount: z.number().positive().describe("Mise ou gain vise, selon basis"),
        basis: z.enum(["stake", "payout"]).default("stake").describe("Sens du montant"),
        currency: z.string().default("USD").describe("Devise du contrat"),
        duration: z.number().int().positive().optional().describe("Duree du contrat"),
        duration_unit: z.enum(["t", "s", "m", "h", "d"]).default("m").describe("Unite de duree"),
        date_expiry: z.number().int().positive().optional().describe("Epoch d'expiration"),
        barrier: z.string().optional().describe("Barriere principale"),
        barrier2: z.string().optional().describe("Barriere secondaire"),
        multiplier: z.number().positive().optional().describe("Multiplicateur"),
      },
      annotations: { ...READ_ONLY, idempotentHint: false },
    },
    guard(async (args) => {
      const response = await client.send(
        compact({
          proposal: 1,
          symbol: args.symbol,
          contract_type: args.contract_type,
          amount: args.amount,
          basis: args.basis,
          currency: args.currency,
          duration: args.date_expiry ? undefined : args.duration,
          duration_unit: args.date_expiry ? undefined : args.duration_unit,
          date_expiry: args.date_expiry,
          barrier: args.barrier,
          barrier2: args.barrier2,
          multiplier: args.multiplier,
        }),
      );
      return ok((response.proposal as Record<string, unknown> | undefined) ?? {});
    }),
  );
}
