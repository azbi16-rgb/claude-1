/**
 * Test de fumee du serveur MCP Deriv.
 *
 * Il lance reellement le serveur en stdio et dialogue avec lui via le client
 * MCP officiel. Aucun acces reseau vers Deriv n'est necessaire : le test
 * verifie l'enregistrement des outils, le verrou de trading et le chemin
 * d'erreur, en pointant volontairement le client vers un port mort.
 */

import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const entryPoint = path.join(here, "..", "dist", "index.js");

/** Endpoint injoignable : la connexion echoue tout de suite, sans attendre. */
const DEAD_ENDPOINT = "ws://127.0.0.1:1";

const OUTILS_MARCHE = [
  "deriv_ping",
  "deriv_active_symbols",
  "deriv_ticks_history",
  "deriv_latest_tick",
  "deriv_contracts_for",
  "deriv_trading_times",
  "deriv_asset_index",
  "deriv_exchange_rates",
  "deriv_website_status",
  "deriv_proposal",
];

const OUTILS_COMPTE = [
  "deriv_account_info",
  "deriv_balance",
  "deriv_portfolio",
  "deriv_contract_details",
  "deriv_profit_table",
  "deriv_statement",
];

const OUTILS_TRADING = ["deriv_buy_contract", "deriv_sell_contract"];

let echecs = 0;

function verifier(condition, libelle) {
  if (condition) {
    console.log(`  ok   ${libelle}`);
  } else {
    console.error(`  ECHEC ${libelle}`);
    echecs += 1;
  }
}

async function ouvrirSession(env = {}) {
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [entryPoint],
    env: { PATH: process.env.PATH ?? "", DERIV_WS_URL: DEAD_ENDPOINT, ...env },
    stderr: "ignore",
  });
  const client = new Client({ name: "smoke-test", version: "1.0.0" });
  await client.connect(transport);
  return client;
}

async function testerCatalogue() {
  console.log("Catalogue d'outils, mode lecture seule");
  const client = await ouvrirSession();
  try {
    const { tools } = await client.listTools();
    const noms = tools.map((tool) => tool.name);

    for (const attendu of [...OUTILS_MARCHE, ...OUTILS_COMPTE]) {
      verifier(noms.includes(attendu), `${attendu} est expose`);
    }
    for (const interdit of OUTILS_TRADING) {
      verifier(
        !noms.includes(interdit),
        `${interdit} reste masque sans DERIV_ENABLE_TRADING`,
      );
    }

    const sansDescription = tools.filter((tool) => !tool.description || tool.description.length < 40);
    verifier(sansDescription.length === 0, "chaque outil porte une description utilisable");

    const sansAnnotation = tools.filter((tool) => typeof tool.annotations?.readOnlyHint !== "boolean");
    verifier(sansAnnotation.length === 0, "chaque outil declare readOnlyHint");

    const ecritureNonSignalee = tools.filter(
      (tool) => OUTILS_TRADING.includes(tool.name) && tool.annotations?.readOnlyHint !== false,
    );
    verifier(ecritureNonSignalee.length === 0, "aucun outil d'ecriture ne se declare en lecture seule");
  } finally {
    await client.close();
  }
}

async function testerVerrouTrading() {
  console.log("Verrou de trading");
  const client = await ouvrirSession({ DERIV_ENABLE_TRADING: "1" });
  try {
    const { tools } = await client.listTools();
    const noms = tools.map((tool) => tool.name);
    for (const attendu of OUTILS_TRADING) {
      verifier(noms.includes(attendu), `${attendu} apparait quand DERIV_ENABLE_TRADING=1`);
    }
    const achat = tools.find((tool) => tool.name === "deriv_buy_contract");
    verifier(achat?.annotations?.destructiveHint === true, "deriv_buy_contract est signale comme destructif");
  } finally {
    await client.close();
  }
}

async function testerErreurs() {
  console.log("Chemins d'erreur");
  const client = await ouvrirSession();
  try {
    const reseau = await client.callTool({ name: "deriv_ping", arguments: {} });
    const texteReseau = reseau.content?.[0]?.text ?? "";
    verifier(reseau.isError === true, "une panne reseau donne une reponse d'erreur, pas une exception");
    verifier(
      texteReseau.includes("Erreur de connexion"),
      "le message de panne reseau est explicite",
    );

    const sansJeton = await client.callTool({ name: "deriv_balance", arguments: {} });
    const texteJeton = sansJeton.content?.[0]?.text ?? "";
    verifier(sansJeton.isError === true, "un outil de compte sans jeton renvoie une erreur");
    verifier(
      texteJeton.includes("DERIV_API_TOKEN"),
      "l'erreur sans jeton indique la variable a definir",
    );

    const symboleManquant = await client
      .callTool({ name: "deriv_ticks_history", arguments: {} })
      .catch((error) => ({ validation: String(error) }));
    verifier(
      "validation" in symboleManquant || symboleManquant.isError === true,
      "un argument requis manquant est refuse",
    );
  } finally {
    await client.close();
  }
}

async function main() {
  await testerCatalogue();
  await testerVerrouTrading();
  await testerErreurs();

  if (echecs > 0) {
    console.error(`\n${echecs} verification(s) en echec.`);
    process.exit(1);
  }
  console.log("\nToutes les verifications passent.");
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
