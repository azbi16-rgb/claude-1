#!/usr/bin/env node
/**
 * Serveur MCP pour l'API Deriv (WebSocket v3).
 *
 * Transport stdio : le client MCP lance ce processus et dialogue par
 * l'entree et la sortie standard. Toute la journalisation part sur stderr,
 * stdout etant reserve au protocole.
 *
 * Configuration, par variables d'environnement :
 *   DERIV_APP_ID          app_id Deriv (defaut : 1089, l'app_id public partage)
 *   DERIV_API_TOKEN       jeton API ; sans lui, seuls les outils de marche marchent
 *   DERIV_WS_URL          point d'entree WebSocket (defaut : wss://ws.derivws.com/websockets/v3)
 *   DERIV_LANG            langue des messages d'erreur Deriv (defaut : FR)
 *   DERIV_ENABLE_TRADING  "1" ou "true" pour exposer les outils d'achat et de vente
 */

import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { DEFAULT_APP_ID, DEFAULT_LANG, DEFAULT_WS_URL, SERVER_NAME, SERVER_VERSION } from "./constants.js";
import { DerivClient } from "./deriv-client.js";
import { registerAccountTools } from "./tools/account.js";
import { registerMarketTools } from "./tools/market.js";
import { isTradingEnabled, registerTradingTools } from "./tools/trading.js";

function log(message: string): void {
  process.stderr.write(`[${SERVER_NAME}] ${message}\n`);
}

async function main(): Promise<void> {
  const client = new DerivClient({
    url: process.env.DERIV_WS_URL ?? DEFAULT_WS_URL,
    appId: process.env.DERIV_APP_ID ?? DEFAULT_APP_ID,
    token: process.env.DERIV_API_TOKEN,
    lang: process.env.DERIV_LANG ?? DEFAULT_LANG,
  });

  const server = new McpServer({ name: SERVER_NAME, version: SERVER_VERSION });

  registerMarketTools(server, client);
  registerAccountTools(server, client);

  const tradingEnabled = isTradingEnabled();
  if (tradingEnabled) {
    registerTradingTools(server, client);
  }

  const shutdown = (signal: string): void => {
    log(`signal ${signal} recu, fermeture.`);
    client.close();
    void server.close().finally(() => process.exit(0));
  };
  process.on("SIGINT", () => shutdown("SIGINT"));
  process.on("SIGTERM", () => shutdown("SIGTERM"));

  await server.connect(new StdioServerTransport());

  log(`pret. app_id=${client.appId}`);
  log(
    client.hasToken
      ? "jeton API present : outils de compte actifs."
      : "aucun jeton API : outils de marche seulement.",
  );
  log(
    tradingEnabled
      ? "ATTENTION : DERIV_ENABLE_TRADING est actif, les outils d'achat et de vente sont exposes."
      : "lecture seule : aucun outil ne peut passer d'ordre.",
  );
}

main().catch((error: unknown) => {
  log(`demarrage impossible : ${error instanceof Error ? error.message : String(error)}`);
  process.exit(1);
});
