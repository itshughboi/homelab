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
  const role = (name) => (name === "cluster" ? "cluster" : /^cp/.test(name) ? "cp" : EXTRA[name] ? "docker" : "worker");

  // Hosts that are not cluster nodes get a column too. Their numbers are in the central Prometheus
  // on dock-prod, which only the Homepage server may query: the request goes through Homepage's own
  // widget proxy, using the Unifi tile's widget (its url is that Prometheus). So this needs the
  // "Unifi" tile in the "Infrastructure" group to keep its prometheusmetric widget.
  const EXTRA = { "dock-prod": { instance: "dock-prod", href: "https://grafana.hughboi.cc" } };
  const PROXY = "/api/services/proxy?group=Infrastructure&service=Unifi&index=0&endpoint=query&query=";
  const extra = {}; // name -> {cpu, mem, disk} (percent), refreshed every 30 s
  const prom = (q) => fetch(PROXY + encodeURIComponent(JSON.stringify({ query: q })))
    .then((r) => (r.ok ? r.json() : null))
    .then((j) => { const v = j && j.data && j.data.result && j.data.result[0] && j.data.result[0].value; return v ? parseFloat(v[1]) : null; })
    .catch(() => null);
  async function loadExtra() {
    for (const name of Object.keys(EXTRA)) {
      const i = '{instance="' + EXTRA[name].instance + '"';
      const [cpu, mem, disk] = await Promise.all([
        prom("100 * (1 - avg(rate(node_cpu_seconds_total" + i + ',mode="idle"}[2m])))'),
        prom("100 * (1 - node_memory_MemAvailable_bytes" + i + "} / node_memory_MemTotal_bytes" + i + "})"),
        prom("100 * (1 - node_filesystem_avail_bytes" + i + ',mountpoint="/"} / node_filesystem_size_bytes' + i + ',mountpoint="/"})')]);
      if (cpu != null || mem != null) extra[name] = { cpu, mem, disk }; // keep the last good values on an error
    }
  }

  function metric(value, title, disk) {
    const c = el("div", "hlm-cell" + (disk ? " hlm-disk" : "") + (value >= 90 ? " hlm-hot" : ""));
    if (value == null || isNaN(value)) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "none")); return c; }
    const bar = el("div", "hlm-bar"); const fill = el("i"); fill.style.width = pct(value); bar.appendChild(fill);
    c.appendChild(bar); c.appendChild(el("span", "hlm-val", pct(value))); c.title = title;
    return c;
  }
  function column(name, cpu, mem, diskPct, titles, ready) {
    const r = role(name), out = [];
    const a = el("a", "hlm-name hlm-" + r + (ready === false ? " hlm-down" : ""), name + (ready === false ? " (down)" : ""));
    a.href = name === "cluster" ? G + "efa86fd1d0c121a26444b636a3f509a8" : EXTRA[name] ? EXTRA[name].href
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
    Object.keys(extra).forEach((name) => { const x = extra[name];
      column(name, x.cpu, x.mem, x.disk, ["CPU, 2 min average", "memory in use", "root disk used"]).forEach((c) => grid.appendChild(c)); });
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
  async function tick() {
    const iw = document.getElementById("information-widgets");
    if (!iw) return;
    try {
      const [k, l] = await Promise.all(["kubernetes", "longhorn"].map((w) =>
        fetch("/api/widgets/" + w).then((r) => (r.ok ? r.json() : null)).catch(() => null)));
      if (!k || !Array.isArray(k.nodes)) return; // no answer at all: keep the last good panel
      const fresh = render(k, l), old = document.getElementById("hl-matrix");
      if (old && old.isConnected) old.replaceWith(fresh); else iw.parentNode.insertBefore(fresh, iw);
      document.body.classList.add("hlm-on"); // only now hide the built-in tiles: no matrix, no hiding
    } catch (e) { console.warn("[matrix] not drawn:", e); /* the built-in top bar stays */ }
  }
  function start() { loadExtra().then(tick); setInterval(tick, 10000); setInterval(loadExtra, 30000); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
