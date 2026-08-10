/**
 * Mise en forme des reponses d'outil et traduction des erreurs Deriv.
 *
 * Tous les outils renvoient du JSON : c'est le format que consomment les
 * skills d'analyse, et il evite d'avoir deux rendus a maintenir. Le meme objet
 * part en `structuredContent` pour les clients MCP qui savent l'exploiter.
 */

import { CHARACTER_LIMIT } from "./constants.js";
import { DerivApiError, DerivTransportError } from "./deriv-client.js";

export interface ToolResult {
  // Le SDK MCP attend un resultat ouvert : la signature d'index le satisfait.
  [key: string]: unknown;
  content: Array<{ type: "text"; text: string }>;
  structuredContent?: Record<string, unknown>;
  isError?: boolean;
}

/** Reponse nominale : JSON indente, tronque si trop long pour le contexte. */
export function ok(payload: Record<string, unknown>): ToolResult {
  let text = JSON.stringify(payload, null, 2);
  if (text.length > CHARACTER_LIMIT) {
    text =
      `${text.slice(0, CHARACTER_LIMIT)}\n\n[...] Reponse tronquee a ${CHARACTER_LIMIT} caracteres. ` +
      "Reduire 'count' ou 'limit', ou filtrer davantage pour obtenir un resultat complet.";
  }
  return { content: [{ type: "text", text }], structuredContent: payload };
}

/** Reponse d'erreur : message actionnable, jamais une exception brute. */
export function fail(error: unknown): ToolResult {
  return { content: [{ type: "text", text: describeError(error) }], isError: true };
}

/**
 * Enrobe un gestionnaire d'outil : toute exception devient une reponse
 * d'erreur lisible. Evite de repeter le meme try/catch dans chaque outil.
 */
export function guard<Args>(
  handler: (args: Args) => Promise<ToolResult>,
): (args: Args) => Promise<ToolResult> {
  return async (args: Args) => {
    try {
      return await handler(args);
    } catch (error) {
      return fail(error);
    }
  };
}

/** Traduit une erreur en message actionnable, avec la marche a suivre. */
export function describeError(error: unknown): string {
  if (error instanceof DerivApiError) {
    const hint = ERROR_HINTS[error.code];
    const base = `Erreur Deriv [${error.code}] : ${error.message}`;
    return hint ? `${base}\n${hint}` : base;
  }
  if (error instanceof DerivTransportError) {
    return `Erreur de connexion : ${error.message}`;
  }
  return `Erreur inattendue : ${error instanceof Error ? error.message : String(error)}`;
}

/** Conseils par code d'erreur Deriv, pour orienter l'agent vers la solution. */
const ERROR_HINTS: Record<string, string> = {
  MissingToken:
    "Creer un jeton sur https://app.deriv.com/account/api-token puis definir DERIV_API_TOKEN dans la configuration du serveur MCP.",
  InvalidToken:
    "Le jeton est invalide ou revoque. En regenerer un sur https://app.deriv.com/account/api-token.",
  AuthorizationRequired:
    "Cet appel exige un jeton API. Definir DERIV_API_TOKEN dans la configuration du serveur MCP.",
  PermissionDenied:
    "Le jeton n'a pas la portee necessaire. Recreer le jeton avec les portees 'read', et 'trade' pour passer des ordres.",
  RateLimit:
    "Trop de requetes pour cet app_id. Enregistrer un app_id personnel sur https://api.deriv.com/dashboard plutot que l'app_id public par defaut.",
  InvalidSymbol:
    "Symbole inconnu. Lister les symboles valides avec deriv_active_symbols (par exemple R_100, frxEURUSD, frxXAUUSD).",
  MarketIsClosed:
    "Ce marche est ferme. Les indices synthetiques Deriv (R_10 a R_100, BOOM, CRASH, STEP, JUMP) cotent 24 h sur 24.",
  InputValidationFailed:
    "Un parametre est refuse par l'API. Verifier les durees et les types de contrat avec deriv_contracts_for.",
  ContractValidationError:
    "Ce contrat n'est pas proposable tel quel. Verifier duree, mise et type avec deriv_contracts_for pour ce symbole.",
  OfferingsValidationError:
    "Type de contrat indisponible pour ce symbole. Consulter deriv_contracts_for.",
};

export interface Page<T> {
  total: number;
  count: number;
  offset: number;
  has_more: boolean;
  next_offset?: number;
  items: T[];
}

/** Pagination cote client pour les listes que Deriv renvoie d'un bloc. */
export function paginate<T>(items: T[], limit: number, offset: number): Page<T> {
  const slice = items.slice(offset, offset + limit);
  const hasMore = offset + slice.length < items.length;
  return {
    total: items.length,
    count: slice.length,
    offset,
    has_more: hasMore,
    ...(hasMore ? { next_offset: offset + slice.length } : {}),
    items: slice,
  };
}

/** Convertit un horodatage Unix Deriv (en secondes) en ISO 8601 UTC. */
export function toIso(epoch: unknown): string | undefined {
  const seconds = typeof epoch === "string" ? Number(epoch) : epoch;
  if (typeof seconds !== "number" || !Number.isFinite(seconds)) {
    return undefined;
  }
  return new Date(seconds * 1000).toISOString();
}

/** Retire les cles dont la valeur est `undefined` avant l'envoi a Deriv. */
export function compact(payload: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(Object.entries(payload).filter(([, value]) => value !== undefined));
}
