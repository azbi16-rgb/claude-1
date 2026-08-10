/**
 * Test du dialogue reel entre le serveur MCP et une API Deriv simulee.
 *
 * Le faux serveur tourne dans ce processus, le serveur MCP dans un processus
 * fils qui s'y connecte : on verifie donc la correlation des `req_id`, la
 * normalisation des bougies, le calcul du spread, l'autorisation memoisee et
 * la traduction des erreurs, sans toucher au reseau.
 */

import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { demarrerFauxDeriv, journal } from "./fake-deriv.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const entryPoint = path.join(here, "..", "dist", "index.js");

let echecs = 0;

function verifier(condition, libelle) {
  if (condition) {
    console.log(`  ok   ${libelle}`);
  } else {
    console.error(`  ECHEC ${libelle}`);
    echecs += 1;
  }
}

function egal(obtenu, attendu, libelle) {
  verifier(
    JSON.stringify(obtenu) === JSON.stringify(attendu),
    `${libelle} (obtenu : ${JSON.stringify(obtenu)})`,
  );
}

async function ouvrirSession(url, env = {}) {
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [entryPoint],
    env: { PATH: process.env.PATH ?? "", DERIV_WS_URL: url, ...env },
    stderr: "ignore",
  });
  const client = new Client({ name: "protocol-test", version: "1.0.0" });
  await client.connect(transport);
  return client;
}

/** Lit la charge utile JSON d'une reponse d'outil. */
async function appeler(client, name, args = {}) {
  const resultat = await client.callTool({ name, arguments: args });
  const texte = resultat.content?.[0]?.text ?? "";
  return {
    isError: resultat.isError === true,
    texte,
    data: resultat.isError ? undefined : JSON.parse(texte),
  };
}

/** Attend qu'une condition devienne vraie, sans bloquer indefiniment. */
async function attendre(predicat, limiteMs = 2000) {
  const fin = Date.now() + limiteMs;
  while (Date.now() < fin) {
    if (predicat()) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return predicat();
}

async function main() {
  const faux = await demarrerFauxDeriv();

  console.log("Dialogue avec l'API simulee");
  const client = await ouvrirSession(faux.url, { DERIV_API_TOKEN: faux.jeton });
  try {
    const ping = await appeler(client, "deriv_ping");
    egal(ping.data.server_time, 1_700_000_000, "deriv_ping remonte l'heure serveur");
    egal(ping.data.server_time_iso, "2023-11-14T22:13:20.000Z", "l'heure serveur est convertie en ISO");
    verifier(ping.data.authenticated === true, "le jeton configure est signale");
    verifier(typeof ping.data.latency_ms === "number", "la latence est mesuree");

    const forex = await appeler(client, "deriv_active_symbols", { market: "forex" });
    egal(forex.data.items.map((s) => s.symbol), ["frxEURUSD"], "le filtre par marche s'applique");

    const ouverts = await appeler(client, "deriv_active_symbols", { only_open: true });
    egal(ouverts.data.items.map((s) => s.symbol), ["R_75", "frxEURUSD"], "only_open ecarte les marches fermes");

    const recherche = await appeler(client, "deriv_active_symbols", { search: "xau" });
    egal(recherche.data.items.map((s) => s.symbol), ["frxXAUUSD"], "la recherche libre est insensible a la casse");

    const page = await appeler(client, "deriv_active_symbols", { limit: 1 });
    egal(page.data.total, 3, "le total porte sur l'ensemble filtre");
    egal(page.data.count, 1, "la page respecte la limite");
    egal(page.data.next_offset, 1, "l'offset suivant est indique");
    verifier(page.data.has_more === true, "has_more signale la suite");

    const bougies = await appeler(client, "deriv_ticks_history", { symbol: "R_75", count: 5 });
    egal(bougies.data.count, 5, "les bougies sont toutes remontees");
    egal(bougies.data.candles[0].time, "2023-11-14T22:13:20.000Z", "chaque bougie porte son horodatage ISO");
    egal(bougies.data.candles[0].open, 100, "l'ouverture de la premiere bougie est preservee");
    egal(bougies.data.candles[4].close, 104.5, "la cloture de la derniere bougie est preservee");

    const ticks = await appeler(client, "deriv_ticks_history", { symbol: "R_75", style: "ticks" });
    egal(ticks.data.count, 5, "le style ticks renvoie autant de points");
    egal(ticks.data.ticks[0].quote, 100.5, "les prix des ticks sont apparies aux horodatages");

    const inconnu = await appeler(client, "deriv_ticks_history", { symbol: "SYMBOLE_INCONNU" });
    verifier(inconnu.isError, "un symbole inconnu produit une erreur d'outil");
    verifier(inconnu.texte.includes("InvalidSymbol"), "le code d'erreur Deriv est conserve");
    verifier(
      inconnu.texte.includes("deriv_active_symbols"),
      "l'erreur oriente vers l'outil qui donne les codes valides",
    );

    const tick = await appeler(client, "deriv_latest_tick", { symbol: "R_75" });
    egal(tick.data.spread, 0.001, "le spread est calcule depuis bid et ask");
    egal(tick.data.spread_pips, 1, "le spread est aussi exprime en pips");
    verifier(
      await attendre(() => journal.some((requete) => "forget" in requete)),
      "la souscription est oubliee apres lecture du premier tick",
    );

    const solde = await appeler(client, "deriv_balance");
    egal(solde.data.balance, 10_000, "le solde est remonte");

    const compte = await appeler(client, "deriv_account_info");
    egal(compte.data.loginid, "VRTC1234", "le compte autorise est identifie");
    egal(compte.data.is_virtual, 1, "le caractere demo du compte est visible");
    verifier(
      !JSON.stringify(compte.data).includes(faux.jeton),
      "le jeton API ne ressort jamais dans une reponse d'outil",
    );

    const autorisations = journal.filter((requete) => "authorize" in requete).length;
    egal(autorisations, 1, "l'autorisation n'est faite qu'une fois par connexion");

    const positions = await appeler(client, "deriv_portfolio", { symbol: "R_75" });
    egal(positions.data.items.map((c) => c.contract_id), [42], "le portefeuille se filtre par symbole");
    egal(
      positions.data.items[0].purchase_time_iso,
      "2023-11-14T22:13:20.000Z",
      "les dates du portefeuille sont converties",
    );
  } finally {
    await client.close();
  }

  console.log("Jeton refuse");
  const clientRefuse = await ouvrirSession(faux.url, { DERIV_API_TOKEN: "mauvais-jeton" });
  try {
    const solde = await appeler(clientRefuse, "deriv_balance");
    verifier(solde.isError, "un jeton refuse produit une erreur d'outil");
    verifier(solde.texte.includes("InvalidToken"), "le code InvalidToken est remonte");
    verifier(
      solde.texte.includes("app.deriv.com/account/api-token"),
      "l'erreur indique ou regenerer le jeton",
    );
  } finally {
    await clientRefuse.close();
  }

  await faux.fermer();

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
