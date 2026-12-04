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


// ---------------------------------------------------------------------------------------------
// Host matrix (top of the page): the same panel as the Talos dashboard's cluster matrix, with the
// hosts as columns (dock-prod, Athena, the four Proxmox hosts) and CPU / MEM / DISK as rows; firing
// alerts and the clock on the right. The numbers are in the central Prometheus next door. The
// browser cannot reach it, so the queries go through Homepage's own widget proxy, using the Unifi
// tile's widget (its url is that Prometheus): the "Unifi" tile in the "Management" group has to
// keep its prometheusmetric widget. Styling: custom.css, "HOST MATRIX".
(function () {
  const HOSTS = [["dock-prod", "docker"], ["athena", "mgmt"], ["pve-srv-1", "pve"], ["pve-srv-2", "pve"], ["pve-srv-3", "pve"], ["pve-srv-4", "pve"]];
  const SEL = '{instance=~"' + HOSTS.map((h) => h[0]).join("|") + '"';
  const Q = {
    cpu: "100 * (1 - avg by (instance) (rate(node_cpu_seconds_total" + SEL + ',mode="idle"}[2m])))',
    mem: "100 * (1 - max by (instance) (node_memory_MemAvailable_bytes" + SEL + "}) / max by (instance) (node_memory_MemTotal_bytes" + SEL + "}))",
    disk: "100 * (1 - max by (instance) (node_filesystem_avail_bytes" + SEL + ',mountpoint="/"}) / max by (instance) (node_filesystem_size_bytes' + SEL + ',mountpoint="/"}))',
    up: "max by (instance) (up" + SEL + ',job="node"})',
    alerts: 'count(ALERTS{alertstate="firing",alertname!~"Watchdog|InfoInhibitor"}) or vector(0)',
    critical: 'count(ALERTS{alertstate="firing",severity="critical"}) or vector(0)',
  };
  const GRAFANA = "https://grafana.hughboi.cc", ALERTS_URL = "http://10.10.10.10:9070/alerts";
  const PROXY = "/api/services/proxy?group=Management&service=Unifi&index=0&endpoint=query&query=";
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
    if (value == null || isNaN(value)) { c.classList.add("hlm-none"); c.appendChild(el("span", "hlm-val", "none")); return c; }
    const bar = el("div", "hlm-bar"); const fill = el("i"); fill.style.width = pct(value); bar.appendChild(fill);
    c.appendChild(bar); c.appendChild(el("span", "hlm-val", pct(value))); c.title = title;
    return c;
  }
  function render(d) {
    const root = el("section"); root.id = "hl-matrix"; root.setAttribute("aria-label", "Host resources");
    const grid = el("div", "hlm-grid");
    ["", "CPU", "MEM", "DISK"].forEach((t) => grid.appendChild(el("div", "hlm-label", t)));
    HOSTS.forEach(([name, role]) => {
      const down = d.up && d.up[name] === 0;
      const a = el("a", "hlm-name" + (down ? " hlm-down" : ""), name + (down ? " (down)" : ""));
      a.href = GRAFANA; a.target = "_blank"; a.rel = "noopener";
      [a, metric(d.cpu[name], "CPU, 2 minute average"), metric(d.mem && d.mem[name], "memory in use"), metric(d.disk && d.disk[name], "root disk used", true)]
        .forEach((c) => { c.classList.add("hlm-r-" + role); grid.appendChild(c); });
    });
    root.appendChild(grid);
    const side = el("a", "hlm-pool"); side.href = ALERTS_URL; side.target = "_blank"; side.rel = "noopener";
    side.appendChild(el("span", "hlm-pool-label", "ALERTS"));
    const n = d.alerts && d.alerts._ != null ? d.alerts._ : null, crit = d.critical && d.critical._ != null ? d.critical._ : 0;
    const big = el("span", "hlm-pool-big" + (n === 0 ? " hlm-ok" : ""), n == null ? "?" : String(n)); big.appendChild(el("small", null, " firing"));
    side.appendChild(big);
    side.appendChild(el("span", "hlm-pool-sub", n == null ? "no answer from Prometheus" : crit > 0 ? crit + " critical" : n === 0 ? "all quiet" : "none critical"));
    side.appendChild(el("span", "hlm-clock", new Date().toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })));
    root.appendChild(side);
    return root;
  }
  async function tick() {
    const iw = document.getElementById("information-widgets");
    if (!iw) return;
    try {
      const keys = Object.keys(Q), vals = await Promise.all(keys.map((k) => prom(Q[k])));
      const d = {}; keys.forEach((k, i) => { d[k] = vals[i]; });
      if (!d.cpu) return; // no data: keep the last good panel (or the built-in top bar)
      const fresh = render(d), old = document.getElementById("hl-matrix");
      if (old && old.isConnected) old.replaceWith(fresh); else iw.parentNode.insertBefore(fresh, iw);
      document.body.classList.add("hlm-on"); // only now hide the built-in top bar
    } catch (e) { /* leave the page as it is */ }
  }
  function start() { tick(); setInterval(tick, 30000); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
