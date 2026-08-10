/**
 * Constantes partagees du serveur MCP Deriv.
 *
 * Toute la configuration passe par des variables d'environnement : le serveur
 * ne lit aucun fichier de configuration et n'ecrit rien sur le disque.
 */

export const SERVER_NAME = "deriv-mcp-server";
export const SERVER_VERSION = "1.0.0";

/** Point d'entree WebSocket de l'API Deriv (v3). */
export const DEFAULT_WS_URL = "wss://ws.derivws.com/websockets/v3";

/**
 * `app_id` public utilise par la documentation Deriv. Il fonctionne, mais il
 * est partage par tout le monde : les quotas de requetes sont vite atteints.
 * Enregistrer son propre app_id sur https://api.deriv.com/dashboard.
 */
export const DEFAULT_APP_ID = "1089";

/** Langue des messages d'erreur renvoyes par Deriv. */
export const DEFAULT_LANG = "FR";

/** Delai maximal d'attente d'une reponse a une requete. */
export const REQUEST_TIMEOUT_MS = 30_000;

/**
 * Deriv ferme les connexions inactives au bout de deux minutes environ.
 * Un `ping` periodique maintient la session ouverte entre deux outils.
 */
export const KEEPALIVE_INTERVAL_MS = 30_000;

/** Taille maximale du texte renvoye a l'agent, pour ne pas noyer son contexte. */
export const CHARACTER_LIMIT = 25_000;

/** Granularites acceptees par `ticks_history` en mode bougies, en secondes. */
export const CANDLE_GRANULARITIES = [
  60, 120, 180, 300, 600, 900, 1800, 3600, 7200, 14_400, 28_800, 86_400,
] as const;
