/**
 * Outils d'execution. Ils engagent de l'argent reel : ils ne sont enregistres
 * que si DERIV_ENABLE_TRADING vaut "1" ou "true". Sans cette variable, le
 * serveur reste strictement en lecture, ce qui est le comportement par defaut.
 */

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { z } from "zod";
import type { DerivClient } from "../deriv-client.js";
import { compact, guard, ok } from "../format.js";

const WRITES = {
  readOnlyHint: false,
  destructiveHint: true,
  idempotentHint: false,
  openWorldHint: true,
} as const;

/** Vrai si l'operateur a explicitement autorise le passage d'ordres. */
export function isTradingEnabled(): boolean {
  const flag = process.env.DERIV_ENABLE_TRADING;
  return flag === "1" || flag === "true";
}

export function registerTradingTools(server: McpServer, client: DerivClient): void {
  server.registerTool(
    "deriv_buy_contract",
    {
      title: "Deriv - acheter un contrat",
      description: `Achete un contrat. ENGAGE DE L'ARGENT REEL si le jeton pointe un compte reel.

Verifier le compte avec deriv_account_info avant tout achat : "is_virtual": 1 signale un compte demo. Chiffrer d'abord le contrat avec deriv_proposal.

Deux usages possibles :
  - reprendre une cotation : proposal_id issu de deriv_proposal, plus price ;
  - decrire le contrat directement : parameters, plus price.

Arguments :
  - price (number, requis) : prix maximal accepte, en devise du compte. Sert de garde-fou : au-dela, Deriv refuse l'ordre
  - proposal_id (string, optionnel) : identifiant renvoye par deriv_proposal
  - parameters (object, optionnel) : description du contrat, memes champs que deriv_proposal (symbol, contract_type, amount, basis, currency, duration, duration_unit, barrier...)

Fournir soit proposal_id, soit parameters.

Retourne :
{ "contract_id": number, "transaction_id": number, "buy_price": number,
  "balance_after": number, "payout": number, "purchase_time": number,
  "start_time": number, "longcode": string, "shortcode": string }

Erreurs : "PermissionDenied" si le jeton n'a pas la portee "trade" ; "ContractValidationError" si le contrat n'est plus cotable au prix demande.`,
      inputSchema: {
        price: z.number().positive().describe("Prix maximal accepte, garde-fou contre le glissement"),
        proposal_id: z.string().optional().describe("Identifiant de cotation issu de deriv_proposal"),
        parameters: z
          .record(z.unknown())
          .optional()
          .describe("Description directe du contrat, memes champs que deriv_proposal"),
      },
      annotations: WRITES,
    },
    guard(async (args) => {
      if (!args.proposal_id && !args.parameters) {
        throw new Error(
          "Fournir proposal_id (issu de deriv_proposal) ou parameters (description du contrat).",
        );
      }
      await client.authorize();
      const response = await client.send(
        compact({
          buy: args.proposal_id ?? 1,
          price: args.price,
          parameters: args.proposal_id ? undefined : args.parameters,
        }),
      );
      return ok((response.buy as Record<string, unknown> | undefined) ?? {});
    }),
  );

  server.registerTool(
    "deriv_sell_contract",
    {
      title: "Deriv - vendre un contrat",
      description: `Revend un contrat ouvert avant son echeance, si le contrat le permet.

Verifier la valeur de rachat avec deriv_contract_details avant de vendre : le champ "bid_price" donne le prix propose a l'instant.

Arguments :
  - contract_id (number, requis) : identifiant du contrat, via deriv_portfolio
  - price (number, defaut 0) : prix minimal accepte ; 0 signifie "au prix du marche"

Retourne :
{ "contract_id": number, "transaction_id": number, "sold_for": number,
  "balance_after": number, "reference_id": number }

Erreurs : "PermissionDenied" si le jeton n'a pas la portee "trade" ; le contrat peut aussi ne pas etre revendable.`,
      inputSchema: {
        contract_id: z.number().int().positive().describe("Identifiant du contrat a vendre"),
        price: z.number().min(0).default(0).describe("Prix minimal accepte ; 0 pour le prix du marche"),
      },
      annotations: WRITES,
    },
    guard(async (args) => {
      await client.authorize();
      const response = await client.send({ sell: args.contract_id, price: args.price });
      return ok((response.sell as Record<string, unknown> | undefined) ?? {});
    }),
  );
}
