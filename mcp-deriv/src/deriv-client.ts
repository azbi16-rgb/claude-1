/**
 * Client WebSocket pour l'API Deriv v3.
 *
 * L'API Deriv est full-duplex : on envoie un objet JSON, on recoit un ou
 * plusieurs objets JSON. La correlation se fait par `req_id`, que l'API
 * renvoie tel quel dans chaque reponse. Ce client encapsule :
 *
 *   - la connexion paresseuse et sa reconnexion apres coupure ;
 *   - la correlation requete/reponse et le delai maximal d'attente ;
 *   - l'autorisation (jeton API) faite une seule fois par connexion ;
 *   - le `ping` periodique qui empeche Deriv de fermer la session ;
 *   - le masquage du jeton dans les reponses renvoyees a l'agent.
 */

import WebSocket from "ws";
import {
  DEFAULT_APP_ID,
  DEFAULT_LANG,
  DEFAULT_WS_URL,
  KEEPALIVE_INTERVAL_MS,
  REQUEST_TIMEOUT_MS,
} from "./constants.js";

/** Enveloppe commune a toutes les reponses de l'API Deriv. */
export interface DerivResponse {
  msg_type: string;
  req_id?: number;
  echo_req?: Record<string, unknown>;
  error?: { code: string; message: string; details?: unknown };
  subscription?: { id: string };
  [key: string]: unknown;
}

/** Erreur applicative renvoyee par Deriv (champ `error` de la reponse). */
export class DerivApiError extends Error {
  constructor(
    readonly code: string,
    message: string,
    readonly details?: unknown,
  ) {
    super(message);
    this.name = "DerivApiError";
  }
}

/** Erreur de transport : connexion impossible, coupee, ou delai depasse. */
export class DerivTransportError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "DerivTransportError";
  }
}

interface PendingRequest {
  resolve: (response: DerivResponse) => void;
  reject: (error: Error) => void;
  timer: NodeJS.Timeout;
}

export interface DerivClientOptions {
  url?: string;
  appId?: string;
  token?: string;
  lang?: string;
  requestTimeoutMs?: number;
}

/** Cles dont la valeur ne doit jamais ressortir du serveur. */
const SECRET_KEYS = new Set(["authorize", "api_token", "token"]);

export class DerivClient {
  readonly appId: string;
  readonly endpoint: string;

  private readonly token?: string;
  private readonly requestTimeoutMs: number;

  private socket: WebSocket | null = null;
  private opening: Promise<WebSocket> | null = null;
  private authorizing: Promise<DerivResponse> | null = null;
  private keepalive: NodeJS.Timeout | null = null;
  private nextReqId = 1;
  private closed = false;
  private readonly pending = new Map<number, PendingRequest>();

  constructor(options: DerivClientOptions = {}) {
    const url = options.url ?? DEFAULT_WS_URL;
    this.appId = options.appId ?? DEFAULT_APP_ID;
    this.token = options.token;
    this.requestTimeoutMs = options.requestTimeoutMs ?? REQUEST_TIMEOUT_MS;
    const lang = options.lang ?? DEFAULT_LANG;
    this.endpoint = `${url}?app_id=${encodeURIComponent(this.appId)}&l=${encodeURIComponent(lang)}&brand=deriv`;
  }

  /** Vrai si un jeton API a ete fourni : les outils de compte sont utilisables. */
  get hasToken(): boolean {
    return typeof this.token === "string" && this.token.length > 0;
  }

  /**
   * Envoie une requete et resout sur la premiere reponse portant le meme
   * `req_id`. Rejette avec `DerivApiError` si Deriv renvoie un champ `error`.
   */
  async send(payload: Record<string, unknown>): Promise<DerivResponse> {
    const socket = await this.connect();
    const reqId = this.nextReqId++;

    return new Promise<DerivResponse>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(reqId);
        reject(
          new DerivTransportError(
            `Aucune reponse de Deriv apres ${Math.round(this.requestTimeoutMs / 1000)} s pour la requete ${describePayload(payload)}.`,
          ),
        );
      }, this.requestTimeoutMs);
      timer.unref?.();

      this.pending.set(reqId, { resolve, reject, timer });

      try {
        socket.send(JSON.stringify({ ...payload, req_id: reqId }));
      } catch (error) {
        this.pending.delete(reqId);
        clearTimeout(timer);
        reject(
          new DerivTransportError(
            `Envoi impossible vers Deriv : ${error instanceof Error ? error.message : String(error)}`,
          ),
        );
      }
    });
  }

  /**
   * Ouvre un flux le temps d'en lire le premier message, puis le referme.
   *
   * Certaines donnees ne sont disponibles qu'en souscription : le prix courant
   * (`ticks`) porte le bid, l'ask et le spread, que l'historique ne donne pas.
   * On ne veut pas d'un flux permanent dans un serveur MCP, donc on oublie la
   * souscription des le premier message recu.
   */
  async subscribeOnce(payload: Record<string, unknown>): Promise<DerivResponse> {
    const response = await this.send({ ...payload, subscribe: 1 });
    const subscriptionId = response.subscription?.id;
    if (subscriptionId) {
      // Le `forget` est volontairement non bloquant : la donnee est deja la.
      void this.send({ forget: subscriptionId }).catch(() => undefined);
    }
    return response;
  }

  /**
   * Autorise la connexion avec le jeton API. L'appel est memoise : une seule
   * autorisation par connexion, quel que soit le nombre d'outils appeles.
   */
  async authorize(): Promise<DerivResponse> {
    if (!this.hasToken) {
      throw new DerivApiError(
        "MissingToken",
        "Aucun jeton API. Definir DERIV_API_TOKEN pour utiliser les outils de compte.",
      );
    }
    await this.connect();
    if (!this.authorizing) {
      this.authorizing = this.send({ authorize: this.token }).catch((error: unknown) => {
        this.authorizing = null;
        throw error;
      });
    }
    return this.authorizing;
  }

  /** Ferme proprement la connexion et annule les requetes en vol. */
  close(): void {
    this.closed = true;
    this.stopKeepalive();
    this.rejectAll(new DerivTransportError("Serveur MCP arrete."));
    this.socket?.close();
    this.socket = null;
  }

  private async connect(): Promise<WebSocket> {
    if (this.closed) {
      throw new DerivTransportError("Le client Deriv est ferme.");
    }
    if (this.socket && this.socket.readyState === WebSocket.OPEN) {
      return this.socket;
    }
    if (this.opening) {
      return this.opening;
    }

    const opening = new Promise<WebSocket>((resolve, reject) => {
      const socket = new WebSocket(this.endpoint);
      const timer = setTimeout(() => {
        socket.terminate();
        reject(
          new DerivTransportError(
            `Connexion a ${this.endpoint} impossible : delai depasse. Verifier l'acces reseau et l'app_id.`,
          ),
        );
      }, this.requestTimeoutMs);
      timer.unref?.();

      socket.on("message", (data: WebSocket.RawData) => this.handleMessage(data));
      socket.on("close", () => this.handleClose());

      socket.once("open", () => {
        clearTimeout(timer);
        this.socket = socket;
        this.startKeepalive();
        resolve(socket);
      });
      socket.once("error", (error: Error) => {
        clearTimeout(timer);
        reject(new DerivTransportError(`Connexion a Deriv impossible : ${error.message}`));
      });
    });

    this.opening = opening;
    try {
      return await opening;
    } finally {
      if (this.opening === opening) {
        this.opening = null;
      }
    }
  }

  private handleMessage(data: WebSocket.RawData): void {
    let response: DerivResponse;
    try {
      response = JSON.parse(data.toString()) as DerivResponse;
    } catch {
      return; // Message illisible : rien de correlable, on l'ignore.
    }

    const reqId = response.req_id;
    if (typeof reqId !== "number") {
      return;
    }
    const pending = this.pending.get(reqId);
    if (!pending) {
      return; // Message d'un flux deja oublie.
    }
    this.pending.delete(reqId);
    clearTimeout(pending.timer);

    if (response.error) {
      pending.reject(
        new DerivApiError(response.error.code, response.error.message, response.error.details),
      );
      return;
    }
    pending.resolve(redactSecrets(response));
  }

  private handleClose(): void {
    this.socket = null;
    this.authorizing = null;
    this.stopKeepalive();
    this.rejectAll(
      new DerivTransportError("Connexion Deriv fermee avant la reponse. Relancer l'outil."),
    );
  }

  private rejectAll(error: Error): void {
    for (const [reqId, pending] of this.pending) {
      clearTimeout(pending.timer);
      pending.reject(error);
      this.pending.delete(reqId);
    }
  }

  private startKeepalive(): void {
    this.stopKeepalive();
    this.keepalive = setInterval(() => {
      void this.send({ ping: 1 }).catch(() => undefined);
    }, KEEPALIVE_INTERVAL_MS);
    this.keepalive.unref?.();
  }

  private stopKeepalive(): void {
    if (this.keepalive) {
      clearInterval(this.keepalive);
      this.keepalive = null;
    }
  }
}

/** Remplace les valeurs sensibles de `echo_req` avant de rendre la reponse. */
function redactSecrets(response: DerivResponse): DerivResponse {
  const echo = response.echo_req;
  if (!echo) {
    return response;
  }
  let touched = false;
  const cleaned: Record<string, unknown> = { ...echo };
  for (const key of Object.keys(cleaned)) {
    if (SECRET_KEYS.has(key) && typeof cleaned[key] === "string") {
      cleaned[key] = "***";
      touched = true;
    }
  }
  return touched ? { ...response, echo_req: cleaned } : response;
}

/** Nom lisible d'une requete, pour les messages d'erreur. */
function describePayload(payload: Record<string, unknown>): string {
  const key = Object.keys(payload).find((name) => !SECRET_KEYS.has(name)) ?? "inconnue";
  return key;
}
