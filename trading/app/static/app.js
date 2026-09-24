"use strict";

// Station de trading : interface. Aucun ordre n'est envoyé sans une action
// explicite de l'utilisateur, validée dans la boîte de confirmation.

const LC = window.LightweightCharts;
const $ = (id) => document.getElementById(id);
const DECALAGE = -new Date().getTimezoneOffset() * 60; // heure locale sur l'axe
const NOMS_MARCHES = {
  actions: "Actions", etf: "ETF", forex: "Forex", matieres: "Matières premières",
  crypto: "Crypto", demo: "Démo hors ligne",
};
const NOMS_UNITES = { "5m": "5 min", "15m": "15 min", "1h": "1 h", "4h": "4 h", "1d": "Jour", "1wk": "Semaine" };

const etat = {
  config: null,
  favoris: [],
  courant: null, // { marche, symbole, libelle }
  unite: localStorage.getItem("unite") || "1d",
  prix: null,
  sens: "achat",
  compte: null,
  journal: [],
};

// --- utilitaires -----------------------------------------------------------

function esc(texte) {
  return String(texte ?? "").replace(/[&<>"']/g, (c) => (
    { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function decimales(prix) {
  const p = Math.abs(prix);
  if (p === 0) return 2;
  if (p < 1) return 5;
  if (p < 10) return 4;
  return 2;
}

function nombre(v, d = 2) {
  if (v === null || v === undefined || Number.isNaN(v)) return "—";
  return Number(v).toLocaleString("fr-FR", { minimumFractionDigits: d, maximumFractionDigits: d });
}

const cours = (v) => (v === null || v === undefined ? "—" : nombre(v, decimales(v)));
const quantite = (v) => Number(v).toLocaleString("fr-FR", { maximumFractionDigits: 8 });
const signeClasse = (v) => (v > 0 ? "hausse" : v < 0 ? "baisse" : "");
const signe = (v, d = 2) => (v > 0 ? "+" : "") + nombre(v, d);
const dateHeure = (t) => new Date(t * 1000).toLocaleString("fr-FR", { dateStyle: "short", timeStyle: "short" });

function notifier(message, type = "info", duree = 6000) {
  const n = document.createElement("div");
  n.className = `notification ${type}`;
  n.textContent = message;
  $("notifications").appendChild(n);
  setTimeout(() => n.remove(), duree);
}

async function api(chemin, options = {}) {
  const reponse = await fetch(chemin, {
    headers: { "Content-Type": "application/json" },
    ...options,
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  const donnees = await reponse.json().catch(() => ({}));
  if (!reponse.ok) {
    let detail = donnees.detail;
    if (Array.isArray(detail)) detail = detail.map((d) => d.msg).join(" ; ");
    throw new Error(detail || `Erreur ${reponse.status}`);
  }
  return donnees;
}

const valeurChamp = (id) => {
  const v = $(id).value.trim().replace(",", ".");
  return v === "" ? null : Number(v);
};

// --- graphiques ------------------------------------------------------------

const optionsGraphique = {
  autoSize: true,
  layout: { background: { color: "#0e1117" }, textColor: "#8b95a7", fontSize: 11 },
  grid: { vertLines: { color: "#1a202b" }, horzLines: { color: "#1a202b" } },
  rightPriceScale: { borderColor: "#2a3140", minimumWidth: 80 },
  timeScale: { borderColor: "#2a3140", timeVisible: true, secondsVisible: false },
  crosshair: { mode: LC.CrosshairMode.Normal },
};

const g = {};

function creerGraphiques() {
  g.principal = LC.createChart($("g-principal"), optionsGraphique);
  g.bougies = g.principal.addCandlestickSeries({
    upColor: "#26a69a", downColor: "#ef5350", borderVisible: false,
    wickUpColor: "#26a69a", wickDownColor: "#ef5350",
  });
  g.volume = g.principal.addHistogramSeries({ priceScaleId: "vol", priceFormat: { type: "volume" }, lastValueVisible: false, priceLineVisible: false });
  g.principal.priceScale("vol").applyOptions({ scaleMargins: { top: 0.82, bottom: 0 } });

  const ligne = (couleur, largeur = 1, style = 0) => g.principal.addLineSeries({
    color: couleur, lineWidth: largeur, lineStyle: style, lastValueVisible: false, priceLineVisible: false, crosshairMarkerVisible: false,
  });
  g.sma20 = ligne("#f5a623");
  g.sma50 = ligne("#4c8dff");
  g.sma200 = ligne("#c678dd", 2);
  g.ema21 = ligne("#56b6c2");
  g.bollHaut = ligne("#6b7385", 1, 2);
  g.bollMilieu = ligne("#6b7385", 1, 1);
  g.bollBas = ligne("#6b7385", 1, 2);

  const secondaire = { ...optionsGraphique, layout: { ...optionsGraphique.layout, attributionLogo: false } };
  g.rsiGraph = LC.createChart($("g-rsi"), { ...secondaire, timeScale: { ...secondaire.timeScale, visible: false } });
  g.rsi = g.rsiGraph.addLineSeries({ color: "#c678dd", lineWidth: 1, priceLineVisible: false });
  for (const niveau of [70, 30]) {
    g.rsi.createPriceLine({ price: niveau, color: "#6b7385", lineWidth: 1, lineStyle: 2, axisLabelVisible: true, title: "" });
  }

  g.macdGraph = LC.createChart($("g-macd"), secondaire);
  g.macdHisto = g.macdGraph.addHistogramSeries({ priceLineVisible: false, lastValueVisible: false });
  g.macd = g.macdGraph.addLineSeries({ color: "#4c8dff", lineWidth: 1, priceLineVisible: false });
  g.macdSignal = g.macdGraph.addLineSeries({ color: "#f5a623", lineWidth: 1, priceLineVisible: false });

  // Séries invisibles portant tous les horodatages des bougies : sans elles, les
  // indicateurs (qui commencent plus tard) décaleraient les index logiques et
  // les trois graphiques ne seraient plus alignés.
  g.rsiAxe = g.rsiGraph.addLineSeries({ visible: false, priceLineVisible: false, lastValueVisible: false });
  g.macdAxe = g.macdGraph.addLineSeries({ visible: false, priceLineVisible: false, lastValueVisible: false });

  // Les trois graphiques défilent et zooment ensemble.
  const tous = [g.principal, g.rsiGraph, g.macdGraph];
  let synchro = false;
  for (const source of tous) {
    source.timeScale().subscribeVisibleLogicalRangeChange((plage) => {
      if (synchro || !plage) return;
      synchro = true;
      for (const cible of tous) if (cible !== source) cible.timeScale().setVisibleLogicalRange(plage);
      synchro = false;
    });
  }
  g.lignesPrix = [];
}

const local = (serie) => serie.map((p) => ({ ...p, time: p.time + DECALAGE }));

function indicateurActif(nom) {
  return document.querySelector(`[data-ind="${nom}"]`).checked;
}

function appliquerVisibilite() {
  g.sma20.applyOptions({ visible: indicateurActif("sma20") });
  g.sma50.applyOptions({ visible: indicateurActif("sma50") });
  g.sma200.applyOptions({ visible: indicateurActif("sma200") });
  g.ema21.applyOptions({ visible: indicateurActif("ema21") });
  for (const s of [g.bollHaut, g.bollMilieu, g.bollBas]) s.applyOptions({ visible: indicateurActif("bollinger") });
  g.volume.applyOptions({ visible: indicateurActif("volume") });
  $("g-rsi").hidden = !indicateurActif("rsi");
  $("g-macd").hidden = !indicateurActif("macd");
  const choix = {};
  document.querySelectorAll("[data-ind]").forEach((c) => { choix[c.dataset.ind] = c.checked; });
  localStorage.setItem("indicateurs", JSON.stringify(choix));
}

function tracerLignesPrix() {
  for (const l of g.lignesPrix) g.bougies.removePriceLine(l);
  g.lignesPrix = [];
  if (!etat.courant || !etat.compte) return;
  const ajouter = (prix, couleur, titre, style = 2) => {
    if (prix) g.lignesPrix.push(g.bougies.createPriceLine({ price: prix, color: couleur, lineWidth: 1, lineStyle: style, axisLabelVisible: true, title: titre }));
  };
  const pos = etat.compte.positions.find((p) => p.marche === etat.courant.marche && p.symbole === etat.courant.symbole.toUpperCase());
  if (pos) {
    ajouter(pos.prix_moyen, "#d7dde8", "PRU", 0);
    ajouter(pos.stop, "#ef5350", "Stop");
    ajouter(pos.objectif, "#26a69a", "Objectif");
  }
  ajouter(valeurChamp("o-stop"), "#ef535088", "Stop (ticket)", 3);
  ajouter(valeurChamp("o-objectif"), "#26a69a88", "Objectif (ticket)", 3);
}

async function chargerGraphique(ajusterVue = true) {
  if (!etat.courant) return;
  const { marche, symbole } = etat.courant;
  const params = new URLSearchParams({ marche, symbole, unite: etat.unite });
  let d;
  try {
    d = await api(`/api/bougies?${params}`);
  } catch (e) {
    notifier(e.message, "erreur");
    return;
  }
  if (!etat.courant || etat.courant.symbole !== symbole || etat.courant.marche !== marche) return;

  const ind = d.indicateurs;
  g.bougies.applyOptions({ priceFormat: { type: "price", precision: decimales(d.bougies.at(-1)?.close ?? 1), minMove: 10 ** -decimales(d.bougies.at(-1)?.close ?? 1) } });
  g.bougies.setData(local(d.bougies));
  g.volume.setData(local(d.volumes.map((v) => ({ time: v.time, value: v.value, color: v.hausse ? "#26a69a55" : "#ef535055" }))));
  g.sma20.setData(local(ind.sma20));
  g.sma50.setData(local(ind.sma50));
  g.sma200.setData(local(ind.sma200));
  g.ema21.setData(local(ind.ema21));
  g.bollHaut.setData(local(ind.boll_haut));
  g.bollMilieu.setData(local(ind.boll_milieu));
  g.bollBas.setData(local(ind.boll_bas));
  const axe = local(d.bougies.map((b) => ({ time: b.time })));
  g.rsiAxe.setData(axe);
  g.macdAxe.setData(axe);
  g.rsi.setData(local(ind.rsi));
  g.macd.setData(local(ind.macd));
  g.macdSignal.setData(local(ind.macd_signal));
  g.macdHisto.setData(local(ind.macd_histo.map((p) => ({ ...p, color: p.value >= 0 ? "#26a69a88" : "#ef535088" }))));
  if (ajusterVue) {
    const n = d.bougies.length;
    g.principal.timeScale().setVisibleLogicalRange({ from: Math.max(0, n - 150), to: n + 5 });
  }

  const dernieres = d.bougies.slice(-2);
  etat.prix = dernieres.at(-1)?.close ?? null;
  $("t-prix").textContent = cours(etat.prix);
  if (dernieres.length === 2) {
    const variation = (dernieres[1].close / dernieres[0].close - 1) * 100;
    $("t-variation").textContent = `${signe(variation)} %`;
    $("t-variation").className = `variation ${signeClasse(variation)}`;
  }
  const atr = ind.atr.at(-1)?.value;
  $("t-atr").textContent = atr ? `ATR 14 : ${cours(atr)} (${nombre((atr / etat.prix) * 100)} %)` : "";
  if (!$("r-entree").value && etat.prix) $("r-entree").value = etat.prix;
  estimer();
  tracerLignesPrix();
}

// --- liste de surveillance -------------------------------------------------

function afficherFavoris() {
  const filtre = $("filtre").value.trim().toLowerCase();
  const groupes = {};
  for (const f of etat.favoris) {
    if (filtre && !`${f.symbole} ${f.libelle}`.toLowerCase().includes(filtre)) continue;
    (groupes[f.marche] ||= []).push(f);
  }
  $("favoris").innerHTML = Object.keys(NOMS_MARCHES).filter((m) => groupes[m]).map((m) => `
    <div class="groupe">
      <div class="groupe-titre">${esc(NOMS_MARCHES[m])}</div>
      ${groupes[m].map((f) => {
        const actif = etat.courant && etat.courant.marche === f.marche && etat.courant.symbole === f.symbole;
        return `<div class="favori ${actif ? "actif" : ""}" data-marche="${esc(f.marche)}" data-symbole="${esc(f.symbole)}">
          <span class="nom"><strong>${esc(f.symbole)}</strong><small>${esc(f.libelle)}</small></span>
          <button class="retirer" title="Retirer de la liste" data-retirer="1">✕</button>
        </div>`;
      }).join("")}
    </div>`).join("") || `<p class="vide">Aucun instrument.</p>`;
}

async function chargerFavoris() {
  etat.favoris = await api("/api/favoris");
  afficherFavoris();
}

function selectionner(marche, symbole) {
  const f = etat.favoris.find((x) => x.marche === marche && x.symbole === symbole);
  etat.courant = { marche, symbole, libelle: f?.libelle || "" };
  localStorage.setItem("courant", JSON.stringify({ marche, symbole }));
  $("t-symbole").textContent = symbole;
  $("t-libelle").textContent = `${f?.libelle ? f.libelle + " · " : ""}${NOMS_MARCHES[marche]}`;
  $("t-prix").textContent = "…";
  $("t-variation").textContent = "";
  $("alerte-symbole").textContent = symbole;
  $("r-entree").value = "";
  $("ia-resultat").innerHTML = "";
  $("mode-reel").disabled = !(etat.config.reel_disponible && marche === "crypto");
  if ($("mode-reel").disabled && $("mode-reel").checked) document.querySelector('input[name="mode"][value="papier"]').checked = true;
  afficherFavoris();
  chargerGraphique(true);
}

// --- compte, positions, journal, alertes -----------------------------------

async function chargerCompte() {
  try {
    etat.compte = await api("/api/compte");
  } catch (e) {
    notifier(e.message, "erreur");
    return;
  }
  const c = etat.compte;
  $("s-valeur").textContent = nombre(c.valeur);
  $("s-especes").textContent = nombre(c.especes);
  for (const [id, v, suffixe] of [["s-latent", c.pnl_latent, ""], ["s-realise", c.pnl_realise_net, ""], ["s-perf", c.performance_pct, " %"]]) {
    $(id).textContent = signe(v) + suffixe;
    $(id).className = signeClasse(v);
  }
  if (!$("r-capital").value) $("r-capital").value = Math.round(c.valeur);

  $("p-positions").innerHTML = c.positions.length ? `
    <table>
      <thead><tr><th>Instrument</th><th>Sens</th><th>Quantité</th><th>PRU</th><th>Cours</th>
        <th>P&amp;L latent</th><th>%</th><th>Stop</th><th>Objectif</th><th class="gauche-txt">Signal</th><th></th></tr></thead>
      <tbody>${c.positions.map((p) => `
        <tr class="${p.alerte ? "en-alerte" : ""}">
          <td><a href="#" data-aller="${esc(p.marche)}|${esc(p.symbole)}">${esc(p.symbole)}</a> <span class="discret">${esc(NOMS_MARCHES[p.marche])}</span></td>
          <td class="${p.quantite > 0 ? "hausse" : "baisse"}">${p.quantite > 0 ? "Acheteur" : "Vendeur"}</td>
          <td>${quantite(Math.abs(p.quantite))}</td>
          <td>${cours(p.prix_moyen)}</td>
          <td>${cours(p.cours)}</td>
          <td class="${signeClasse(p.pnl_latent)}">${signe(p.pnl_latent)}</td>
          <td class="${signeClasse(p.pnl_latent_pct)}">${signe(p.pnl_latent_pct)} %</td>
          <td>${cours(p.stop)}</td>
          <td>${cours(p.objectif)}</td>
          <td class="gauche-txt">${p.alerte ? `<span class="etiquette">${esc(p.alerte)}</span>` : ""}</td>
          <td><button class="secondaire-btn" data-cloturer="${esc(p.marche)}|${esc(p.symbole)}">Préparer la clôture</button></td>
        </tr>`).join("")}
      </tbody>
    </table>` : `<p class="vide">Aucune position ouverte. Le compte papier démarre avec ${nombre(c.capital_initial)} d'argent fictif.</p>`;
  tracerLignesPrix();
}

async function chargerJournal() {
  etat.journal = await api("/api/ordres");
  $("journal").innerHTML = etat.journal.length ? `
    <table>
      <thead><tr><th>Date</th><th>Mode</th><th class="gauche-txt">Instrument</th><th>Sens</th><th>Quantité</th>
        <th>Prix</th><th>Frais</th><th>P&amp;L réalisé</th><th>Stop</th><th>Objectif</th><th class="gauche-txt">Justification</th></tr></thead>
      <tbody>${etat.journal.map((o) => `
        <tr>
          <td>${dateHeure(o.horodatage)}</td>
          <td>${o.mode === "reel" ? '<span class="baisse">RÉEL</span>' : "Papier"}</td>
          <td class="gauche-txt">${esc(o.symbole)}</td>
          <td class="${o.sens === "achat" ? "hausse" : "baisse"}">${o.sens === "achat" ? "Achat" : "Vente"}</td>
          <td>${quantite(o.quantite)}</td>
          <td>${cours(o.prix)}</td>
          <td>${nombre(o.frais)}</td>
          <td class="${signeClasse(o.pnl_realise)}">${o.pnl_realise ? signe(o.pnl_realise) : "—"}</td>
          <td>${cours(o.stop)}</td>
          <td>${cours(o.objectif)}</td>
          <td class="note">${esc(o.note)}</td>
        </tr>`).join("")}
      </tbody>
    </table>` : `<p class="vide">Aucun ordre pour l'instant.</p>`;
}

function exporterCsv() {
  const colonnes = ["horodatage", "mode", "marche", "symbole", "sens", "quantite", "prix", "frais", "pnl_realise", "stop", "objectif", "note", "reference"];
  const cellule = (v) => `"${String(v ?? "").replace(/"/g, '""')}"`;
  const lignes = etat.journal.map((o) => colonnes.map((c) => cellule(c === "horodatage" ? new Date(o[c] * 1000).toISOString() : o[c])).join(";"));
  const blob = new Blob(["﻿" + [colonnes.join(";"), ...lignes].join("\r\n")], { type: "text/csv;charset=utf-8" });
  const lien = document.createElement("a");
  lien.href = URL.createObjectURL(blob);
  lien.download = `journal-trading-${new Date().toISOString().slice(0, 10)}.csv`;
  lien.click();
  URL.revokeObjectURL(lien.href);
}

async function chargerAlertes() {
  const alertes = await api("/api/alertes");
  $("alertes").innerHTML = alertes.length ? `
    <table>
      <thead><tr><th>Instrument</th><th>Condition</th><th>Prix</th><th class="gauche-txt">Note</th><th class="gauche-txt">État</th><th></th></tr></thead>
      <tbody>${alertes.map((a) => `
        <tr>
          <td>${esc(a.symbole)} <span class="discret">${esc(NOMS_MARCHES[a.marche])}</span></td>
          <td>${a.condition === ">=" ? "≥" : "≤"}</td>
          <td>${cours(a.prix)}</td>
          <td class="note">${esc(a.note)}</td>
          <td class="gauche-txt">${a.declenchee_le ? `<span class="etiquette">déclenchée ${dateHeure(a.declenchee_le)}</span>` : "active"}</td>
          <td><button class="secondaire-btn" data-supprimer-alerte="${a.id}">Supprimer</button></td>
        </tr>`).join("")}
      </tbody>
    </table>` : `<p class="vide">Aucune alerte.</p>`;
}

async function verifierAlertes() {
  try {
    const declenchees = await api("/api/alertes/verifier", { method: "POST" });
    for (const a of declenchees) {
      const texte = `Alerte ${a.symbole} : cours ${cours(a.cours)} ${a.condition === ">=" ? "≥" : "≤"} ${cours(a.prix)}${a.note ? " — " + a.note : ""}`;
      notifier(texte, "alerte", 20000);
      if ("Notification" in window && Notification.permission === "granted") new Notification("Station de trading", { body: texte });
    }
    if (declenchees.length) chargerAlertes();
  } catch { /* silencieux : nouvel essai au prochain cycle */ }
}

async function chargerSoldesReels() {
  try {
    const soldes = await api("/api/compte/reel");
    const lignes = Object.entries(soldes);
    $("soldes-reels").innerHTML = lignes.length
      ? `<table><thead><tr><th>Devise</th><th>Solde</th></tr></thead><tbody>${lignes.map(([d, m]) => `<tr><td>${esc(d)}</td><td>${quantite(m)}</td></tr>`).join("")}</tbody></table>`
      : `<p class="vide">Aucun solde.</p>`;
  } catch (e) {
    $("soldes-reels").innerHTML = `<p class="vide">${esc(e.message)}</p>`;
  }
}

// --- ticket d'ordre --------------------------------------------------------

function modeChoisi() {
  return document.querySelector('input[name="mode"]:checked').value;
}

function choisirSens(sens) {
  etat.sens = sens;
  document.querySelectorAll(".sens button").forEach((b) => b.classList.toggle("actif", b.dataset.sens === sens));
  const bouton = $("o-envoyer");
  bouton.className = `envoyer ${sens}`;
  bouton.textContent = sens === "achat" ? "Acheter au marché" : "Vendre au marché";
  estimer();
}

function estimer() {
  const q = valeurChamp("o-quantite");
  const stop = valeurChamp("o-stop");
  const objectif = valeurChamp("o-objectif");
  if (!q || !etat.prix) { $("o-estimation").textContent = ""; return; }
  const morceaux = [`Valeur ≈ ${nombre(q * etat.prix)}`];
  if (stop) morceaux.push(`perte au stop ≈ ${nombre(q * Math.abs(etat.prix - stop))}`);
  if (objectif) morceaux.push(`gain à l'objectif ≈ ${nombre(q * Math.abs(objectif - etat.prix))}`);
  if (etat.compte) morceaux.push(`${nombre((q * etat.prix / etat.compte.valeur) * 100, 1)} % du compte`);
  $("o-estimation").textContent = morceaux.join(" · ");
}

function incoherenceStops(sens, prix, stop, objectif) {
  if (!prix) return null;
  if (stop && sens === "achat" && stop >= prix) return "À l'achat, le stop doit être sous le cours.";
  if (stop && sens === "vente" && stop <= prix) return "À la vente, le stop doit être au-dessus du cours.";
  if (objectif && sens === "achat" && objectif <= prix) return "À l'achat, l'objectif doit être au-dessus du cours.";
  if (objectif && sens === "vente" && objectif >= prix) return "À la vente, l'objectif doit être sous le cours.";
  return null;
}

async function soumettreOrdre(evenement) {
  evenement.preventDefault();
  if (!etat.courant) return notifier("Choisissez d'abord un instrument.", "erreur");
  const mode = modeChoisi();
  const ordre = {
    mode,
    marche: etat.courant.marche,
    symbole: etat.courant.symbole,
    sens: etat.sens,
    quantite: valeurChamp("o-quantite"),
    stop: valeurChamp("o-stop"),
    objectif: valeurChamp("o-objectif"),
    note: $("o-note").value.trim(),
  };
  if (!ordre.quantite || ordre.quantite <= 0) return notifier("Quantité invalide.", "erreur");
  const probleme = incoherenceStops(ordre.sens, etat.prix, ordre.stop, ordre.objectif);
  if (probleme) return notifier(probleme, "erreur");

  const reel = mode === "reel";
  $("c-titre").textContent = reel ? "Confirmer l'ordre RÉEL" : "Confirmer l'ordre papier";
  $("c-resume").innerHTML = `<dl>
    <dt>Instrument</dt><dd>${esc(ordre.symbole)} (${esc(NOMS_MARCHES[ordre.marche])})</dd>
    <dt>Sens</dt><dd class="${ordre.sens === "achat" ? "hausse" : "baisse"}">${ordre.sens === "achat" ? "Achat" : "Vente"} au marché</dd>
    <dt>Quantité</dt><dd>${quantite(ordre.quantite)}</dd>
    <dt>Dernier cours</dt><dd>${cours(etat.prix)}</dd>
    <dt>Valeur estimée</dt><dd>${nombre(ordre.quantite * (etat.prix || 0))}</dd>
    <dt>Stop</dt><dd>${ordre.stop ? cours(ordre.stop) : '<span class="baisse">aucun</span>'}</dd>
    <dt>Objectif</dt><dd>${cours(ordre.objectif)}</dd>
    ${reel ? `<dt>Plateforme</dt><dd class="baisse">${esc(etat.config.plateforme_crypto)} — argent réel</dd>` : ""}
  </dl>${reel ? "" : '<p class="discret">Exécution simulée au dernier cours connu, frais inclus.</p>'}`;
  $("c-mot-label").hidden = !reel;
  $("c-mot").textContent = etat.config.mot_de_confirmation;
  $("c-mot-saisie").value = "";
  $("confirmation").returnValue = "";
  $("confirmation").showModal();
  $("confirmation").addEventListener("close", async () => {
    if ($("confirmation").returnValue !== "valider") return;
    if (reel) ordre.confirmation = $("c-mot-saisie").value.trim();
    try {
      const r = await api("/api/ordres", { method: "POST", body: ordre });
      const pnl = r.pnl_realise ? ` · P&L réalisé ${signe(r.pnl_realise)}` : "";
      notifier(`Ordre ${reel ? "RÉEL" : "papier"} exécuté : ${ordre.sens} ${quantite(ordre.quantite)} ${ordre.symbole} à ${cours(r.prix)}${pnl}`, "succes");
      for (const id of ["o-quantite", "o-stop", "o-objectif", "o-note"]) $(id).value = "";
      $("r-resultat").innerHTML = "";
      estimer();
      await Promise.all([chargerCompte(), chargerJournal()]);
      if (reel) chargerSoldesReels();
    } catch (e) {
      notifier(e.message, "erreur", 10000);
    }
  }, { once: true });
}

function preparerCloture(marche, symbole) {
  const p = etat.compte.positions.find((x) => x.marche === marche && x.symbole === symbole);
  if (!p) return;
  if (!etat.courant || etat.courant.marche !== marche || etat.courant.symbole !== symbole) {
    if (!etat.favoris.some((f) => f.marche === marche && f.symbole === symbole)) {
      etat.favoris.push({ marche, symbole, libelle: "" });
    }
    selectionner(marche, symbole);
  }
  document.querySelector('input[name="mode"][value="papier"]').checked = true;
  choisirSens(p.quantite > 0 ? "vente" : "achat");
  $("o-quantite").value = Math.abs(p.quantite);
  $("o-stop").value = "";
  $("o-objectif").value = "";
  $("o-note").focus();
  estimer();
  notifier("Ticket de clôture prérempli. Relisez-le puis envoyez-le vous-même.");
}

// --- calculateur de risque -------------------------------------------------

async function calculerRisque(evenement) {
  evenement.preventDefault();
  const demande = {
    capital: valeurChamp("r-capital"),
    risque_pct: valeurChamp("r-pct"),
    entree: valeurChamp("r-entree"),
    stop: valeurChamp("o-stop"),
    objectif: valeurChamp("o-objectif"),
    sens: etat.sens,
    pas_quantite: valeurChamp("r-pas") || 0,
  };
  if (!demande.stop) return notifier("Renseignez le stop dans le ticket d'ordre : c'est lui qui fixe la taille.", "erreur");
  try {
    const r = await api("/api/risque", { method: "POST", body: demande });
    $("r-resultat").innerHTML = `<dl>
      <dt>Quantité</dt><dd><strong>${quantite(r.quantite)}</strong></dd>
      <dt>Perte si stop touché</dt><dd class="baisse">${nombre(r.risque_montant)} / ${nombre(r.risque_max)} max</dd>
      <dt>Distance du stop</dt><dd>${nombre(r.ecart_stop_pct, 2)} %</dd>
      <dt>Valeur de la position</dt><dd>${nombre(r.valeur_position)}</dd>
      <dt>Levier</dt><dd class="${r.levier > 1 ? "baisse" : ""}">${nombre(r.levier)}×</dd>
      ${r.ratio_rendement_risque !== null ? `<dt>Rendement / risque</dt><dd class="${r.ratio_rendement_risque >= 2 ? "hausse" : r.ratio_rendement_risque < 1 ? "baisse" : ""}">${nombre(r.ratio_rendement_risque)}</dd>
      <dt>Gain à l'objectif</dt><dd class="hausse">${nombre(r.gain_potentiel)}</dd>` : ""}
    </dl>
    <button type="button" class="secondaire-btn" id="r-reporter">Reporter la quantité dans le ticket</button>`;
    $("r-reporter").addEventListener("click", () => { $("o-quantite").value = r.quantite; estimer(); });
  } catch (e) {
    $("r-resultat").innerHTML = "";
    notifier(e.message, "erreur");
  }
}

// --- IA locale ---------------------------------------------------------------

async function lancerAnalyse() {
  if (!etat.courant) return notifier("Choisissez d'abord un instrument.", "erreur");
  const bouton = $("ia-lancer");
  bouton.disabled = true;
  bouton.textContent = "Analyse en cours… (jusqu'à une minute)";
  $("ia-resultat").innerHTML = "";
  try {
    const r = await api("/api/analyse", { method: "POST", body: { marche: etat.courant.marche, symbole: etat.courant.symbole, unite: etat.unite } });
    $("ia-resultat").innerHTML = `<div class="modele">${esc(r.modele)} · ${esc(etat.courant.symbole)} · ${esc(NOMS_UNITES[etat.unite])}</div>${esc(r.analyse)}`;
  } catch (e) {
    $("ia-resultat").innerHTML = `<p class="baisse">${esc(e.message)}</p>`;
  } finally {
    bouton.disabled = false;
    bouton.textContent = "Analyser l'instrument affiché";
  }
}

// --- démarrage ---------------------------------------------------------------

function brancherEvenements() {
  $("filtre").addEventListener("input", afficherFavoris);
  $("favoris").addEventListener("click", async (e) => {
    const ligne = e.target.closest(".favori");
    if (!ligne) return;
    const { marche, symbole } = ligne.dataset;
    if (e.target.dataset.retirer) {
      await api(`/api/favoris/${encodeURIComponent(marche)}/${encodeURIComponent(symbole)}`, { method: "DELETE" });
      return chargerFavoris();
    }
    selectionner(marche, symbole);
  });
  $("form-favori").addEventListener("submit", async (e) => {
    e.preventDefault();
    const favori = { marche: $("fav-marche").value, symbole: $("fav-symbole").value.trim().toUpperCase(), libelle: $("fav-libelle").value.trim() };
    try {
      await api("/api/favoris", { method: "POST", body: favori });
      $("fav-symbole").value = "";
      $("fav-libelle").value = "";
      await chargerFavoris();
      selectionner(favori.marche, favori.symbole);
    } catch (err) { notifier(err.message, "erreur"); }
  });

  $("unites").innerHTML = etat.config.unites.map((u) => `<button data-unite="${u}" class="${u === etat.unite ? "actif" : ""}">${NOMS_UNITES[u] || u}</button>`).join("");
  $("unites").addEventListener("click", (e) => {
    const u = e.target.dataset.unite;
    if (!u) return;
    etat.unite = u;
    localStorage.setItem("unite", u);
    document.querySelectorAll("#unites button").forEach((b) => b.classList.toggle("actif", b.dataset.unite === u));
    chargerGraphique(true);
  });

  try {
    const choix = JSON.parse(localStorage.getItem("indicateurs") || "{}");
    document.querySelectorAll("[data-ind]").forEach((c) => { if (c.dataset.ind in choix) c.checked = choix[c.dataset.ind]; });
  } catch { /* préférences illisibles : on garde les valeurs par défaut */ }
  $("options-indicateurs").addEventListener("change", appliquerVisibilite);

  document.querySelectorAll(".onglet").forEach((o) => o.addEventListener("click", () => {
    document.querySelectorAll(".onglet").forEach((x) => x.classList.toggle("actif", x === o));
    document.querySelectorAll(".page-onglet").forEach((p) => p.classList.toggle("actif", p.id === `p-${o.dataset.onglet}`));
    if (o.dataset.onglet === "reel") chargerSoldesReels();
  }));
  $("p-positions").addEventListener("click", (e) => {
    const aller = e.target.closest("[data-aller]");
    const cloturer = e.target.closest("[data-cloturer]");
    if (aller) {
      e.preventDefault();
      const [m, s] = aller.dataset.aller.split("|");
      selectionner(m, s);
    }
    if (cloturer) {
      const [m, s] = cloturer.dataset.cloturer.split("|");
      preparerCloture(m, s);
    }
  });
  $("export-csv").addEventListener("click", exporterCsv);

  $("form-alerte").addEventListener("submit", async (e) => {
    e.preventDefault();
    if (!etat.courant) return notifier("Choisissez d'abord un instrument.", "erreur");
    try {
      await api("/api/alertes", { method: "POST", body: {
        marche: etat.courant.marche, symbole: etat.courant.symbole,
        condition: $("alerte-condition").value, prix: valeurChamp("alerte-prix"), note: $("alerte-note").value.trim(),
      } });
      $("alerte-prix").value = "";
      $("alerte-note").value = "";
      chargerAlertes();
      if ("Notification" in window && Notification.permission === "default") Notification.requestPermission();
    } catch (err) { notifier(err.message, "erreur"); }
  });
  $("alertes").addEventListener("click", async (e) => {
    const id = e.target.dataset.supprimerAlerte;
    if (!id) return;
    await api(`/api/alertes/${id}`, { method: "DELETE" });
    chargerAlertes();
  });

  document.querySelectorAll(".sens button").forEach((b) => b.addEventListener("click", () => choisirSens(b.dataset.sens)));
  for (const id of ["o-quantite", "o-stop", "o-objectif"]) {
    $(id).addEventListener("input", () => { estimer(); tracerLignesPrix(); });
  }
  $("ticket").addEventListener("submit", soumettreOrdre);
  $("calc").addEventListener("submit", calculerRisque);
  $("ia-lancer").addEventListener("click", lancerAnalyse);
}

async function demarrer() {
  if (!LC) {
    document.body.innerHTML = "<p style='padding:24px'>Impossible de charger la bibliothèque de graphiques (static/vendor). Rechargez la page.</p>";
    return;
  }
  etat.config = await api("/api/etat");
  if (!etat.config.unites.includes(etat.unite)) etat.unite = "1d";
  if (etat.config.reel_disponible) {
    $("badge-reel").textContent = `RÉEL : ${etat.config.plateforme_crypto}`;
    $("badge-reel").classList.add("reel-actif");
    $("onglet-reel").hidden = false;
  } else {
    $("badge-reel").title = "Voir trading/README.md pour activer le mode réel (crypto)";
  }
  creerGraphiques();
  brancherEvenements();
  appliquerVisibilite();
  await Promise.all([chargerFavoris(), chargerCompte(), chargerJournal(), chargerAlertes()]);

  let depart = null;
  try { depart = JSON.parse(localStorage.getItem("courant") || "null"); } catch { /* ignoré */ }
  const existe = depart && etat.favoris.some((f) => f.marche === depart.marche && f.symbole === depart.symbole);
  const premier = existe ? depart : etat.favoris[0];
  if (premier) selectionner(premier.marche, premier.symbole);

  // Rafraîchissement de l'affichage. Rien d'autre : aucun ordre automatique.
  setInterval(() => chargerGraphique(false), 30_000);
  setInterval(chargerCompte, 30_000);
  setInterval(verifierAlertes, 60_000);
  verifierAlertes();
}

demarrer().catch((e) => notifier(e.message, "erreur", 15000));
