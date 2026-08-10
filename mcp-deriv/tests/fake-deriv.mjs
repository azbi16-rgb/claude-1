/**
 * Faux serveur WebSocket imitant l'API Deriv v3.
 *
 * Il ne rejoue qu'une poignee de reponses, mais avec la meme forme que Deriv :
 * enveloppe { msg_type, req_id, echo_req }, champ `error` en cas de refus,
 * champ `subscription` pour les flux. C'est ce qu'il faut pour valider le
 * client hors ligne, la politique reseau du conteneur bloquant deriv.com.
 */

import { WebSocketServer } from "ws";

const JETON_VALIDE = "jeton-de-test";

/** Bougies deterministes, du plus ancien au plus recent. */
const BOUGIES = Array.from({ length: 5 }, (_, index) => ({
  epoch: 1_700_000_000 + index * 3600,
  open: 100 + index,
  high: 101 + index,
  low: 99 + index,
  close: 100.5 + index,
}));

const SYMBOLES = [
  {
    symbol: "R_75",
    display_name: "Volatility 75 Index",
    market: "synthetic_index",
    market_display_name: "Indices synthetiques",
    submarket: "random_index",
    submarket_display_name: "Indices continus",
    exchange_is_open: 1,
    is_trading_suspended: 0,
    pip: 0.0001,
    symbol_type: "stockindex",
  },
  {
    symbol: "frxXAUUSD",
    display_name: "Or/USD",
    market: "commodities",
    market_display_name: "Matieres premieres",
    submarket: "metals",
    submarket_display_name: "Metaux",
    exchange_is_open: 0,
    is_trading_suspended: 0,
    pip: 0.01,
    symbol_type: "commodities",
  },
  {
    symbol: "frxEURUSD",
    display_name: "EUR/USD",
    market: "forex",
    market_display_name: "Forex",
    submarket: "major_pairs",
    submarket_display_name: "Paires majeures",
    exchange_is_open: 1,
    is_trading_suspended: 0,
    pip: 0.00001,
    symbol_type: "forex",
  },
];

/** Requetes recues, pour verifier ce que le client a reellement envoye. */
export const journal = [];

function repondre(requete) {
  if ("time" in requete) {
    return { msg_type: "time", time: 1_700_000_000 };
  }
  if ("ping" in requete) {
    return { msg_type: "ping", ping: "pong" };
  }
  if ("active_symbols" in requete) {
    return { msg_type: "active_symbols", active_symbols: SYMBOLES };
  }
  if ("ticks_history" in requete) {
    if (requete.ticks_history === "SYMBOLE_INCONNU") {
      return { msg_type: "ticks_history", error: { code: "InvalidSymbol", message: "Symbole invalide." } };
    }
    if (requete.style === "ticks") {
      return {
        msg_type: "history",
        history: {
          prices: BOUGIES.map((bougie) => bougie.close),
          times: BOUGIES.map((bougie) => bougie.epoch),
        },
      };
    }
    return { msg_type: "candles", candles: BOUGIES };
  }
  if ("ticks" in requete) {
    return {
      msg_type: "tick",
      subscription: { id: "abonnement-1" },
      tick: {
        symbol: requete.ticks,
        epoch: 1_700_003_600,
        quote: 1.2345,
        bid: 1.234,
        ask: 1.235,
        pip_size: 3,
        id: "abonnement-1",
      },
    };
  }
  if ("forget" in requete) {
    return { msg_type: "forget", forget: 1 };
  }
  if ("authorize" in requete) {
    if (requete.authorize !== JETON_VALIDE) {
      return { msg_type: "authorize", error: { code: "InvalidToken", message: "Jeton refuse." } };
    }
    return {
      msg_type: "authorize",
      authorize: {
        loginid: "VRTC1234",
        currency: "USD",
        is_virtual: 1,
        balance: 10_000,
        email: "test@example.invalid",
        country: "fr",
        landing_company_name: "virtual",
        scopes: ["read"],
        account_list: [{ loginid: "VRTC1234", currency: "USD", is_virtual: 1, account_type: "trading" }],
      },
    };
  }
  if ("balance" in requete) {
    return { msg_type: "balance", balance: { loginid: "VRTC1234", currency: "USD", balance: 10_000 } };
  }
  if ("portfolio" in requete) {
    return {
      msg_type: "portfolio",
      portfolio: {
        contracts: [
          {
            contract_id: 42,
            contract_type: "CALL",
            symbol: "R_75",
            buy_price: 10,
            payout: 19.5,
            currency: "USD",
            purchase_time: 1_700_000_000,
            expiry_time: 1_700_003_600,
            longcode: "Contrat de test",
          },
          {
            contract_id: 43,
            contract_type: "PUT",
            symbol: "frxEURUSD",
            buy_price: 5,
            payout: 9.5,
            currency: "USD",
            purchase_time: 1_700_000_100,
            expiry_time: 1_700_003_700,
            longcode: "Autre contrat",
          },
        ],
      },
    };
  }
  return { msg_type: "erreur", error: { code: "UnrecognisedRequest", message: "Requete non geree." } };
}

/** Demarre le faux serveur et renvoie son URL WebSocket. */
export async function demarrerFauxDeriv() {
  const serveur = new WebSocketServer({ host: "127.0.0.1", port: 0 });
  await new Promise((resolve) => serveur.once("listening", resolve));

  serveur.on("connection", (socket) => {
    socket.on("message", (donnees) => {
      let requete;
      try {
        requete = JSON.parse(donnees.toString());
      } catch {
        return;
      }
      journal.push(requete);
      const reponse = repondre(requete);
      socket.send(JSON.stringify({ ...reponse, req_id: requete.req_id, echo_req: requete }));
    });
  });

  const { port } = serveur.address();
  return {
    url: `ws://127.0.0.1:${port}`,
    jeton: JETON_VALIDE,
    bougies: BOUGIES,
    fermer: () => new Promise((resolve) => serveur.close(resolve)),
  };
}
