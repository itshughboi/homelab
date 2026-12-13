// Bookmarks as a slide-out side panel, so the page itself stays about the lab.
// A small "Bookmarks" button (bottom right) opens it; the button again, Esc, or a click outside
// closes it. The panel itself is Homepage's own #bookmarks block, moved and styled by custom.css
// (body.bm-open). If this script ever fails to load, the bookmarks stay hidden off-screen: delete
// the "Bookmarks panel" section of custom.css to get them back at the bottom of the page.
(function () {
  function setup() {
    if (document.getElementById("bm-toggle")) return;
    const btn = document.createElement("button");
    btn.id = "bm-toggle";
    btn.type = "button";
    btn.setAttribute("aria-label", "Bookmarks");
    btn.innerHTML =
      '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" ' +
      'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/></svg>' +
      "<span>Bookmarks</span>";
    btn.addEventListener("click", function (e) {
      e.stopPropagation();
      document.body.classList.toggle("bm-open");
    });
    document.body.appendChild(btn);

    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") document.body.classList.remove("bm-open");
    });
    document.addEventListener("click", function (e) {
      const panel = document.getElementById("bookmarks");
      if (document.body.classList.contains("bm-open") && panel && !panel.contains(e.target)) {
        document.body.classList.remove("bm-open");
      }
    });
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", setup);
  else setup();
})();

// Top-bar tiles open their Grafana dashboard (or Longhorn's UI for the storage tiles).
// Homepage re-renders these tiles every few seconds, so one click handler on the page reads the
// clicked tile's label instead of attaching handlers to the tiles themselves.
(function () {
  const G = "https://grafana.talos.hughboi.cc/d/";
  const nodeIP = { cp1: "10.10.10.51", cp2: "10.10.10.52", cp3: "10.10.10.53", w1: "10.10.10.61", w2: "10.10.10.62" };
  function target(tile) {
    const k8s = tile.closest(".information-widget-kubernetes > .flex-row > div");
    if (k8s) {
      const name = (k8s.querySelector(".pt-1.text-center") || {}).textContent || "";
      if (name.trim() === "cluster") return G + "efa86fd1d0c121a26444b636a3f509a8"; // Compute Resources / Cluster
      const ip = nodeIP[name.trim()];
      if (ip) return G + "7d57716318ee0dddbac5a7f451fb7753?var-instance=" + ip + ":9100"; // Node Exporter / Nodes
    }
    if (tile.closest(".information-widget-longhorn-node")) return "https://longhorn.talos.hughboi.cc/#/node";
    return null;
  }
  document.addEventListener("click", function (e) {
    const url = target(e.target);
    if (url) window.open(url, "_blank", "noopener");
  });
})();

// ---------------------------------------------------------------------------------------------
// Host matrix (above the cluster matrix): the same panel as the top bar on the retired Docker
// Homepage (apps/docker/_sunset/homepage/config/custom.js): the hosts outside the cluster as columns, CPU / MEM /
// DISK as rows, firing alerts on the right, and a "proxmox" column first (all four Proxmox hosts
// together) so both panels have seven columns that line up. Their numbers are in the central Prometheus on the
// monitor VM, which only the Homepage server may query: the requests go through Homepage's own
// widget proxy, using the Unifi tile's widget (its url is that Prometheus, metrics.hughboi.cc). So
// the "Unifi" tile (group "Athena · monitor · unifi") has to keep its prometheusmetric widget.
// One query per metric for all hosts at once. Styling: custom.css, "CLUSTER MATRIX" (#hl-hosts).
(function () {
  const HOSTS = [["dock-prod", "docker"], ["athena", "mgmt"], ["pve-srv-1", "pve"], ["pve-srv-2", "pve"], ["pve-srv-3", "pve"], ["pve-srv-4", "pve"]];
  const SEL = '{instance=~"' + HOSTS.map((h) => h[0]).join("|") + '"';
  const PVE = '{instance=~"' + HOSTS.filter((h) => h[1] === "pve").map((h) => h[0]).join("|") + '"';
  const Q = {
    cpu: "100 * (1 - avg by (instance) (rate(node_cpu_seconds_total" + SEL + ',mode="idle"}[2m])))',
    mem: "100 * (1 - max by (instance) (node_memory_MemAvailable_bytes" + SEL + "}) / max by (instance) (node_memory_MemTotal_bytes" + SEL + "}))",
    disk: "100 * (1 - max by (instance) (node_filesystem_avail_bytes" + SEL + ',mountpoint="/"}) / max by (instance) (node_filesystem_size_bytes' + SEL + ',mountpoint="/"}))',
    up: "max by (instance) (up" + SEL + ',job="node"})',
    alerts: 'count(ALERTS{alertstate="firing",alertname!~"Watchdog|InfoInhibitor"}) or vector(0)',
    critical: 'count(ALERTS{alertstate="firing",severity="critical"}) or vector(0)',
    // "proxmox": all four Proxmox hosts together, the counterpart of the cluster matrix's "cluster"
    pvecpu: '100 * (1 - sum(rate(node_cpu_seconds_total' + PVE + ',mode="idle"}[2m])) / sum(rate(node_cpu_seconds_total' + PVE + '}[2m])))',
    pvemem: "100 * (1 - sum(node_memory_MemAvailable_bytes" + PVE + "}) / sum(node_memory_MemTotal_bytes" + PVE + "}))",
    pvedisk: "100 * (1 - sum(node_filesystem_avail_bytes" + PVE + ',mountpoint="/"}) / sum(node_filesystem_size_bytes' + PVE + ',mountpoint="/"}))',
  };
  const GRAFANA = "https://grafana.hughboi.cc", ALERTS_URL = "http://10.10.10.12:9090/alerts";
  // group/service of the Unifi tile in services.yaml
  const PROXY = "/api/services/proxy?group=" + encodeURIComponent("Athena · monitor · unifi") + "&service=Unifi&index=0&endpoint=query&query=";
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const pct = (v) => Math.max(0, Math.min(100, Math.round(v))) + "%";
  // one query -> {instance: number}; null when the proxy or Prometheus did not answer
  const prom = (q) => fetch(PROXY + encodeURIComponent(JSON.stringify({ query: q })))
    .then((r) => (r.ok ? r.json() : null))
    .then((j) => { if (!j || !j.data || !Array.isArray(j.data.result)) return null; const out = {};
      j.data.result.forEach((s) => { out[(s.metric && s.metric.instance) || "_"] = parseFloat(s.value[1]); }); return out; })
    .catch(() => null);

  function metric(value, title, disk) {
    const c = el("div", "hlm-cell" + (disk ? " hlm-disk" : "") + (value >= 90 ? " hlm-hot" : ""));
    if (value === undefined) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "…")); return c; } // still loading
    if (value == null || isNaN(value)) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "none")); return c; }
    const bar = el("div", "hlm-bar"); const fill = el("i"); fill.style.width = pct(value); bar.appendChild(fill);
    c.appendChild(bar); c.appendChild(el("span", "hlm-val", pct(value))); c.title = title;
    return c;
  }
  // d = null: the placeholder drawn at once, "…" everywhere.
  function render(d) {
    const root = el("section"); root.id = "hl-hosts"; root.setAttribute("aria-label", "Host resources");
    const grid = el("div", "hlm-grid");
    ["", "CPU", "MEM", "DISK"].forEach((t) => grid.appendChild(el("div", "hlm-label", t)));
    const v = (k, name) => (d ? (d[k] ? (d[k][name] == null ? null : d[k][name]) : null) : undefined);
    // First column: the Proxmox hosts together, lined up with "cluster" in the panel below.
    const pa = el("a", "hlm-name", "proxmox"); pa.href = GRAFANA; pa.target = "_blank"; pa.rel = "noopener";
    [pa, metric(v("pvecpu", "_"), "all four Proxmox hosts: CPU, 2 minute average"), metric(v("pvemem", "_"), "all four Proxmox hosts: memory in use"),
      metric(v("pvedisk", "_"), "all four Proxmox hosts: root disks used", true)]
      .forEach((c) => { c.classList.add("hlm-r-cluster"); grid.appendChild(c); });
    HOSTS.forEach(([name, role]) => {
      const down = d && d.up && d.up[name] === 0;
      const a = el("a", "hlm-name" + (down ? " hlm-down" : ""), name + (down ? " (down)" : ""));
      a.href = GRAFANA; a.target = "_blank"; a.rel = "noopener";
      [a, metric(v("cpu", name), "CPU, 2 minute average"), metric(v("mem", name), "memory in use"), metric(v("disk", name), "root disk used", true)]
        .forEach((c) => { c.classList.add("hlm-r-" + role); grid.appendChild(c); });
    });
    root.appendChild(grid);
    const side = el("a", "hlm-pool"); side.href = ALERTS_URL; side.target = "_blank"; side.rel = "noopener";
    side.appendChild(el("span", "hlm-pool-label", "ALERTS"));
    const n = d && d.alerts && d.alerts._ != null ? d.alerts._ : null, crit = d && d.critical && d.critical._ != null ? d.critical._ : 0;
    const big = el("span", "hlm-pool-big" + (n === 0 ? " hlm-ok" : ""), !d ? "…" : n == null ? "?" : String(n)); big.appendChild(el("small", null, " firing"));
    side.appendChild(big);
    side.appendChild(el("span", "hlm-pool-sub", !d ? "" : n == null ? "no answer from Prometheus" : crit > 0 ? crit + " critical" : n === 0 ? "all quiet" : "none critical"));
    root.appendChild(side);
    return root;
  }
  // Above the cluster matrix if that is already there, else above the (hidden) built-in top bar.
  function put(fresh) {
    const old = document.getElementById("hl-hosts");
    if (old && old.isConnected) { old.replaceWith(fresh); return; }
    const below = document.getElementById("hl-matrix") || document.getElementById("information-widgets");
    if (below) below.parentNode.insertBefore(fresh, below);
  }
  async function tick() {
    try {
      const keys = Object.keys(Q), vals = await Promise.all(keys.map((k) => prom(Q[k])));
      const d = {}; keys.forEach((k, i) => { d[k] = vals[i]; });
      if (!d.cpu) return; // no data: keep the last good panel (or the placeholder)
      put(render(d));
    } catch (e) { console.warn("[host matrix] not drawn:", e); }
  }
  function start() { put(render(null)); tick(); setInterval(tick, 30000); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();

// ---------------------------------------------------------------------------------------------
// Cluster matrix (top of the page): nodes as columns, CPU / MEM / DISK as rows, Longhorn pool on
// the right. Replaces the built-in kubernetes + longhorn tiles (custom.css hides them; they stay
// in widgets.yaml). Reads the same two Homepage API routes those tiles use, so the numbers are
// identical. On a phone the same cells flip to one row per node (custom.css, "CLUSTER MATRIX").
(function () {
  const REPLICAS = 2; // Longhorn defaultReplicaCount (platform/longhorn/values.yaml): usable = schedulable / REPLICAS
  const G = "https://grafana.talos.hughboi.cc/d/";
  const nodeIP = { cp1: "10.10.10.51", cp2: "10.10.10.52", cp3: "10.10.10.53", w1: "10.10.10.61", w2: "10.10.10.62", w3: "10.10.10.63" };
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const pct = (v) => Math.max(0, Math.min(100, Math.round(v))) + "%";
  const gib = (b) => { const g = b / 1073741824; return (g >= 100 ? Math.round(g) : g.toFixed(1)) + " GiB"; };
  const role = (name) => (name === "cluster" ? "cluster" : /^cp/.test(name) ? "cp" : "worker");

  function metric(value, title, disk) {
    const c = el("div", "hlm-cell" + (disk ? " hlm-disk" : "") + (value >= 90 ? " hlm-hot" : ""));
    if (value === undefined) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "…")); return c; } // still loading
    if (value == null || isNaN(value)) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "none")); return c; }
    const bar = el("div", "hlm-bar"); const fill = el("i"); fill.style.width = pct(value); bar.appendChild(fill);
    c.appendChild(bar); c.appendChild(el("span", "hlm-val", pct(value))); c.title = title;
    return c;
  }
  function column(name, cpu, mem, diskPct, titles, ready) {
    const r = role(name), out = [];
    const a = el("a", "hlm-name hlm-" + r + (ready === false ? " hlm-down" : ""), name + (ready === false ? " (down)" : ""));
    a.href = name === "cluster" ? G + "efa86fd1d0c121a26444b636a3f509a8"
      : nodeIP[name] ? G + "7d57716318ee0dddbac5a7f451fb7753?var-instance=" + nodeIP[name] + ":9100" : G;
    a.target = "_blank"; a.rel = "noopener";
    out.push(a, metric(cpu, titles[0]), metric(mem, titles[1]), metric(diskPct, titles[2], true));
    out.forEach((c) => c.classList.add("hlm-r-" + r));
    return out;
  }
  function render(k, l) {
    const root = el("section"); root.id = "hl-matrix"; root.setAttribute("aria-label", "Cluster resources");
    const grid = el("div", "hlm-grid");
    ["", "CPU", "MEM", "DISK"].forEach((t) => grid.appendChild(el("div", "hlm-label", t)));
    const disks = {}; ((l && l.nodes) || []).forEach((n) => { disks[n.id] = n; });
    const used = (d) => (d && d.maximum ? (1 - d.available / d.maximum) * 100 : null);
    const dt = (d) => (d ? gib(d.available) + " free of " + gib(d.maximum) + " on this disk" : "");
    // A node that is down (or has no metrics yet) comes without cpu/memory numbers: it still gets
    // its column, marked down, with "none" in the cells. One bad node must not hide the whole panel.
    const num = (o, key) => (o && typeof o[key] === "number" ? o[key] : null);
    const cores = (c) => (num(c, "load") == null ? "" : c.load.toFixed(2) + " of " + c.total + " cores");
    const memt = (m) => (num(m, "used") == null ? "" : gib(m.used) + " of " + gib(m.total));
    const cl = k.cluster || {};
    column("cluster", num(cl.cpu, "percent"), num(cl.memory, "percent"), used(disks.total), [
      cores(cl.cpu), memt(cl.memory),
      disks.total ? gib(disks.total.available) + " free of " + gib(disks.total.maximum) + " raw, all disks" : ""]).forEach((c) => grid.appendChild(c));
    (k.nodes || []).forEach((n) => {
      const noData = num(n.cpu, "percent") == null && num(n.memory, "percent") == null;
      column(n.name, num(n.cpu, "percent"), num(n.memory, "percent"), used(disks[n.name]),
        [cores(n.cpu), memt(n.memory), dt(disks[n.name])], n.ready === false || noData ? false : n.ready)
        .forEach((c) => grid.appendChild(c));
    });
    root.appendChild(grid);

    const pool = el("a", "hlm-pool"); pool.href = "https://longhorn.talos.hughboi.cc/#/node"; pool.target = "_blank"; pool.rel = "noopener";
    pool.appendChild(el("span", "hlm-pool-label", "LONGHORN POOL"));
    if (disks.total) {
      // Usable for new data: what Longhorn can still schedule on each disk (free minus its reserve),
      // divided by the replica count, because every volume is stored REPLICAS times.
      let free = 0, total = 0;
      Object.keys(disks).forEach((id) => { if (id === "total") return; const d = disks[id];
        free += Math.max(0, d.available - d.reserved); total += Math.max(0, d.maximum - d.reserved); });
      const big = el("span", "hlm-pool-big", gib(free / REPLICAS)); big.appendChild(el("small", null, " usable free"));
      pool.appendChild(big);
      pool.appendChild(el("span", "hlm-pool-sub", "of " + gib(total / REPLICAS) + ", " + REPLICAS + " copies of every volume"));
      pool.title = "Raw: " + gib(disks.total.available) + " free of " + gib(disks.total.maximum) + " across all disks, " + gib(disks.total.reserved) + " held in reserve";
    } else pool.appendChild(el("span", "hlm-pool-sub", "no data"));
    pool.appendChild(el("span", "hlm-clock", new Date().toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })));
    root.appendChild(pool);
    return root;
  }
  // Drawn at once with "…" in every cell, so the page never shows the built-in tiles (custom.css
  // hides them from the first paint) and nothing jumps when the numbers arrive.
  function placeholder() {
    const root = el("section"); root.id = "hl-matrix"; root.setAttribute("aria-label", "Cluster resources");
    const grid = el("div", "hlm-grid");
    ["", "CPU", "MEM", "DISK"].forEach((t) => grid.appendChild(el("div", "hlm-label", t)));
    ["cluster"].concat(Object.keys(nodeIP)).forEach((n) => column(n, undefined, undefined, undefined, ["", "", ""]).forEach((c) => grid.appendChild(c)));
    root.appendChild(grid);
    const pool = el("a", "hlm-pool"); pool.appendChild(el("span", "hlm-pool-label", "LONGHORN POOL")); pool.appendChild(el("span", "hlm-pool-sub", "…"));
    root.appendChild(pool);
    return root;
  }
  function put(fresh) {
    const iw = document.getElementById("information-widgets"), old = document.getElementById("hl-matrix");
    if (old && old.isConnected) old.replaceWith(fresh); else if (iw) iw.parentNode.insertBefore(fresh, iw);
  }
  let misses = 0;
  async function tick() {
    if (!document.getElementById("information-widgets")) return;
    try {
      const [k, l] = await Promise.all(["kubernetes", "longhorn"].map((w) =>
        fetch("/api/widgets/" + w).then((r) => (r.ok ? r.json() : null)).catch(() => null)));
      if (!k || !Array.isArray(k.nodes)) throw new Error("no answer from /api/widgets/kubernetes");
      misses = 0; put(render(k, l));
    } catch (e) {
      // Three misses in a row and no numbers yet: give the built-in tiles back (custom.css shows
      // them again with body.hlm-fallback) rather than a panel full of "…".
      if (++misses >= 3 && !document.querySelector("#hl-matrix .hlm-bar")) document.body.classList.add("hlm-fallback");
      console.warn("[matrix] not drawn:", e);
    }
  }
  function start() { put(placeholder()); tick(); setInterval(tick, 10000); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();

// =============================================================================================
// THE MIX (homepage-test): the "Final 3 · the mix" design from the dashboard design canvas.
// Draws its own page, #mix: header (date, weather, search hint, alert bell), a status rail on the
// left (overall health with six scored chips, the firing alerts, storage bars, last good backup)
// and on the right the host matrix (Proxmox / Talos, flips every 8 s) and the rack: each Proxmox
// host with its VMs, the apps inside each VM, and the Talos cluster with its apps.
// Homepage's own groups stay configured underneath as the fallback: body.mix-on hides them only
// once this has drawn, so if the script fails the page still shows the tiles.
// Numbers come through Homepage's own widget proxy, so the browser never talks to Prometheus:
//   central Prometheus (monitor VM)  -> the Unifi tile's widget      (CENTRAL below)
//   cluster Prometheus (Talos)       -> the Synology tile's widget   (TALOS)
//   TrueNAS pools, PBS datastores    -> their own tiles' widgets
// So those tiles must keep their widgets, and the group names here must match services.yaml.
// Styling: custom.css, "THE MIX".
// =============================================================================================
(function () {
  const CENTRAL = ["Athena · monitor · unifi", "Unifi", 0];
  const TALOS = ["Storage", "Synology", 0];
  const TRUENAS = ["Storage", "TrueNAS", 0];
  const PBS = ["Storage", "PBS", 0];
  const ALERTMANAGER = "https://alertmanager.hughboi.cc";
  const WEATHER = { lat: 40.7608, lon: -111.891, tz: "America/Denver" };
  // Which app tiles sit inside which VM; everything in the two Talos groups goes in the cluster card.
  const VM_APPS = {
    "dock-prod": ["Vaultwarden", "Paperless-ngx", "Immich", "Eros", "Jellyfin", "Pocket ID", "Hoarder", "YT Archive", "Ntfy", "File Quantum"],
    athena: ["Gitea", "Semaphore"],
    monitor: ["Uptime"],
    unifi: ["Unifi"],
  };
  const TALOS_GROUPS = ["Talos · apps", "Talos · platform"];   // apps first, as in the mockup
  const VM_ROLE = { "dock-prod": "Traefik · Docker apps", athena: "Git · deploys · DNS", monitor: "metrics · logs", unifi: "UniFi OS Server",
    truenas: "NAS", pbs: "backups", runner: "CI runner", "tailscale-gateway": "Tailscale" };
  const VM_ORDER = ["dock-prod", "athena", "monitor", "unifi", "truenas", "pbs", "runner", "tailscale-gateway"];
  const HOSTS = ["pve-srv-1", "pve-srv-2", "pve-srv-3", "pve-srv-4"];
  const HOST_IP = { "pve-srv-1": "10.10.10.1", "pve-srv-2": "10.10.10.2", "pve-srv-3": "10.10.10.3", "pve-srv-4": "10.10.10.4" };
  const MATRIX_PVE = ["pve-srv-1", "pve-srv-2", "pve-srv-3", "pve-srv-4", "dock-prod", "athena", "monitor"];

  // ---- helpers ------------------------------------------------------------------------------
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const add = (p, ...kids) => { kids.forEach((k) => k && p.appendChild(k)); return p; };
  const link = (cls, href, text) => { const a = el("a", cls, text); if (href) { a.href = href; a.target = "_blank"; a.rel = "noopener"; } return a; };
  const num = (v) => (typeof v === "number" && isFinite(v) ? v : null);
  const tone = (p) => (p == null ? "" : p >= 90 ? "bad" : p >= 80 ? "warn" : "");
  const ago = (s) => { if (s == null) return "never"; s = Math.max(0, s); const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60);
    return d ? d + "d " + h + "h" : h ? h + "h " + m + "m" : m + "m"; };
  const up = (s) => (s == null ? "?" : s >= 86400 ? Math.floor(s / 86400) + "d" : s >= 3600 ? Math.floor(s / 3600) + "h" : Math.floor(s / 60) + "m");
  const bytes = (b) => { if (b == null) return "?"; const u = ["B", "KiB", "MiB", "GiB", "TiB"]; let i = 0; while (b >= 1024 && i < 4) { b /= 1024; i++; } return (b >= 100 ? Math.round(b) : b.toFixed(1)) + " " + u[i]; };
  const rate = (bps) => (bps == null ? "?" : bps >= 1e9 ? (bps / 1e9).toFixed(1) + " Gb/s" : bps >= 1e6 ? Math.round(bps / 1e6) + " Mb/s" : Math.round(bps / 1e3) + " kb/s");
  const ABBR = { Vaultwarden: "VW", "Paperless-ngx": "PL", Jellyfin: "JF", "YT Archive": "YT", "File Quantum": "FQ", "Pocket ID": "PI", Unifi: "UF", Gitea: "GT", "Argo CD": "AR", Headlamp: "HL", Grafana: "GF", Hubble: "HB", Adguard: "AG", "cert-manager": "CM", ExternalDNS: "ED", Romm: "RM", SearXNG: "SX", Syncthing: "ST", ezBookKeeping: "EZ", Nodes: "NE", Hoarder: "HO" };
  const abbr = (n) => { if (ABBR[n]) return ABBR[n]; const w = n.replace(/[^A-Za-z0-9 ]/g, " ").trim().split(/\s+/); return (w.length > 1 ? w[0][0] + w[1][0] : n.replace(/[^A-Za-z]/g, "").slice(0, 2)).toUpperCase(); };
  const proxy = (t, endpoint) => "/api/services/proxy?group=" + encodeURIComponent(t[0]) + "&service=" + encodeURIComponent(t[1]) + "&index=" + t[2] + "&endpoint=" + endpoint;
  const getJSON = (u) => fetch(u).then((r) => (r.ok ? r.json() : null)).catch(() => null);
  // One PromQL query -> [{m: labels, v: number}], or null when nothing answered.
  const prom = (t, q) => getJSON(proxy(t, "query") + "&query=" + encodeURIComponent(JSON.stringify({ query: q })))
    .then((j) => (j && j.data && Array.isArray(j.data.result) ? j.data.result.map((s) => ({ m: s.metric || {}, v: parseFloat(s.value[1]) })) : null));
  const by = (rows, key) => { const o = {}; (rows || []).forEach((r) => { o[r.m[key] || "_"] = r.v; }); return o; };
  const one = (rows) => (rows && rows.length ? rows[0].v : null);

  function bar(p, cls) { const b = el("div", "mx-bar " + (cls || "")); const i = el("i", tone(p)); i.style.width = Math.max(0, Math.min(100, p || 0)) + "%"; b.appendChild(i); return b; }
  function mini(label, p) { // "cpu 10%" over a thin bar
    const w = el("div", "mx-mini"); const t = el("span", "mx-mini-t"); t.append(label + " "); add(t, el("b", tone(p), p == null ? "?" : Math.round(p) + "%"));
    return add(w, t, bar(p, "thin"));
  }

  // ---- data ---------------------------------------------------------------------------------
  const D = { svc: {}, mon: {} };
  // Where an alert is, in words: a host, container or backup by name; a Talos node by its name, not its address.
  const NODE_BY_IP = { "10.10.30.51": "cp1", "10.10.30.52": "cp2", "10.10.30.53": "cp3", "10.10.30.61": "w1", "10.10.30.62": "w2", "10.10.30.63": "w3" };
  function where_(m) {
    const inst = m.instance ? (NODE_BY_IP[m.instance.split(":")[0]] || m.instance) : "";
    const pod = m.pod ? (m.namespace ? m.namespace + "/" : "") + m.pod.replace(/-[a-z0-9]{8,10}-[a-z0-9]{5}$/, "") : "";
    return [m.host, m.name, m.backup, m.datastore, pod || (m.namespace && !inst ? m.namespace : ""), m.node || inst, !m.host && !inst ? m.job : ""].filter(Boolean).filter((v, i, a) => a.indexOf(v) === i).slice(0, 2).join(" · ");
  }
  async function loadMetrics() {
    const C = (q) => prom(CENTRAL, q), T = (q) => prom(TALOS, q);
    const hw = 'max by (instance, chip_name) (node_hwmon_temp_celsius * on (instance, chip) group_left (chip_name) node_hwmon_chip_names)';
    const firing = 'ALERTS{alertstate="firing", alertname!~"Watchdog|InfoInhibitor"}';
    const r = await Promise.all([
      C('up{job="node"}'),
      C('100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{job="node", mode="idle"}[2m])))'),
      C('100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})'),
      C('100 * (1 - node_filesystem_avail_bytes{job="node", mountpoint="/"} / node_filesystem_size_bytes{job="node", mountpoint="/"})'),
      C('node_time_seconds{job="node"} - node_boot_time_seconds{job="node"}'),
      C('node_load1{job="node"}'),
      C(hw),
      C('pve_guest_info{type="qemu"}'),
      C('pve_up'),
      C('pve_cpu_usage_ratio * 100'),
      C('100 * pve_memory_usage_bytes / (pve_memory_size_bytes > 0)'),
      C('pve_uptime_seconds'),
      C('8 * sum by (id) (rate(pve_network_receive_bytes[5m]) + rate(pve_network_transmit_bytes[5m]))'),
      C(firing), C('ALERTS_FOR_STATE'),
      C('time() - homelab_backup_last_success_timestamp_seconds'), C('homelab_backup_max_age_seconds'),
      C('up{job="unifipoller"}'),
      T(firing), T('ALERTS_FOR_STATE'),
      T('max((1 - raidFreeSize{job="synology", raidName="Volume 1"} / raidTotalSize{job="synology", raidName="Volume 1"}) * 100)'),
      T('max(raidFreeSize{job="synology", raidName="Volume 1"})'),
      T('sum(longhorn_node_storage_usage_bytes) / sum(longhorn_node_storage_capacity_bytes) * 100'),
      T('sum(longhorn_node_storage_capacity_bytes - longhorn_node_storage_usage_bytes) / 2'),
      T('kube_node_status_condition{condition="Ready", status="true"}'),
      T('count(count by (name) (argocd_app_info))'), T('count(count by (name) (argocd_app_info{sync_status="Synced"}))'),
      T('count(count by (name) (argocd_app_info{health_status!~"Healthy|Progressing"})) or vector(0)'),
      T('time() - kube_cronjob_status_last_successful_time{cronjob=~"etcd-backup|backup-daily"}'),
      T('min(certmanager_certificate_expiration_timestamp_seconds - time()) / 86400'),
    ]);
    const [nUp, nCpu, nMem, nDisk, nUpt, nLoad, nHw, gInfo, gUp, gCpu, gMem, gUpt, gNet, cAl, cFor, bAge, bMax, uniUp,
      tAl, tFor, synP, synF, lhP, lhF, kReady, argoN, argoS, argoSick, cron, certD] = r;
    D.central = nUp != null; D.talos = tAl != null;
    D.node = { up: by(nUp, "instance"), cpu: by(nCpu, "instance"), mem: by(nMem, "instance"), disk: by(nDisk, "instance"), upt: by(nUpt, "instance"), load: by(nLoad, "instance") };
    D.temp = {}; (nHw || []).forEach((s) => { const k = /coretemp|k10temp|zenpower/.test(s.m.chip_name) ? "cpu" : /amdgpu|i915|xe|radeon|nouveau/.test(s.m.chip_name) ? "gpu" : /nvme|drivetemp/.test(s.m.chip_name) ? "nvme" : null;
      if (!k) return; const h = (D.temp[s.m.instance] = D.temp[s.m.instance] || {}); h[k] = Math.max(h[k] || 0, s.v); });
    const gu = by(gUp, "id"), gc = by(gCpu, "id"), gm = by(gMem, "id"), gt = by(gUpt, "id"), gn = by(gNet, "id");
    D.vms = (gInfo || []).map((s) => ({ id: s.m.id, name: s.m.name, node: s.m.node, up: gu[s.m.id], cpu: gc[s.m.id], mem: gm[s.m.id], upt: gt[s.m.id], net: gn[s.m.id] }));
    const fired = (al, fr, where) => { const since = {}; (fr || []).forEach((s) => { since[JSON.stringify(Object.assign({}, s.m, { __name__: undefined }))] = s.v; });
      return (al || []).map((s) => { const k = Object.assign({}, s.m, { __name__: undefined, alertstate: undefined }); return { name: s.m.alertname, sev: s.m.severity || "warning",
        what: where_(s.m), since: since[JSON.stringify(k)], where }; }); };
    // The central Prometheus also holds the cluster's alerts: one line per alert and place.
    const seen = new Set(); D.alerts = fired(tAl, tFor, "talos").concat(fired(cAl, cFor, "lab")).filter((a) => { const k = a.name + "|" + a.what; if (seen.has(k)) return false; seen.add(k); return true; });
    D.backups = {}; const mx = by(bMax, "backup"); (bAge || []).forEach((s) => { D.backups[s.m.backup] = { age: s.v, max: mx[s.m.backup] }; });
    (cron || []).forEach((s) => { D.backups[s.m.cronjob] = { age: s.v, max: 2 * 86400 }; });
    D.unifiUp = one(uniUp);
    D.syn = { p: one(synP), free: one(synF) }; D.lh = { p: one(lhP), free: one(lhF) };
    D.kready = {}; (kReady || []).forEach((s) => { D.kready[s.m.node] = s.v === 1; });
    D.argo = { n: one(argoN), synced: one(argoS), sick: one(argoSick) }; D.certDays = one(certD);
    const [pools, ds, pbs, k8s] = await Promise.all([getJSON(proxy(TRUENAS, "pools")), getJSON(proxy(TRUENAS, "dataset")), getJSON(proxy(PBS, "status/datastore-usage")), getJSON("/api/widgets/kubernetes")]);
    D.pools = Array.isArray(pools) && Array.isArray(ds) ? pools.filter((p) => p.name !== "boot-pool").map((p) => { const d = ds.find((x) => x.pool === p.name && x.name === p.name);
      const u = d && d.used ? d.used.parsed : null, f = d && d.available ? d.available.parsed : null; return { name: p.name, healthy: p.healthy, used: u, free: f, p: u != null && f != null ? (100 * u) / (u + f) : null }; }) : null;
    const pd = pbs && Array.isArray(pbs.data) ? pbs.data : Array.isArray(pbs) ? pbs : null;
    D.pbs = pd ? pd.map((s) => ({ name: s.store, p: s.total ? (100 * s.used) / s.total : null, free: s.avail })) : null;
    D.k8s = k8s && Array.isArray(k8s.nodes) ? k8s : null;
  }
  async function loadServices() {
    const g = await getJSON("/api/services"); if (!Array.isArray(g)) return;
    const walk = (groups) => groups.forEach((gr) => { (gr.services || []).forEach((s) => { D.svc[s.name] = Object.assign({ group: gr.name }, s); }); walk(gr.groups || []); });
    walk(g);
    if (ready) draw();
    // One check per tile, each given 10 s: a host that is down must not hold up the rest.
    await Promise.all(Object.values(D.svc).map((s) => {
      const ac = new AbortController(); const t = setTimeout(() => ac.abort(), 10000);
      return fetch("/api/siteMonitor?groupName=" + encodeURIComponent(s.group) + "&serviceName=" + encodeURIComponent(s.name), { signal: ac.signal })
        .then((r) => (r.status === 400 ? { none: true } : r.ok ? r.json() : null)).catch(() => null)
        .then((j) => { clearTimeout(t); D.mon[s.name] = j && j.none ? null : j && typeof j.status === "number" ? (j.status < 400 ? "ok" : "bad") : "bad"; });
    }));
  }
  async function loadWeather() {
    const u = "https://api.open-meteo.com/v1/forecast?latitude=" + WEATHER.lat + "&longitude=" + WEATHER.lon + "&timezone=" + encodeURIComponent(WEATHER.tz) +
      "&temperature_unit=fahrenheit&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&hourly=temperature_2m&forecast_days=2";
    const j = await getJSON(u); if (!j || !j.current) return;
    const now = Date.now(), hrs = []; (j.hourly.time || []).forEach((t, i) => { const ms = new Date(t).getTime(); if (ms > now && hrs.length < 12) hrs.push([new Date(t).getHours(), j.hourly.temperature_2m[i]]); });
    D.weather = { t: j.current.temperature_2m, code: j.current.weather_code, hi: j.daily.temperature_2m_max[0], lo: j.daily.temperature_2m_min[0], hours: hrs.filter((_, i) => i % 3 === 0).slice(0, 4) };
  }
  const WMO = (c) => (c == null ? "" : c === 0 ? "clear" : c <= 2 ? "partly cloudy" : c === 3 ? "cloudy" : c <= 48 ? "fog" : c <= 57 ? "drizzle" : c <= 67 ? "rain" : c <= 77 ? "snow" : c <= 82 ? "showers" : c <= 86 ? "snow showers" : "storms");

  // ---- health: six scores out of 100, each with its reasons ----------------------------------
  const CAT = [["Storage", /TrueNAS|Synology|PBS|Longhorn|Disk|Storage|Pool|Volume|Raid|Datastore|NFS|Filesystem|Smart/i],
    ["Backups", /Backup|Restore|Snapshot|Mirror/i], ["Network", /UniFi|Dns|Bind|Tailscale|Endpoint|Wan|Probe|Blackbox|Network/i],
    ["Security", /Cert|Ssl|Tls|Secret|Rotation|Drift|Lynis/i], ["Cluster", /Kube|etcd|Argo|Cilium|Talos|Pod|Deployment|StatefulSet|Daemon|CPUThrottling|Job/i],
    ["Compute", /./]];
  function health() {
    const s = {}; ["Compute", "Storage", "Backups", "Network", "Cluster", "Security"].forEach((k) => { s[k] = { score: 100, why: [] }; });
    const hit = (k, n, why) => { s[k].score -= n; s[k].why.push(why + " (−" + Math.round(n) + ")"); };
    D.alerts.forEach((a) => { const k = CAT.find((c) => c[1].test(a.name))[0]; hit(k, a.sev === "critical" ? 20 : a.sev === "info" ? 2 : 6, a.name + (a.what ? " · " + a.what : "")); });
    Object.keys(D.node.up).forEach((h) => { if (D.node.up[h] === 0) hit("Compute", 15, h + " down"); else if (D.node.mem[h] >= 85) hit("Compute", 2, h + " memory at " + Math.round(D.node.mem[h]) + " %"); });
    D.vms.forEach((v) => { if (v.up === 0) hit("Compute", 5, v.name + " stopped"); });
    storeRows().forEach((r) => { if (r.p >= 85) hit("Storage", Math.min(30, (r.p - 80) * 1.5), r.name + " at " + r.p.toFixed(r.p >= 99 ? 1 : 0) + " %"); });
    Object.keys(D.backups).forEach((b) => { const x = D.backups[b]; if (x.max && x.age > x.max) hit("Backups", 10, b + " last good " + ago(x.age) + " ago"); });
    if (D.unifiUp === 0) hit("Network", 10, "UniFi poller not answering");
    if (D.k8s) D.k8s.nodes.forEach((n) => { if (n.ready === false) hit("Cluster", 15, n.name + " not ready"); });
    if (D.argo.sick) hit("Cluster", 5 * D.argo.sick, D.argo.sick + " Argo CD apps unhealthy");
    if (D.argo.n != null && D.argo.synced != null && D.argo.synced < D.argo.n) hit("Cluster", 2 * (D.argo.n - D.argo.synced), D.argo.n - D.argo.synced + " apps out of sync");
    if (D.certDays != null) { if (D.certDays < 14) hit("Security", 10, "a certificate expires in " + Math.floor(D.certDays) + " d"); else s.Security.ok = "Certificates fine (" + Math.floor(D.certDays) + " d)."; }
    if (!D.central) hit("Compute", 30, "central Prometheus not answering");
    if (!D.talos) hit("Cluster", 30, "cluster Prometheus not answering");
    Object.values(s).forEach((x) => { x.score = Math.max(0, Math.round(x.score)); });
    return s;
  }
  function storeRows() {
    const rows = [];
    (D.pools || []).forEach((p) => rows.push({ name: p.name, where: "TrueNAS", p: p.p, sub: p.free != null ? bytes(p.free) + " free" : "", href: "https://truenas.hughboi.cc" }));
    if (D.syn.p != null) rows.push({ name: "Synology", where: "volume1", p: D.syn.p, sub: bytes(D.syn.free) + " free", href: "https://synology.hughboi.cc" });
    (D.pbs || []).forEach((p) => rows.push({ name: "PBS", where: p.name, p: p.p, sub: bytes(p.free) + " free", href: "https://pbs.hughboi.cc" }));
    if (D.lh.p != null) rows.push({ name: "Longhorn", where: "2 copies", p: D.lh.p, sub: bytes(D.lh.free) + " usable", href: "https://longhorn.talos.hughboi.cc" });
    return rows.filter((r) => r.p != null);
  }

  // ---- drawing ------------------------------------------------------------------------------
  const color = (sc) => (sc >= 85 ? "ok" : sc >= 50 ? "warn" : "bad");
  function header(h) {
    const hd = el("header", "mx-head");
    const left = add(el("div", "mx-brand"), el("span", "mx-logo"), el("span", "mx-title", "homelab"),
      el("span", "mx-date", new Date().toLocaleString("en-US", { weekday: "short", day: "2-digit", month: "short", hour: "2-digit", minute: "2-digit", hour12: false, timeZoneName: "short" }).toLowerCase().replace(/,/g, " ·")));
    const right = el("div", "mx-tools");
    if (D.weather) { const w = D.weather; const box = add(el("div", "mx-weather"), el("b", null, Math.round(w.t) + "°F"), el("span", "mx-dim", WMO(w.code) + " · H " + Math.round(w.hi) + " L " + Math.round(w.lo)));
      const hrs = el("span", "mx-hours"); w.hours.forEach(([hh, t]) => add(hrs, add(el("span"), el("small", null, String(hh).padStart(2, "0")), el("span", null, Math.round(t) + "°")))); right.appendChild(add(box, hrs)); }
    right.appendChild(add(el("div", "mx-search", "Search services"), el("kbd", null, "type")));
    const bell = link("mx-bell", ALERTMANAGER, ""); bell.title = "Alertmanager"; bell.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/></svg>';
    if (D.alerts.length) bell.appendChild(el("span", "mx-badge", String(D.alerts.length)));
    right.appendChild(bell);
    return add(hd, left, right);
  }
  function rail(h) {
    const r = el("aside", "mx-panel mx-rail"); r.setAttribute("aria-label", "Status");
    const vals = Object.values(h), avg = vals.reduce((a, b) => a + b.score, 0) / vals.length, worst = Math.min(...vals.map((x) => x.score));
    const state = worst >= 85 ? "Healthy" : worst >= 50 ? "Degraded" : "Critical";
    const ring = document.createElementNS("http://www.w3.org/2000/svg", "svg"); ring.setAttribute("viewBox", "0 0 58 58"); ring.setAttribute("class", "mx-ring " + color(worst));
    ring.innerHTML = '<circle cx="29" cy="29" r="26" class="t"/><circle cx="29" cy="29" r="26" class="f" stroke-dasharray="' + (163.4 * avg / 100).toFixed(1) + ' 999" transform="rotate(-90 29 29)"/>';
    const hostsUp = Object.values(D.node.up).filter((v) => v === 1).length, hostsAll = Object.keys(D.node.up).length;
    const apps = Object.keys(D.mon).filter((k) => D.mon[k]), appsOk = apps.filter((k) => D.mon[k] === "ok").length;
    add(r, add(el("div", "mx-state"), ring, add(el("div"), el("span", "mx-state-t", state),
      el("span", "mx-dim", hostsUp + "/" + hostsAll + " hosts · " + appsOk + "/" + apps.length + " apps · " + D.alerts.length + " alerts"))));
    const chips = el("div", "mx-chips");
    Object.keys(h).forEach((k) => { const x = h[k]; const c = add(el("button", "mx-chip"), el("i", color(x.score)), document.createTextNode(k)); c.type = "button";
      const tip = add(el("span", "mx-tip"), add(el("span", "mx-tip-h"), el("span", null, k), el("span", color(x.score), x.score + " / 100")), bar(x.score, "thin"),
        el("span", "mx-dim", x.why.length ? x.why.slice(0, 4).join(". ") + (x.why.length > 4 ? ". +" + (x.why.length - 4) + " more" : "") + "." : x.ok || "Nothing to report."));
      c.appendChild(tip); c.setAttribute("aria-label", k + ": " + x.score + " of 100"); chips.appendChild(c); });
    add(r, chips, el("span", "mx-hint", "hover a chip for its score and why"));
    const al = D.alerts.slice().sort((a, b) => (a.sev === "critical" ? 0 : 1) - (b.sev === "critical" ? 0 : 1) || (b.since || 0) - (a.since || 0));
    r.appendChild(el("h2", null, al.length ? "FIRING · " + al.length : "FIRING · none"));
    const list = el("div", "mx-list"); const now = Date.now() / 1000;
    al.slice(0, 6).forEach((a) => add(list, add(link("mx-alert", a.where === "talos" ? "https://prometheus.talos.hughboi.cc/alerts" : ALERTMANAGER), el("i", a.sev === "critical" ? "bad" : a.sev === "info" ? "" : "warn"),
      add(el("div"), el("span", null, a.name), el("span", "mx-dim", [a.what, a.where === "talos" ? "talos" : "", a.since ? ago(now - a.since) + " ago" : ""].filter(Boolean).join(" · "))))));
    if (al.length > 6) list.appendChild(link("mx-more", ALERTMANAGER, "+ " + (al.length - 6) + " more"));
    r.appendChild(list);
    r.appendChild(el("h2", null, "STORAGE"));
    storeRows().forEach((s) => add(r, add(link("mx-store", s.href), add(el("div", "mx-store-h"), add(el("span"), document.createTextNode(s.name + " "), el("span", "mx-dim", "· " + s.where)),
      el("b", tone(s.p), (s.p >= 99 ? s.p.toFixed(1) : Math.round(s.p)) + "%")), bar(s.p), el("span", "mx-dim", s.sub))));
    r.appendChild(el("h2", null, "LAST GOOD BACKUP"));
    const pbsAges = Object.keys(D.backups).filter((k) => /^pbs-/.test(k)).map((k) => D.backups[k]);
    const rows = [["etcd", D.backups["etcd-backup"]], ["Longhorn", D.backups["backup-daily"]],
      ["PBS VMs (oldest)", pbsAges.length ? pbsAges.reduce((a, b) => (a.age > b.age ? a : b)) : null], ["restic", D.backups["restic-dock-prod"]],
      ["Restore drill", D.backups["restore-drill-pbs"]], ["Off-site", null]];
    const bl = el("div", "mx-list");
    rows.forEach(([n, x]) => add(bl, add(el("div", "mx-bk"), el("span", null, n), el("b", !x ? "bad" : x.max && x.age > x.max ? "bad" : "", x ? ago(x.age) : "never"))));
    r.appendChild(bl);
    return r;
  }
  let flipTab = 0, flipAuto = true;
  function matrix() {
    const p = el("section", "mx-panel mx-matrix");
    const tabs = el("div", "mx-tabs"), names = ["Proxmox", "Talos"];
    names.forEach((n, i) => { const t = el("button", i === flipTab ? "on" : "", n); t.type = "button"; t.onclick = () => { flipTab = i; flipAuto = false; draw(); }; tabs.appendChild(t); });
    const dots = el("div", "mx-dots"); names.forEach((_, i) => dots.appendChild(el("i", i === flipTab ? "on" : "")));
    add(p, add(el("div", "mx-matrix-h"), tabs, add(el("div", "mx-auto"), el("span", "mx-dim", flipAuto ? "auto 8s" : "paused"), dots)));
    const grid = el("div", "mx-mgrid");
    const col = (name, cpu, mem, dsk, down) => { const c = add(el("div", "mx-mcol" + (down ? " down" : "")), el("span", "mx-mname", name + (down ? " (down)" : "")));
      [["cpu", cpu], ["mem", mem], ["dsk", dsk]].forEach(([l, v]) => add(c, add(el("div", "mx-mrow"), el("span", "mx-dim", l), bar(v, "thin"), el("b", tone(v), v == null ? "–" : String(Math.round(v)))))); return c; };
    if (flipTab === 0) MATRIX_PVE.forEach((h) => grid.appendChild(col(h, D.node.cpu[h], D.node.mem[h], D.node.disk[h], D.node.up[h] === 0)));
    else if (D.k8s) {
      const cl = D.k8s.cluster || {}; grid.appendChild(col("cluster", cl.cpu && cl.cpu.percent, cl.memory && cl.memory.percent, D.lh.p, false));
      D.k8s.nodes.forEach((n) => grid.appendChild(col(n.name, n.cpu && n.cpu.percent, n.memory && n.memory.percent, null, n.ready === false)));
    } else grid.appendChild(el("span", "mx-dim", "no answer from the cluster"));
    return add(p, grid);
  }
  function appTile(name) {
    const s = D.svc[name]; if (!s) return null;
    const st = D.mon[name];
    return add(link("mx-app", s.href), el("span", "mx-abbr", abbr(name)), add(el("div", "mx-app-t"), el("span", null, name), s.description ? el("span", "mx-dim", s.description) : null), el("i", st || "none"));
  }
  function vmCard(v, wide) {
    const nm = v.name, node = D.node.up[nm] != null;
    const c = el("div", "mx-vm" + (wide ? " wide" : ""));
    add(c, add(el("div", "mx-vm-h"), add(el("span", "mx-vm-n"), el("i", v.up === 0 ? "bad" : "ok"), document.createTextNode(nm)), el("span", "mx-dim", VM_ROLE[nm] || "")));
    add(c, add(el("div", "mx-pair"), mini("cpu", node ? D.node.cpu[nm] : v.cpu), mini("mem", node ? D.node.mem[nm] : v.mem)));
    c.appendChild(el("span", "mx-dim mx-line", [node && D.node.disk[nm] != null ? "disk " + Math.round(D.node.disk[nm]) + "%" : "", "up " + up(v.upt), v.net != null ? "net " + rate(v.net) : ""].filter(Boolean).join(" · ")));
    const apps = (VM_APPS[nm] || []).map(appTile).filter(Boolean);
    if (apps.length) { const g = el("div", "mx-apps"); apps.forEach((a) => g.appendChild(a)); c.appendChild(g); }
    return c;
  }
  function talosName(vmName) { const m = /(cp|w)-?(\d)/i.exec(vmName) || /(controlplane|worker)-?(\d)/i.exec(vmName); return m ? (/^c/i.test(m[1]) ? "cp" : "w") + m[2] : null; }
  function hostCard(h) {
    const c = el("section", "mx-panel mx-host");
    add(c, add(el("div", "mx-host-h"), el("b", null, h), el("span", "mx-dim", HOST_IP[h])));
    add(c, add(el("div", "mx-pair"), mini("cpu", D.node.cpu[h]), mini("mem", D.node.mem[h])));
    const t = D.temp[h] || {}; const tl = el("span", "mx-line");
    [["cpu", t.cpu, 85], ["gpu", t.gpu, 85], ["nvme", t.nvme, 70]].forEach(([l, v, warn]) => { if (v != null) add(tl, el("span", v >= warn ? "warn" : "", l + " " + Math.round(v) + "° ")); });
    add(c, tl, el("span", "mx-dim mx-line", "up " + up(D.node.upt[h]) + " · load " + (D.node.load[h] != null ? D.node.load[h].toFixed(1) : "?")));
    const vms = D.vms.filter((v) => v.node === h).sort((a, b) => ((VM_ORDER.indexOf(a.name) + 1 || 99) - (VM_ORDER.indexOf(b.name) + 1 || 99)) || a.name.localeCompare(b.name));
    const g = el("div", h === "pve-srv-1" ? "mx-vms two" : "mx-vms");
    vms.forEach((v) => { const tn = talosName(v.name); const k = tn && D.k8s ? D.k8s.nodes.find((n) => n.name === tn) : null;
      if (tn) { const vv = Object.assign({}, v, { name: tn }); const card = vmCard(vv, false); card.querySelector(".mx-dim").textContent = tn[0] === "c" ? "control plane" : "worker";
        if (k) { const pr = card.querySelector(".mx-pair"); pr.replaceWith(add(el("div", "mx-pair"), mini("cpu", k.cpu && k.cpu.percent), mini("mem", k.memory && k.memory.percent))); }
        g.appendChild(card); }
      else g.appendChild(vmCard(v, h === "pve-srv-1" && VM_APPS[v.name] && VM_APPS[v.name].length > 4)); });
    if (!vms.length) g.appendChild(el("span", "mx-dim", "no VMs reported"));
    return add(c, g);
  }
  function clusterCard() {
    const c = el("section", "mx-panel mx-cluster");
    const ready = D.k8s ? D.k8s.nodes.filter((n) => n.ready !== false).length + "/" + D.k8s.nodes.length + " ready" : "? ready";
    const sync = D.argo.n != null ? (D.argo.synced || 0) + "/" + D.argo.n + " synced" : "";
    const okAll = D.k8s && D.k8s.nodes.every((n) => n.ready !== false) && D.argo.synced === D.argo.n;
    add(c, add(el("div", "mx-host-h"), add(el("b", null, "talos cluster "), el("span", "mx-dim", "· pve-srv-2, 3, 4")), el("span", okAll ? "ok" : "warn", [ready, sync].filter(Boolean).join(" · "))));
    const g = el("div", "mx-apps four");
    Object.values(D.svc).filter((s) => TALOS_GROUPS.includes(s.group)).sort((a, b) => TALOS_GROUPS.indexOf(a.group) - TALOS_GROUPS.indexOf(b.group)).forEach((s) => { const t = appTile(s.name); if (t) g.appendChild(t); });
    return add(c, g);
  }
  function draw() {
    const h = health();
    const root = el("div"); root.id = "mix";
    const main = add(el("div", "mx-main"), matrix(),
      add(el("div", "mx-rack"), hostCard("pve-srv-1"), add(el("div", "mx-right"), add(el("div", "mx-minis"), ...HOSTS.slice(1).map(hostCard)), clusterCard())));
    add(root, header(h), add(el("div", "mx-body"), rail(h), main));
    const old = document.getElementById("mix");
    if (old) old.replaceWith(root);
    else { const anchor = document.getElementById("information-widgets") || document.getElementById("layout-groups"); if (!anchor) return; anchor.parentNode.insertBefore(root, anchor); }
    if (!document.body.classList.contains("mix-on")) { document.body.classList.add("mix-on"); console.info("[mix] drawn"); }
  }

  let ready = false;
  async function refresh() {
    try { await loadMetrics(); ready = true; draw(); } catch (e) { console.error("[mix] not drawn:", e); }
  }
  // The numbers first (about a second), then the tiles' status dots and the weather fill in.
  async function start() {
    console.info("[mix] starting");
    await refresh();
    loadServices().then(() => ready && draw()).catch((e) => console.warn("[mix] services:", e));
    loadWeather().then(() => ready && draw()).catch(() => {});
    setInterval(refresh, 30000);
    setInterval(() => loadServices().then(() => ready && draw()).catch(() => {}), 120000);
    setInterval(() => loadWeather().then(() => ready && draw()).catch(() => {}), 1800000);
    setInterval(() => { if (ready && flipAuto) { flipTab = (flipTab + 1) % 2; draw(); } }, 8000);
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
