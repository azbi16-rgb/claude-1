/**
 * Outils de compte. Tous exigent DERIV_API_TOKEN et restent en lecture seule :
 * ils consultent le solde, les positions et l'historique, sans jamais agir.
 */

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { z } from "zod";
import type { DerivClient } from "../deriv-client.js";
import { compact, guard, ok, paginate, toIso } from "../format.js";

const READ_ONLY = {
  readOnlyHint: true,
  destructiveHint: false,
  idempotentHint: true,
  openWorldHint: true,
} as const;

const dateSchema = (label: string) =>
  z
    .union([z.number().int().positive(), z.string().regex(/^\d{4}-\d{2}-\d{2}$/)])
    .optional()
    .describe(`${label} : epoch en secondes, ou date AAAA-MM-JJ`);

interface Contract {
  contract_id?: number;
  contract_type?: string;
  symbol?: string;
  longcode?: string;
  buy_price?: number;
  payout?: number;
  purchase_time?: number;
  date_start?: number;
  expiry_time?: number;
  currency?: string;
}

export function registerAccountTools(server: McpServer, client: DerivClient): void {
  server.registerTool(
    "deriv_account_info",
    {
      title: "Deriv - informations du compte",
      description: `Identifie le compte associe au jeton API : identifiant, devise, reel ou demo, portees du jeton.

A appeler avant toute operation sensible, pour verifier qu'on travaille bien sur le compte attendu. Le champ "is_virtual" vaut 1 sur un compte demo.

Arguments : aucun.

Retourne :
{ "loginid": string, "currency": string, "is_virtual": 0|1, "balance": number,
  "email": string, "country": string, "landing_company_name": string,
  "scopes": string[], "account_list": [ { "loginid": string, "currency": string, "is_virtual": 0|1 } ] }

Erreurs : "MissingToken" si DERIV_API_TOKEN n'est pas defini, "InvalidToken" si le jeton est revoque.`,
      inputSchema: {},
      annotations: READ_ONLY,
    },
    guard(async () => {
      const response = await client.authorize();
      const account = (response.authorize as Record<string, unknown> | undefined) ?? {};
      const accountList = (account.account_list as Array<Record<string, unknown>> | undefined) ?? [];
      return ok({
        loginid: account.loginid,
        currency: account.currency,
        is_virtual: account.is_virtual,
        balance: account.balance,
        email: account.email,
        country: account.country,
        landing_company_name: account.landing_company_name,
        scopes: account.scopes,
        account_list: accountList.map((entry) => ({
          loginid: entry.loginid,
          currency: entry.currency,
          is_virtual: entry.is_virtual,
          account_type: entry.account_type,
        })),
      });
    }),
  );

  server.registerTool(
    "deriv_balance",
    {
      title: "Deriv - solde",
      description: `Renvoie le solde du compte courant, ou de tous les comptes rattaches au jeton.

Arguments :
  - account ("current" | "all", defaut "current")

Retourne : { "loginid": string, "currency": string, "balance": number, "total": object }`,
      inputSchema: {
        account: z.enum(["current", "all"]).default("current").describe("Compte courant ou tous les comptes"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send({ balance: 1, account: args.account });
      return ok((response.balance as Record<string, unknown> | undefined) ?? {});
    }),
  );

  server.registerTool(
    "deriv_portfolio",
    {
      title: "Deriv - positions ouvertes",
      description: `Liste les contrats en cours sur le compte.

Arguments :
  - symbol (string, optionnel) : ne garder que les contrats sur ce symbole
  - contract_type (string, optionnel) : filtre exact sur le type de contrat
  - limit (number, defaut 50, max 200) et offset (number, defaut 0) : pagination

Retourne :
{ "total": number, "count": number, "offset": number, "has_more": boolean, "next_offset": number,
  "items": [ { "contract_id": number, "contract_type": string, "symbol": string,
               "buy_price": number, "payout": number, "currency": string,
               "purchase_time": number, "purchase_time_iso": string,
               "expiry_time": number, "expiry_time_iso": string, "longcode": string } ] }

Pour le detail d'un contrat, dont sa valeur actuelle, enchainer sur deriv_contract_details.`,
      inputSchema: {
        symbol: z.string().optional().describe("Filtre sur le symbole"),
        contract_type: z.string().optional().describe("Filtre sur le type de contrat"),
        limit: z.number().int().min(1).max(200).default(50).describe("Nombre maximal de resultats"),
        offset: z.number().int().min(0).default(0).describe("Nombre de resultats a sauter"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send({ portfolio: 1 });
      const contracts = ((response.portfolio as { contracts?: Contract[] } | undefined)?.contracts ?? [])
        .filter((contract) => (args.symbol ? contract.symbol === args.symbol : true))
        .filter((contract) => (args.contract_type ? contract.contract_type === args.contract_type : true))
        .map((contract) => ({
          ...contract,
          purchase_time_iso: toIso(contract.purchase_time),
          expiry_time_iso: toIso(contract.expiry_time),
        }));
      return ok({ ...paginate(contracts, args.limit, args.offset) });
    }),
  );

  server.registerTool(
    "deriv_contract_details",
    {
      title: "Deriv - detail d'un contrat",
      description: `Detaille un contrat ouvert ou clos : valeur actuelle, profit courant, barrieres, spot d'entree.

Arguments :
  - contract_id (number, requis) : identifiant obtenu via deriv_portfolio ou deriv_profit_table

Retourne :
{ "contract_id": number, "status": string, "symbol": string, "contract_type": string,
  "buy_price": number, "bid_price": number, "profit": number, "profit_percentage": number,
  "entry_spot": number, "current_spot": number, "barrier": string,
  "date_start": number, "expiry_time": number, "is_expired": 0|1, "is_sold": 0|1,
  "longcode": string }`,
      inputSchema: {
        contract_id: z.number().int().positive().describe("Identifiant du contrat"),
      },
      annotations: { ...READ_ONLY, idempotentHint: false },
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send({
        proposal_open_contract: 1,
        contract_id: args.contract_id,
      });
      const contract = (response.proposal_open_contract as Record<string, unknown> | undefined) ?? {};
      return ok({
        ...contract,
        date_start_iso: toIso(contract.date_start),
        expiry_time_iso: toIso(contract.expiry_time),
      });
    }),
  );

  server.registerTool(
    "deriv_profit_table",
    {
      title: "Deriv - historique des trades",
      description: `Historique des contrats clos, avec prix d'achat, prix de vente et resultat.

Base de tout debriefing : taux de reussite, gain moyen, serie de pertes.

Arguments :
  - limit (number, defaut 50, max 500) et offset (number, defaut 0) : pagination cote Deriv
  - date_from et date_to (optionnels) : epoch en secondes ou date AAAA-MM-JJ
  - sort ("ASC" | "DESC", defaut "DESC") : tri par date d'achat
  - contract_type (string[], optionnel) : filtre sur les types de contrat

Retourne :
{ "count": number, "offset": number,
  "transactions": [ { "contract_id": number, "transaction_id": number, "symbol": string,
                      "contract_type": string, "buy_price": number, "sell_price": number,
                      "profit": number, "purchase_time": number, "purchase_time_iso": string,
                      "sell_time": number, "sell_time_iso": string, "longcode": string } ] }`,
      inputSchema: {
        limit: z.number().int().min(1).max(500).default(50).describe("Nombre maximal de resultats"),
        offset: z.number().int().min(0).default(0).describe("Nombre de resultats a sauter"),
        date_from: dateSchema("Debut de periode"),
        date_to: dateSchema("Fin de periode"),
        sort: z.enum(["ASC", "DESC"]).default("DESC").describe("Tri par date d'achat"),
        contract_type: z.array(z.string()).optional().describe("Filtre sur les types de contrat"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send(
        compact({
          profit_table: 1,
          description: 1,
          limit: args.limit,
          offset: args.offset,
          sort: args.sort,
          date_from: args.date_from,
          date_to: args.date_to,
          contract_type: args.contract_type,
        }),
      );
      const table = (response.profit_table as { transactions?: Array<Record<string, unknown>> } | undefined) ?? {};
      const transactions = (table.transactions ?? []).map((row) => ({
        ...row,
        purchase_time_iso: toIso(row.purchase_time),
        sell_time_iso: toIso(row.sell_time),
      }));
      return ok({ count: transactions.length, offset: args.offset, transactions });
    }),
  );

  server.registerTool(
    "deriv_statement",
    {
      title: "Deriv - releve de compte",
      description: `Releve des mouvements du compte : achats, ventes, depots, retraits, ajustements.

Plus large que deriv_profit_table, qui ne couvre que les contrats.

Arguments :
  - limit (number, defaut 50, max 500) et offset (number, defaut 0) : pagination cote Deriv
  - action_type ("buy" | "sell" | "deposit" | "withdrawal" | "escrow" | "adjustment" | "virtual_credit" | "transfer", optionnel)
  - date_from et date_to (optionnels) : epoch en secondes ou date AAAA-MM-JJ

Retourne :
{ "count": number, "offset": number,
  "transactions": [ { "transaction_id": number, "action_type": string, "amount": number,
                      "balance_after": number, "contract_id": number,
                      "transaction_time": number, "transaction_time_iso": string,
                      "longcode": string } ] }`,
      inputSchema: {
        limit: z.number().int().min(1).max(500).default(50).describe("Nombre maximal de resultats"),
        offset: z.number().int().min(0).default(0).describe("Nombre de resultats a sauter"),
        action_type: z
          .enum([
            "buy",
            "sell",
            "deposit",
            "withdrawal",
            "escrow",
            "adjustment",
            "virtual_credit",
            "transfer",
          ])
          .optional()
          .describe("Filtre sur le type de mouvement"),
        date_from: dateSchema("Debut de periode"),
        date_to: dateSchema("Fin de periode"),
      },
      annotations: READ_ONLY,
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send(
        compact({
          statement: 1,
          description: 1,
          limit: args.limit,
          offset: args.offset,
          action_type: args.action_type,
          date_from: args.date_from,
          date_to: args.date_to,
        }),
      );
      const statement = (response.statement as { transactions?: Array<Record<string, unknown>> } | undefined) ?? {};
      const transactions = (statement.transactions ?? []).map((row) => ({
        ...row,
        transaction_time_iso: toIso(row.transaction_time),
      }));
      return ok({ count: transactions.length, offset: args.offset, transactions });
    }),
  );
}
