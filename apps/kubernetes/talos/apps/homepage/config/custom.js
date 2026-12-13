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
// the "Unifi" tile in the "Infrastructure" group has to keep its prometheusmetric widget.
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
  const PROXY = "/api/services/proxy?group=Infrastructure&service=Unifi&index=0&endpoint=query&query=";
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
