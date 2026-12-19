// Bookmarks as a slide-out side panel, so the page itself stays about the lab.
// The bookmark button in THE MIX's header (next to the bell) opens it; the button again, Esc, or a
// click outside closes it. The floating "Bookmarks" button made here (bottom right) is the fallback:
// custom.css shows it only while THE MIX has not drawn (no body.mix-on). The panel itself is
// Homepage's own #bookmarks block, moved and styled by custom.css (body.bm-open). If this script
// ever fails to load, the bookmarks stay hidden off-screen: delete the "Bookmarks panel" section of
// custom.css to get them back at the bottom of the page.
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

// The old top-bar tile links, host matrix and cluster matrix were here until 2026-12-15: THE MIX
// below replaced them, and they kept fetching every 10-30 s while hidden. They are in git history.

// =============================================================================================
// THE MIX (homepage-test): the "Final 3 · the mix" design from the dashboard design canvas.
// Draws its own page, #mix: header (date, the weather now, alert bell), a status rail on the
// left (overall health with six scored chips, the firing alerts, storage bars)
// and on the right (v3, "compact rack", 2026-12-16): the host matrix (Proxmox / Talos, switches
// every 8 s, pause button), one row per VM on pve-srv-1 (bars, network, its apps as chips), the
// Talos cluster's apps, and Grafana quick links. The look before it: candidates/2-the-mix.
// Homepage's own groups stay configured underneath as the fallback: body.mix-on hides them only
// once this has drawn, so if the script fails the page still shows the tiles.
// Numbers come through Homepage's own widget proxy, so the browser never talks to Prometheus:
//   central Prometheus (monitor VM)  -> the Unifi tile's widget      (CENTRAL below)
//   the cluster's metrics            -> the central Prometheus too   (TALOS = CENTRAL, cluster="talos")
//   TrueNAS pools, PBS datastores    -> their own tiles' widgets
//   Alertmanager (alert summaries)   -> the Lab alerts tile's widget (AM)
// So those tiles must keep their widgets, and the group names here must match services.yaml.
// Styling: custom.css, "THE MIX".
// =============================================================================================
(function () {
  const CENTRAL = ["Athena · monitor · unifi", "Unifi", 0];
  // The cluster's metrics come from the central Prometheus too (2026-12-16): the cluster's own
  // Prometheus forwards everything there with cluster="talos", and is on its way to agent mode (no
  // queries of its own). So T() is the central Prometheus, with that label in each query.
  const TALOS = CENTRAL;
  const TRUENAS = ["Storage", "TrueNAS", 0];
  const PBS = ["Storage", "PBS", 0];
  const ALERTMANAGER = "https://alertmanager.hughboi.cc";
  // The alerts as Alertmanager has them (summary and description), through the "Lab alerts" tile's
  // customapi widget. The cluster's alerts go to the same Alertmanager, so this one holds them all.
  const AM = ["Status", "Lab alerts", 0];
  // Calendar: the Calendar tile's iCal integrations (services.yaml), merged; their addresses are
  // secrets (homepage-calendar.sops.yaml). A feed that doesn't answer is skipped; none, no section.
  const CAL = ["Status", "Calendar", 0, ["google", "icloud"]];
  // Tiles for things that aren't running yet: a grey "planned" chip, no link, no status check.
  const PLANNED = ["StageStream"];
  // The page that explains the health score (docs/9-talos/17-Homepage-Health.md).
  const SCORE_DOC = "https://docs.hughboi.cc/9-talos/17-homepage-health/";
  const WEATHER = { lat: 40.8894, lon: -111.8808, tz: "America/Denver", name: "Home", where: "Bountiful" };   // the weather in the header
  // Which app tiles sit inside which VM; everything in the two Talos groups goes in the cluster card.
  // Tiles whose status comes from their widget's API call, not Homepage's siteMonitor: PBS answers
  // every HEAD request (what siteMonitor sends) with 400, so that check always reads down.
  const PBS_BY_API = ["PBS"];
  const VM_APPS = {
    "dock-prod": ["Immich", "Jellyfin", "Music",
    ],
    athena: ["Gitea", "Semaphore", "Docs"],
    monitor: ["Grafana", "Prometheus", "Ntfy"],   // Grafana dashboards (Uptime, Nodes) are in the links row at the bottom, not tiles
    edge: ["Traefik"],
    auth: ["Pocket ID", "Vaultwarden"],
    unifi: ["Unifi"],
    truenas: ["File Quantum", "Syncthing"],   // TrueNAS apps (storage/truenas/apps)
    pbs: ["PBS"],   // its web UI, with the status dot of the PBS tile's check
  };
  const TALOS_GROUPS = ["Talos · apps", "Talos · platform"];   // apps first, as in the mockup
  // The cluster card, one row per kind. A Talos tile missing here lands in "Other", so a new app
  // shows up without touching this list (and is a hint to sort it in).
  const TALOS_KINDS = [["Media", ["Romm", "Grimmory", "Hoarder", "FreshRSS"]],
    ["Personal", ["Setbook", "Mealie", "ezBookKeeping", "Paperless-ngx", "Fasten Health", "StageStream"]],
    ["Tools", ["SearXNG", "Adguard"]],
    ["Platform", ["Argo CD", "Headlamp", "Talos Prometheus", "Hubble", "Pyrra"]]];
  const VM_ROLE = { "dock-prod": "Docker apps", athena: "Git · deploys · DNS", monitor: "metrics · logs", auth: "sign-in", edge: "front door", unifi: "UniFi OS", torrent: "downloads",
    truenas: "NAS", pbs: "backups", runner: "CI runner", "tailscale-gateway": "Tailscale" };
  const VM_ORDER = ["dock-prod", "athena", "monitor", "auth", "edge", "unifi", "torrent", "truenas", "pbs", "runner", "tailscale-gateway"];
  const RACK_HOST = "pve-srv-1";   // the host whose VMs are listed; the Talos VMs are in the cluster card
  // Grafana quick links (the central Grafana's dashboards, by uid)
  const GRAFANA = "https://grafana.hughboi.cc";
  const ARGOCD = "https://argo.hughboi.cc";
  const UNIFI_URL = "https://unifi.hughboi.cc";
  // Looks to switch between: the palette button in the header, kept in this browser (localStorage).
  // Each id matches a block under "Themes" at the end of custom.css; the colours are only for the
  // menu's swatches. "ice" is the default and has no block.
  // Nord removed and Amethyst toned down on 2026-12-17.
  const THEMES = [["ice", "Ice", ["#0d0f12", "#7dd3fc", "#c4b5fd"]], ["amethyst", "Amethyst", ["#0b0b10", "#b9b4ec", "#93a5f0"]],
    ["graphite", "Graphite", ["#111113", "#e4e4e7", "#7dd3fc"]], ["oled", "OLED", ["#000000", "#7dd3fc", "#c4b5fd"]],
    // Frost and Cobalt added 2026-12-17 (Nord, Ocean and Smoke removed)
    ["frost", "Frost", ["#0e1116", "#dbeafe", "#a5b4fc"]], ["cobalt", "Cobalt", ["#0c0e12", "#60a5fa", "#93c5fd"]]];
  const store = { get: (k) => { try { return localStorage.getItem(k); } catch (e) { return null; } }, set: (k, v) => { try { localStorage.setItem(k, v); } catch (e) {} } };
  let theme = store.get("mx-theme") || "ice", themeOpen = false;
  if (!THEMES.some((t) => t[0] === theme)) theme = "ice";   // a removed theme (nord, ocean, smoke) falls back to Ice
  const applyTheme = () => { if (theme === "ice") document.documentElement.removeAttribute("data-mx-theme"); else document.documentElement.setAttribute("data-mx-theme", theme); };
  applyTheme();   // before the first draw, so the page doesn't flash the default look
  const DASHBOARDS = [["Homelab overview", "homelab-overview"], ["Nodes", "host-node-metrics"], ["Proxmox VMs", "proxmox-vms"], ["Uptime", "homelab-uptime-central"], ["Backups", "homelab-backups"],
    ["Logs", "logs-overview"], ["Storage", "storage-deep-dive"], ["Traefik", "homelab-traefik"], ["Talos cluster", "efa86fd1d0c121a26444b636a3f509a8"], ["Disk health", "disk-health"]];
  const HOSTS = ["pve-srv-1", "pve-srv-2", "pve-srv-3", "pve-srv-4"];
  const MATRIX_PVE = ["pve-srv-1", "pve-srv-2", "pve-srv-3", "pve-srv-4", "dock-prod", "athena", "monitor"];

  // ---- helpers ------------------------------------------------------------------------------
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const add = (p, ...kids) => { kids.forEach((k) => k && p.appendChild(k)); return p; };
  const link = (cls, href, text) => { const a = el("a", cls, text); if (href) { a.href = href; a.target = "_blank"; a.rel = "noopener"; } return a; };
  const num = (v) => (typeof v === "number" && isFinite(v) ? v : null);
  const tone = (p) => (p == null ? "" : p >= 90 ? "bad" : p >= 80 ? "warn" : "");
  const ago = (s) => { if (s == null) return "never"; s = Math.max(0, s); const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60);
    return d ? d + "d " + h + "h" : h ? h + "h " + m + "m" : m + "m"; };
  const clock = (ms) => new Date(ms).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  const CAL_ICON = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/></svg>';
  // The event happening now, else the next one within a day (all-day events only if nothing else).
  const nextEvent = () => { if (!D.cal) return null; const now = Date.now(), timed = D.cal.filter((e) => !e.allDay && e.end > now && e.start < now + 86400000);
    return timed[0] || null; };
  const up = (s) => (s == null ? "?" : s >= 86400 ? Math.floor(s / 86400) + "d" : s >= 3600 ? Math.floor(s / 3600) + "h" : Math.floor(s / 60) + "m");
  const bytes = (b) => { if (b == null) return "?"; const u = ["B", "KiB", "MiB", "GiB", "TiB"]; let i = 0; while (b >= 1024 && i < 4) { b /= 1024; i++; } return (b >= 100 ? Math.round(b) : b.toFixed(1)) + " " + u[i]; };
  const Bps = (b) => (b == null ? "?" : b >= 1e9 ? (b / 1e9).toFixed(1) + " GB/s" : b >= 1e6 ? (b / 1e6).toFixed(1) + " MB/s" : b >= 1e3 ? Math.round(b / 1e3) + " KB/s" : Math.round(b) + " B/s");
  const rate = (bps) => (bps == null ? "?" : bps >= 1e9 ? (bps / 1e9).toFixed(1) + " Gb/s" : bps >= 1e6 ? Math.round(bps / 1e6) + " Mb/s" : Math.round(bps / 1e3) + " kb/s");
  const ABBR = { Vaultwarden: "VW", "Paperless-ngx": "PL", Jellyfin: "JF", "YT Archive": "YT", "File Quantum": "FQ", "Pocket ID": "PI", Unifi: "UF", Gitea: "GT", "Argo CD": "AR", Headlamp: "HL", Grafana: "GF", Hubble: "HB", Adguard: "AG", "cert-manager": "CM", ExternalDNS: "ED", Romm: "RM", SearXNG: "SX", Syncthing: "ST", ezBookKeeping: "EZ", Nodes: "NE", Hoarder: "HO" };
  const abbr = (n) => { if (ABBR[n]) return ABBR[n]; const w = n.replace(/[^A-Za-z0-9 ]/g, " ").trim().split(/\s+/); return (w.length > 1 ? w[0][0] + w[1][0] : n.replace(/[^A-Za-z]/g, "").slice(0, 2)).toUpperCase(); };
  const proxy = (t, endpoint) => "/api/services/proxy?group=" + encodeURIComponent(t[0]) + "&service=" + encodeURIComponent(t[1]) + "&index=" + t[2] + "&endpoint=" + endpoint;
  // Homepage's own tiles, hidden once this has drawn, repeat every status check (40 of them) every few
  // seconds. From then on they get a ready answer here instead; `ask` is this script's real fetch.
  const ask = window.fetch.bind(window);
  window.fetch = (u, o) => (document.body.classList.contains("mix-on") && /^\/api\/siteMonitor\?/.test(String(u && u.url ? u.url : u))
    ? Promise.resolve(new Response('{"status":200,"latency":0}', { headers: { "Content-Type": "application/json" } })) : ask(u, o));
  const getJSON = (u) => ask(u).then((r) => (r.ok ? r.json() : null)).catch(() => null);
  // One PromQL query -> [{m: labels, v: number}], or null when nothing answered.
  const prom = (t, q) => getJSON(proxy(t, "query") + "&query=" + encodeURIComponent(JSON.stringify({ query: q })))
    .then((j) => (j && j.data && Array.isArray(j.data.result) ? j.data.result.map((s) => ({ m: s.metric || {}, v: parseFloat(s.value[1]) })) : null));
  // Many PromQL queries in one request (a page load used to make 36, which is slow on a poor
  // connection): each gets a label q with its number, and the answer is taken apart by it. If the one
  // big query does not answer (one bad query spoils it), they are asked one by one as before.
  async function promAll(t, qs) {
    const rows = await prom(t, qs.map((q, i) => 'label_replace(' + q + ', "q", "' + i + '", "", "")').join(" or "));
    if (!rows) return Promise.all(qs.map((q) => prom(t, q)));
    const out = qs.map(() => []);
    rows.forEach((x) => { const i = x.m.q; delete x.m.q; if (out[i]) out[i].push(x); });
    return out;
  }
  const by = (rows, key) => { const o = {}; (rows || []).forEach((r) => { o[r.m[key] || "_"] = r.v; }); return o; };
  const one = (rows) => (rows && rows.length ? rows[0].v : null);

  // Bars: CPU ice blue, memory lavender, disk grey (custom.css .mx-bar.mem / .dsk); amber and red
  // still take over past 80 and 90 %.
  function bar(p, cls) { const b = el("div", "mx-bar " + (cls || "")); const i = el("i", tone(p)); i.style.width = Math.max(0, Math.min(100, p || 0)) + "%"; b.appendChild(i); return b; }
  function mini(label, p) { // "cpu 10%" over a thin bar
    const w = el("div", "mx-mini"); const t = el("span", "mx-mini-t"); t.append(label + " "); add(t, el("b", tone(p), p == null ? "?" : Math.round(p) + "%"));
    return add(w, t, bar(p, "thin"));
  }

  // ---- data ---------------------------------------------------------------------------------
  const D = { svc: {}, mon: {}, code: {}, am: null };
  // Where an alert is, in words: a host, container or backup by name; a Talos node by its name, not its address.
  const NODE_BY_IP = { "10.10.30.51": "cp1", "10.10.30.52": "cp2", "10.10.30.53": "cp3", "10.10.30.61": "w1", "10.10.30.62": "w2", "10.10.30.63": "w3" };
  function where_(m) {
    const inst = m.instance ? (NODE_BY_IP[m.instance.split(":")[0]] || m.instance) : "";
    const pod = m.pod ? (m.namespace ? m.namespace + "/" : "") + m.pod.replace(/-[a-z0-9]{8,10}-[a-z0-9]{5}$/, "") : "";
    return [m.host, m.name, m.backup, m.datastore, pod || (m.namespace && !inst ? m.namespace : ""), m.node || inst, !m.host && !inst ? m.job : ""].filter(Boolean).filter((v, i, a) => a.indexOf(v) === i).slice(0, 2).join(" · ");
  }
  async function loadMetrics(onFirst) {
    const C = (q) => q, T = C;   // both are the central Prometheus now (CENTRAL, TALOS)
    const hw = 'max by (instance, chip_name) (node_hwmon_temp_celsius * on (instance, chip) group_left (chip_name) node_hwmon_chip_names)';
    const firing = 'ALERTS{alertstate="firing", alertname!~"Watchdog|InfoInhibitor"}';
    const rest = Promise.all([getJSON(proxy(TRUENAS, "pools")), getJSON(proxy(TRUENAS, "dataset")), getJSON(proxy(PBS, "status/datastore-usage")), getJSON("/api/widgets/kubernetes")]);
    const r = await promAll(CENTRAL, [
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
      // a 2-minute average: Proxmox is asked once a minute (the pve job), so it can't be fresher
      C('sum by (id) (rate(pve_network_receive_bytes[2m]))'), C('sum by (id) (rate(pve_network_transmit_bytes[2m]))'),
      C(firing), C('ALERTS_FOR_STATE'),
      C('time() - homelab_backup_last_success_timestamp_seconds'), C('homelab_backup_max_age_seconds'),
      C('up{job="unifipoller"}'),
      // The internet line right now, from the gateway (unpoller): the header's throughput pill
      C('sum(unpoller_device_wan_receive_rate_bytes)'), C('sum(unpoller_device_wan_transmit_rate_bytes)'),
      T('ALERTS{alertstate="firing", alertname!~"Watchdog|InfoInhibitor", cluster="talos"}'), T('ALERTS_FOR_STATE{cluster="talos"}'),
      T('max((1 - raidFreeSize{job="synology", raidName="Volume 1", cluster="talos"} / raidTotalSize{job="synology", raidName="Volume 1", cluster="talos"}) * 100)'),
      T('max(raidFreeSize{job="synology", raidName="Volume 1", cluster="talos"})'),
      T('sum(longhorn_node_storage_usage_bytes{cluster="talos"}) / sum(longhorn_node_storage_capacity_bytes{cluster="talos"}) * 100'),
      T('sum(longhorn_node_storage_capacity_bytes{cluster="talos"} - longhorn_node_storage_usage_bytes{cluster="talos"}) / 2'),
      T('kube_node_status_condition{condition="Ready", status="true", cluster="talos"}'),
      T('count(count by (name) (argocd_app_info{cluster="talos"}))'), T('count(count by (name) (argocd_app_info{sync_status="Synced", cluster="talos"}))'),
      T('count(count by (name) (argocd_app_info{health_status!~"Healthy|Progressing", cluster="talos"})) or vector(0)'),
      // The apps that are not both Synced and Healthy, with their state (the callout under the cluster)
      T('max by (name, sync_status, health_status, autosync_enabled) (argocd_app_info{cluster="talos"} unless argocd_app_info{cluster="talos", sync_status="Synced", health_status="Healthy"})'),
      T('time() - kube_cronjob_status_last_successful_time{cronjob=~"etcd-backup|backup-daily", cluster="talos"}'),
      T('min(certmanager_certificate_expiration_timestamp_seconds{cluster="talos"} - time()) / 86400'),
      // What each app namespace uses right now (the hover on the cluster's app chips).
      T('sum by (namespace) (rate(container_cpu_usage_seconds_total{container!="", image!="", cluster="talos"}[5m]))'),
      T('sum by (namespace) (container_memory_working_set_bytes{container!="", image!="", cluster="talos"})'),
    ]);
    const [nUp, nCpu, nMem, nDisk, nUpt, nLoad, nHw, gInfo, gUp, gCpu, gMem, gUpt, gRx, gTx, cAl, cFor, bAge, bMax, uniUp, wanRx, wanTx,
      tAl, tFor, synP, synF, lhP, lhF, kReady, argoN, argoS, argoSick, argoOff, cron, certD, nsCpu, nsMem] = r;
    if (r.every((x) => x == null) && D.at) return false;   // nothing answered: keep what is drawn, with its age
    D.ns = { cpu: by(nsCpu, "namespace"), mem: by(nsMem, "namespace") };
    D.central = nUp != null; D.talos = Array.isArray(kReady) && kReady.length > 0;   // the cluster's node metrics reach the central Prometheus
    D.node = { up: by(nUp, "instance"), cpu: by(nCpu, "instance"), mem: by(nMem, "instance"), disk: by(nDisk, "instance"), upt: by(nUpt, "instance"), load: by(nLoad, "instance") };
    D.temp = {}; (nHw || []).forEach((s) => { const k = /coretemp|k10temp|zenpower/.test(s.m.chip_name) ? "cpu" : /amdgpu|i915|xe|radeon|nouveau/.test(s.m.chip_name) ? "gpu" : /nvme|drivetemp/.test(s.m.chip_name) ? "nvme" : null;
      if (!k) return; const h = (D.temp[s.m.instance] = D.temp[s.m.instance] || {}); h[k] = Math.max(h[k] || 0, s.v); });
    const gu = by(gUp, "id"), gc = by(gCpu, "id"), gm = by(gMem, "id"), gt = by(gUpt, "id"), grx = by(gRx, "id"), gtx = by(gTx, "id");
    D.vms = (gInfo || []).filter((s) => !(s.m.template === "1" || /(^|;)template(;|$)/.test(s.m.tags || "") || /cloud$/.test(s.m.name || ""))).map((s) => ({ id: s.m.id, name: s.m.name, node: s.m.node, up: gu[s.m.id], cpu: gc[s.m.id], mem: gm[s.m.id], upt: gt[s.m.id], rx: grx[s.m.id], tx: gtx[s.m.id] }));
    const fired = (al, fr, where) => { const since = {}; (fr || []).forEach((s) => { since[JSON.stringify(Object.assign({}, s.m, { __name__: undefined }))] = s.v; });
      return (al || []).map((s) => { const k = Object.assign({}, s.m, { __name__: undefined, alertstate: undefined }); return { name: s.m.alertname, sev: s.m.severity || "warning",
        what: where_(s.m), since: since[JSON.stringify(k)], where }; }); };
    // The central Prometheus also holds the cluster's alerts: one line per alert and place.
    const seen = new Set(); D.alerts = fired(tAl, tFor, "talos").concat(fired(cAl, cFor, "lab")).filter((a) => { const k = a.name + "|" + a.what; if (seen.has(k)) return false; seen.add(k); return true; });
    D.backups = {}; const mx = by(bMax, "backup"); (bAge || []).forEach((s) => { D.backups[s.m.backup] = { age: s.v, max: mx[s.m.backup] }; });
    (cron || []).forEach((s) => { D.backups[s.m.cronjob] = { age: s.v, max: 2 * 86400 }; });
    D.unifiUp = one(uniUp);
    D.wan = { rx: one(wanRx), tx: one(wanTx) };
    D.syn = { p: one(synP), free: one(synF) }; D.lh = { p: one(lhP), free: one(lhF) };
    D.kready = {}; (kReady || []).forEach((s) => { D.kready[s.m.node] = s.v === 1; });
    D.argo = { n: one(argoN), synced: one(argoS), sick: one(argoSick),
      // name, sync and health per app that isn't Synced + Healthy; manual = an app that only syncs when you press Sync (cilium)
      off: (argoOff || []).map((s) => ({ name: s.m.name, sync: s.m.sync_status, health: s.m.health_status, manual: s.m.autosync_enabled === "false" }))
        .sort((a, b) => a.manual - b.manual || a.name.localeCompare(b.name)) }; D.certDays = one(certD);
    D.at = Date.now();
    onFirst();   // draw now; the storage numbers (TrueNAS takes the longest) follow
    const [pools, ds, pbs, k8s] = await rest;
    D.pools = Array.isArray(pools) && Array.isArray(ds) ? pools.filter((p) => p.name !== "boot-pool").map((p) => { const d = ds.find((x) => x.pool === p.name && x.name === p.name);
      const u = d && d.used ? d.used.parsed : null, f = d && d.available ? d.available.parsed : null; return { name: p.name, healthy: p.healthy, used: u, free: f, p: u != null && f != null ? (100 * u) / (u + f) : null }; }) : null;
    const pd = pbs && Array.isArray(pbs.data) ? pbs.data : Array.isArray(pbs) ? pbs : null;
    D.pbs = pd ? pd.map((s) => ({ name: s.store, p: s.total ? (100 * s.used) / s.total : null, free: s.avail })) : null;
    // PBS's status dot: its API answered with datastores (see PBS_BY_API).
    PBS_BY_API.forEach((n) => { D.mon[n] = D.pbs ? "ok" : "bad"; D.code[n] = null; });
    D.k8s = k8s && Array.isArray(k8s.nodes) ? k8s : null;
    return true;
  }
  async function loadServices() {
    const g = await getJSON("/api/services"); if (!Array.isArray(g)) return;
    const walk = (groups) => groups.forEach((gr) => { (gr.services || []).forEach((s) => { D.svc[s.name] = Object.assign({ group: gr.name }, s); }); walk(gr.groups || []); });
    walk(g);
    if (ready) draw();
    // One check per tile, each given 10 s: a host that is down must not hold up the rest. Each dot
    // shows as soon as its own check answers (redraws batched every 250 ms), not when the slowest
    // check is done.
    await Promise.all(Object.values(D.svc).filter((s) => !PBS_BY_API.includes(s.name)).map((s) => {
      const ac = new AbortController(); const t = setTimeout(() => ac.abort(), 10000);
      return ask("/api/siteMonitor?groupName=" + encodeURIComponent(s.group) + "&serviceName=" + encodeURIComponent(s.name), { signal: ac.signal })
        .then((r) => (r.status === 400 ? { none: true } : r.ok ? r.json() : null)).catch(() => null)
        .then((j) => { clearTimeout(t); D.mon[s.name] = j && j.none ? null : j && typeof j.status === "number" ? (j.status < 400 ? "ok" : "bad") : "bad";
          D.code[s.name] = j && typeof j.status === "number" && j.status >= 400 ? j.status : null; drawSoon(); });
    }));
  }
  // Alertmanager's view of what is firing: summary, description, its own link. Fetched beside the
  // numbers, never in their way: given 6 s, and the page draws without it.
  async function loadAlertmanager() {
    const ac = new AbortController(); const t = setTimeout(() => ac.abort(), 6000);
    const u = "/api/services/proxy?group=" + encodeURIComponent(AM[0]) + "&service=" + encodeURIComponent(AM[1]) + "&index=" + AM[2];
    const j = await fetch(u, { signal: ac.signal }).then((r) => (r.ok ? r.json() : null)).catch(() => null); clearTimeout(t);
    if (!Array.isArray(j)) return;
    D.am = j.filter((a) => a && a.labels && !/^(Watchdog|InfoInhibitor)$/.test(a.labels.alertname)).map((a) => ({ name: a.labels.alertname, what: where_(a.labels),
      summary: (a.annotations && (a.annotations.summary || a.annotations.title)) || "", desc: (a.annotations && (a.annotations.description || a.annotations.message)) || "" }));
  }
  // The Alertmanager line for one alert: same name and place, or the only one with that name.
  function amFor(a) {
    if (!D.am) return null;
    const same = D.am.filter((x) => x.name === a.name);
    return same.find((x) => x.what === a.what) || (same.length === 1 ? same[0] : null);
  }
  const amLink = (name) => ALERTMANAGER + "/#/alerts?silenced=false&inhibited=false&filter=" + encodeURIComponent('{alertname="' + name + '"}');
  // ---- calendar: a small iCal (.ics) reader for today and tomorrow ---------------------------
  // Enough of RFC 5545 for Google, iCloud and Outlook feeds: folded lines, all-day and timed events,
  // TZID (IANA names, and the common Windows names Outlook uses), RRULE (DAILY / WEEKLY / MONTHLY /
  // YEARLY with INTERVAL, COUNT, UNTIL, BYDAY, BYMONTHDAY, BYMONTH), EXDATE, moved or changed single
  // occurrences (RECURRENCE-ID) and cancelled ones. Anything it can't read is skipped, not guessed.
  const WIN_TZ = { "Mountain Standard Time": "America/Denver", "US Mountain Standard Time": "America/Phoenix", "Pacific Standard Time": "America/Los_Angeles",
    "Central Standard Time": "America/Chicago", "Eastern Standard Time": "America/New_York", "UTC": "UTC", "GMT Standard Time": "Europe/London" };
  const tzOk = (tz) => { try { new Intl.DateTimeFormat("en-US", { timeZone: tz }); return true; } catch (e) { return false; } };
  const zoneOf = (tz) => (!tz ? null : tzOk(tz) ? tz : WIN_TZ[tz] || null);
  const partsIn = (ms, tz) => { const o = {}; new Intl.DateTimeFormat("en-US", { timeZone: tz, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric" })
    .formatToParts(new Date(ms)).forEach((p) => { o[p.type] = +p.value; }); return o; };
  // A wall-clock time in a zone -> epoch ms (null zone = this browser's zone, "UTC" = UTC).
  function wallToMs(y, mo, d, h, mi, s, tz) {
    if (!tz) return new Date(y, mo - 1, d, h, mi, s).getTime();
    const guess = Date.UTC(y, mo - 1, d, h, mi, s);
    let ms = guess;
    for (let i = 0; i < 2; i++) { const p = partsIn(ms, tz); ms += guess - Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second); }
    return ms;
  }
  const unesc = (v) => v.replace(/\\n/gi, " ").replace(/\\([,;\\])/g, "$1").trim();
  // DTSTART-style value -> { ms, allDay, tz, y, mo, d, h, mi, s }
  function icalTime(v, params) {
    const m = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$/.exec((v || "").trim()); if (!m) return null;
    const [y, mo, d] = [+m[1], +m[2], +m[3]];
    if (!m[4] || params.VALUE === "DATE") return { allDay: true, y, mo, d, h: 0, mi: 0, s: 0, tz: null, ms: new Date(y, mo - 1, d).getTime() };
    const tz = m[7] ? "UTC" : zoneOf(params.TZID);
    const t = { allDay: false, y, mo, d, h: +m[4], mi: +m[5], s: +m[6], tz };
    t.ms = wallToMs(y, mo, d, t.h, t.mi, t.s, tz); return t;
  }
  function parseIcs(text) {
    const lines = text.replace(/\r?\n[ \t]/g, "").split(/\r?\n/), evs = []; let cur = null;
    lines.forEach((ln) => {
      if (ln === "BEGIN:VEVENT") { cur = { exdate: [] }; return; }
      if (ln === "END:VEVENT") { if (cur) evs.push(cur); cur = null; return; }
      if (!cur) return;
      const i = ln.indexOf(":"); if (i < 0) return;
      const head = ln.slice(0, i).split(";"), name = head[0].toUpperCase(), val = ln.slice(i + 1), params = {};
      head.slice(1).forEach((p) => { const [k, v] = p.split("="); params[k.toUpperCase()] = (v || "").replace(/^"|"$/g, ""); });
      if (name === "SUMMARY") cur.title = unesc(val);
      else if (name === "LOCATION") cur.where = unesc(val);
      else if (name === "UID") cur.uid = val;
      else if (name === "STATUS") cur.status = val.toUpperCase();
      else if (name === "DTSTART") cur.start = icalTime(val, params);
      else if (name === "DTEND") cur.end = icalTime(val, params);
      else if (name === "DURATION") cur.dur = val;
      else if (name === "RRULE") cur.rrule = Object.fromEntries(val.split(";").map((kv) => kv.split("=")).map(([k, v]) => [k.toUpperCase(), v]));
      else if (name === "EXDATE") val.split(",").forEach((x) => { const t = icalTime(x, params); if (t) cur.exdate.push(t.ms); });
      else if (name === "RECURRENCE-ID") cur.recur = icalTime(val, params);
    });
    return evs.filter((e) => e.start);
  }
  const durMs = (v) => { const m = /^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/.exec(v || ""); if (!m) return 0;
    return (m[1] === "-" ? -1 : 1) * ((+m[2] || 0) * 604800 + (+m[3] || 0) * 86400 + (+m[4] || 0) * 3600 + (+m[5] || 0) * 60 + (+m[6] || 0)) * 1000; };
  const DOW = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"];
  // The start times (ms) of one recurring event that begin before `to`; walks day by day from its
  // first day in its own zone, so COUNT and INTERVAL come out right. Capped at 40 years of days.
  function occurrences(e, to) {
    const r = e.rrule, s = e.start, out = [];
    const freq = r.FREQ, iv = Math.max(1, +r.INTERVAL || 1), count = r.COUNT ? +r.COUNT : Infinity;
    const until = r.UNTIL ? (icalTime(r.UNTIL, {}) || {}).ms : Infinity;
    const byday = r.BYDAY ? r.BYDAY.split(",").map((x) => { const m = /^([+-]?\d+)?([A-Z]{2})$/.exec(x); return m ? { n: m[1] ? +m[1] : 0, d: DOW.indexOf(m[2]) } : null; }).filter(Boolean) : null;
    const bymd = r.BYMONTHDAY ? r.BYMONTHDAY.split(",").map(Number) : null, bymo = r.BYMONTH ? r.BYMONTH.split(",").map(Number) : null;
    if (!/^(DAILY|WEEKLY|MONTHLY|YEARLY)$/.test(freq)) return [s.ms];
    const day0 = Date.UTC(s.y, s.mo - 1, s.d), wd0 = new Date(day0).getUTCDay(), mon0 = (wd0 + 6) % 7;
    let n = 0;
    for (let k = 0; k < 14610; k++) {
      const dt = new Date(day0 + k * 86400000), y = dt.getUTCFullYear(), mo = dt.getUTCMonth() + 1, d = dt.getUTCDate(), wd = dt.getUTCDay();
      const dim = new Date(Date.UTC(y, mo, 0)).getUTCDate();
      const nth = Math.floor((d - 1) / 7) + 1, nthLast = -(Math.floor((dim - d) / 7) + 1);
      const dayOk = (b) => b.d === wd && (!b.n || b.n === nth || b.n === nthLast);
      let ok;
      if (freq === "DAILY") ok = k % iv === 0 && (!byday || byday.some(dayOk)) && (!bymo || bymo.includes(mo));
      else if (freq === "WEEKLY") ok = Math.floor((k + mon0) / 7) % iv === 0 && (byday ? byday.some((b) => b.d === wd) : wd === wd0);
      else if (freq === "MONTHLY") { const md = (y - s.y) * 12 + mo - s.mo;
        ok = md % iv === 0 && (bymd ? bymd.some((x) => x === d || dim + x + 1 === d) : byday ? byday.some(dayOk) : d === s.d); }
      else { ok = (y - s.y) % iv === 0 && (bymo ? bymo.includes(mo) : mo === s.mo) && (bymd ? bymd.includes(d) : byday ? byday.some(dayOk) : d === s.d); }
      if (!ok) continue;
      const ms = s.allDay ? new Date(y, mo - 1, d).getTime() : wallToMs(y, mo, d, s.h, s.mi, s.s, s.tz);
      if (ms < s.ms) continue;
      if (ms > until || n >= count || ms >= to) break;
      n++; out.push(ms);
    }
    return out;
  }
  // Every event that overlaps [from, to), sorted: { title, where, start, end, allDay }.
  function eventsBetween(text, from, to) {
    const evs = parseIcs(text), moved = {}, out = [];
    evs.filter((e) => e.recur).forEach((e) => { (moved[e.uid] = moved[e.uid] || []).push(e.recur.ms); });
    evs.forEach((e) => {
      if (e.status === "CANCELLED") return;
      const len = e.end ? e.end.ms - e.start.ms : e.dur ? durMs(e.dur) : e.start.allDay ? 86400000 : 0;
      const starts = e.rrule && !e.recur ? occurrences(e, to).filter((ms) => !e.exdate.includes(ms) && !(moved[e.uid] || []).includes(ms)) : [e.start.ms];
      starts.forEach((ms) => { const end = ms + len; if (end > from && ms < to) out.push({ title: e.title || "(no title)", where: e.where || "", start: ms, end, allDay: e.start.allDay }); });
    });
    return out.sort((a, b) => a.start - b.start || (b.allDay ? 1 : 0) - (a.allDay ? 1 : 0));
  }

  // Today's and tomorrow's events from the Calendar tile's iCal feeds (CAL), every 10 minutes.
  async function loadCalendar() {
    const d0 = new Date(); d0.setHours(0, 0, 0, 0);
    const feeds = await Promise.all(CAL[3].map((name) => {
      const ac = new AbortController(); const tm = setTimeout(() => ac.abort(), 8000);
      const u = "/api/services/proxy?group=" + encodeURIComponent(CAL[0]) + "&service=" + encodeURIComponent(CAL[1]) + "&index=" + CAL[2] + "&endpoint=" + encodeURIComponent(name);
      return fetch(u, { signal: ac.signal }).then((r) => (r.ok ? r.json() : null)).catch(() => null).then((j) => { clearTimeout(tm); return j; });
    }));
    const texts = feeds.filter((j) => j && typeof j.data === "string" && j.data.indexOf("BEGIN:VCALENDAR") >= 0).map((j) => j.data);
    if (!texts.length) { D.cal = null; return; }
    D.cal = [].concat(...texts.map((x) => eventsBetween(x, d0.getTime(), d0.getTime() + 2 * 86400000))).sort((a, b) => a.start - b.start);
  }
  async function loadWeather() {
    const u = "https://api.open-meteo.com/v1/forecast?latitude=" + WEATHER.lat + "&longitude=" + WEATHER.lon + "&timezone=" + encodeURIComponent(WEATHER.tz) +
      "&temperature_unit=fahrenheit&current=temperature_2m,weather_code&forecast_days=1";   // now only: no forecast
    const j = await getJSON(u); if (!j || !j.current) return;
    D.weather = { t: j.current.temperature_2m, code: j.current.weather_code };
  }
  // Falling from the sky right now (WMO weather codes): the header shows an icon and turns blue.
  const WET = (c) => (c == null || c < 51 ? null : c <= 67 || (c >= 80 && c <= 82) ? "rain" : c <= 77 || (c >= 85 && c <= 86) ? "snow" : c >= 95 ? "storm" : null);
  const WET_ICON = {
    rain: '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M7 15a4 4 0 0 1 .5-8 5.5 5.5 0 0 1 10.6 1.5A3.3 3.3 0 0 1 17.5 15z"/><path d="M9 18l-1 3M13 18l-1 3M17 18l-1 3"/></svg>',
    snow: '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M12 3v18M4.2 7.5l15.6 9M19.8 7.5l-15.6 9"/></svg>',
    storm: '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M7 14a4 4 0 0 1 .5-8 5.5 5.5 0 0 1 10.6 1.5A3.3 3.3 0 0 1 17.5 14"/><path d="M13 12l-3 5h4l-2 4"/></svg>',
  };
  const WMO = (c) => (c == null ? "" : c === 0 ? "clear" : c <= 2 ? "partly cloudy" : c === 3 ? "cloudy" : c <= 48 ? "fog" : c <= 57 ? "drizzle" : c <= 67 ? "rain" : c <= 77 ? "snow" : c <= 82 ? "showers" : c <= 86 ? "snow showers" : "storms");

  // ---- health: six scores out of 100, each with its reasons ----------------------------------
  const CAT = [["Storage", /TrueNAS|Synology|PBS|Longhorn|Disk|Storage|Pool|Volume|Raid|Datastore|NFS|Filesystem|Smart/i],
    ["Backups", /Backup|Restore|Snapshot|Mirror/i], ["Network", /UniFi|Dns|Bind|Tailscale|Endpoint|Wan|Probe|Blackbox|Network/i],
    ["Security", /Cert|Ssl|Tls|Secret|Rotation|Drift|Lynis/i], ["Cluster", /Kube|etcd|Argo|Cilium|Talos|Pod|Deployment|StatefulSet|Daemon|CPUThrottling|Job/i],
    ["Compute", /./]];
  function health() {
    const s = {}; ["Compute", "Storage", "Backups", "Network", "Cluster", "Security"].forEach((k) => { s[k] = { score: 100, why: [] }; });
    const hit = (k, n, why) => { s[k].score -= n; s[k].why.push(why + " (−" + Math.round(n) + ")"); };
    D.alerts.forEach((a) => { const k = CAT.find((c) => c[1].test(a.name))[0], am = amFor(a);
      hit(k, a.sev === "critical" ? 20 : a.sev === "info" ? 2 : 6, a.name + (a.what ? " · " + a.what : "") + (am && am.summary ? ": " + am.summary : "")); });
    Object.keys(D.node.up).forEach((h) => { if (D.node.up[h] === 0) hit("Compute", 15, h + " down"); else if (D.node.mem[h] >= 85) hit("Compute", 2, h + " memory at " + Math.round(D.node.mem[h]) + " %"); });
    D.vms.forEach((v) => { if (v.up === 0) hit("Compute", 5, v.name + " stopped"); });
    storeRows().forEach((r) => { if (r.p >= 85) hit("Storage", Math.min(30, (r.p - 80) * 1.5), r.name + " at " + r.p.toFixed(r.p >= 99 ? 1 : 0) + " %"); });
    Object.keys(D.backups).forEach((b) => { const x = D.backups[b]; if (x.max && x.age > x.max) hit("Backups", 10, b + " last good " + ago(x.age) + " ago"); });
    if (D.unifiUp === 0) hit("Network", 10, "UniFi poller not answering");
    if (D.k8s) D.k8s.nodes.forEach((n) => { if (n.ready === false) hit("Cluster", 15, n.name + " not ready"); });
    if (D.argo.sick) hit("Cluster", 5 * D.argo.sick, D.argo.sick + " Argo CD apps unhealthy");
    if (D.argo.n != null && D.argo.synced != null && D.argo.synced < D.argo.n) { const out = D.argo.off.filter((a) => a.sync !== "Synced").map((a) => a.name);
      hit("Cluster", 2 * (D.argo.n - D.argo.synced), D.argo.n - D.argo.synced + " apps out of sync" + (out.length ? ": " + out.join(", ") : "")); }
    if (D.certDays != null) { if (D.certDays < 14) hit("Security", 10, "a certificate expires in " + Math.floor(D.certDays) + " d"); else s.Security.ok = "Certificates fine (" + Math.floor(D.certDays) + " d)."; }
    if (!D.central) hit("Compute", 30, "central Prometheus not answering");
    if (!D.talos) hit("Cluster", 30, "no cluster metrics reaching the central Prometheus");
    Object.values(s).forEach((x) => { x.score = Math.max(0, Math.round(x.score)); });
    return s;
  }
  function storeRows() {
    const rows = [];
    (D.pools || []).forEach((p) => rows.push({ name: p.name, where: "TrueNAS", p: p.p, sub: p.free != null ? bytes(p.free) + " free" : "", href: "https://truenas.hughboi.cc" }));
    if (D.syn.p != null) rows.push({ name: "Synology", where: "volume1", p: D.syn.p, sub: bytes(D.syn.free) + " free", href: "https://synology.hughboi.cc" });
    (D.pbs || []).forEach((p) => rows.push({ name: "PBS", where: p.name, p: p.p, sub: bytes(p.free) + " free", href: "https://pbs.hughboi.cc" }));
    if (D.lh.p != null) rows.push({ name: "Longhorn", where: "2 copies", p: D.lh.p, sub: bytes(D.lh.free) + " usable", href: "https://longhorn.hughboi.cc" });
    return rows.filter((r) => r.p != null);
  }

  // ---- drawing ------------------------------------------------------------------------------
  const color = (sc) => (sc >= 85 ? "ok" : sc >= 50 ? "warn" : "bad");
  function header(h) {
    const hd = el("header", "mx-head");
    // Collapsed (custom.css, under 1100px): the title, the date and time, then the weather stacked on
    // the left, and the internet pill, bell, bookmarks and theme in the top right corner.
    const left = add(el("div", "mx-brand"), el("span", "mx-title", "homelab"),
      el("span", "mx-date", new Date().toLocaleString("en-US", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: true }).replace(/,/g, " ·")));
    const right = el("div", "mx-tools");
    const old = D.at ? Date.now() - D.at : 0;
    if (old > 90000) left.appendChild(el("span", "mx-date mx-old", "numbers from " + ago(old / 1000) + " ago, updating\u2026"));
    // The weather sits right after the date and time, wide or condensed
    if (D.weather) { const w = D.weather, wet = WET(w.code); const box = el("div", "mx-weather" + (wet ? " wet" : "")); box.title = WEATHER.where + ", now";
      if (wet) { const ic = el("span", "mx-wet"); ic.innerHTML = WET_ICON[wet]; box.appendChild(ic); }
      left.appendChild(add(box, el("b", null, Math.round(w.t) + "\u00b0F"), el("span", "mx-dim", WEATHER.name + " \u00b7 " + WMO(w.code)))); }
    const nx = nextEvent();
    if (nx) { const now = Date.now(), on = nx.start <= now;
      const pill = add(el("div", "mx-weather mx-next" + (on ? " on" : "")), el("span", "mx-cal-ic"), el("b", null, nx.allDay ? "all day" : clock(nx.start)),
        el("span", "mx-dim", nx.title + " \u00b7 " + (on ? "now" : "in " + ago((nx.start - now) / 1000))));
      pill.firstChild.innerHTML = CAL_ICON; pill.title = nx.title + (nx.where ? " \u00b7 " + nx.where : "");
      right.appendChild(pill);
      // The same pill under the weather for the collapsed header (only one of the two shows)
      const p2 = pill.cloneNode(true); p2.classList.add("mx-next-col"); left.appendChild(p2); }
    const bell = link("mx-bell", ALERTMANAGER, ""); bell.title = "Alertmanager"; bell.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/></svg>';
    if (D.alerts.length) bell.appendChild(el("span", "mx-badge", String(D.alerts.length)));
    // The internet line at a glance (top right): download and upload in bits, like the ISP counts.
    // Upload turns amber above 16 Mb/s: the line's upload is 20 Mb/s.
    if (D.wan && (D.wan.rx != null || D.wan.tx != null)) {
      const bits = (b) => (b == null ? "?" : b * 8 >= 1e9 ? (b * 8 / 1e9).toFixed(1) + " Gb/s" : b * 8 >= 1e6 ? (b * 8 / 1e6).toFixed(b * 8 >= 1e8 ? 0 : 1) + " Mb/s" : Math.round(b * 8 / 1e3) + " kb/s");
      const wan = add(link("mx-weather mx-wan", UNIFI_URL, ""), add(el("span"), el("i", "rx", "\u2193 "), el("b", null, bits(D.wan.rx))),
        add(el("span", D.wan.tx != null && D.wan.tx * 8 > 16e6 ? "warn" : ""), el("i", "tx", "\u2191 "), el("b", null, bits(D.wan.tx))));
      wan.title = "Internet now (UniFi gateway): download " + bits(D.wan.rx) + ", upload " + bits(D.wan.tx) + ". Opens UniFi.";
      right.insertBefore(wan, right.firstChild);
    }
    right.appendChild(bell);
    const bm = el("button", "mx-bell mx-bm"); bm.type = "button"; bm.title = "Bookmarks"; bm.setAttribute("aria-label", "Bookmarks");
    bm.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/></svg>';
    bm.onclick = (e) => { e.stopPropagation(); document.body.classList.toggle("bm-open"); };
    right.appendChild(bm);
    // Theme: the palette button opens the list; picking one applies it at once and remembers it.
    const tw = el("div", "mx-themes"), tb = el("button", "mx-bell mx-theme-btn"); tb.type = "button"; tb.title = "Theme"; tb.setAttribute("aria-label", "Theme");
    tb.setAttribute("aria-expanded", String(themeOpen));
    tb.innerHTML = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 22a10 10 0 1 1 10-10c0 2.8-2.2 4-4 4h-2.2a1.8 1.8 0 0 0-1.3 3.1A1.8 1.8 0 0 1 12 22z"/><circle cx="7.5" cy="10.5" r="1.2"/><circle cx="11" cy="6.8" r="1.2"/><circle cx="16" cy="8" r="1.2"/></svg>';
    tb.onclick = (e) => { e.stopPropagation(); themeOpen = !themeOpen; draw(); };
    tw.appendChild(tb);
    if (themeOpen) { const m = el("div", "mx-theme-menu"); m.onclick = (e) => e.stopPropagation();
      THEMES.forEach(([id, name, sw]) => { const o = add(el("button", id === theme ? "on" : ""), add(el("span", "mx-swatch"), ...sw.map((c) => { const i = el("i"); i.style.background = c; return i; })),
        el("span", null, name), id === "ice" ? el("small", null, "default") : null); o.type = "button";
        o.onclick = () => { theme = id; store.set("mx-theme", id); applyTheme(); themeOpen = false; draw(); }; m.appendChild(o); });
      tw.appendChild(m); }
    right.appendChild(tw);
    return add(hd, left, right);
  }
  function rail(h) {
    const r = el("aside", "mx-panel mx-rail"); r.setAttribute("aria-label", "Status");
    const vals = Object.values(h), avg = vals.reduce((a, b) => a + b.score, 0) / vals.length, worst = Math.min(...vals.map((x) => x.score));
    const state = worst >= 85 ? "Healthy" : worst >= 50 ? "Degraded" : "Critical";
    const ring = document.createElementNS("http://www.w3.org/2000/svg", "svg"); ring.setAttribute("viewBox", "0 0 58 58"); ring.setAttribute("class", "mx-ring " + color(worst));
    ring.innerHTML = '<circle cx="29" cy="29" r="26" class="t"/><circle cx="29" cy="29" r="26" class="f" stroke-dasharray="' + (163.4 * avg / 100).toFixed(1) + ' 999" transform="rotate(-90 29 29)"/>' +
      // The number the ring is filled to (the average), in the middle of it: shown on hover (custom.css)
      '<text x="29" y="29" class="n" text-anchor="middle" dominant-baseline="central">' + Math.round(avg) + '</text>';
    const hostsUp = Object.values(D.node.up).filter((v) => v === 1).length, hostsAll = Object.keys(D.node.up).length;
    const apps = Object.keys(D.mon).filter((k) => D.mon[k]), appsOk = apps.filter((k) => D.mon[k] === "ok").length;
    // The summary line; hover (or focus) it for what is down: hosts, stopped VMs, apps not answering.
    const downH = Object.keys(D.node.up).filter((k) => D.node.up[k] !== 1), downV = D.vms.filter((v) => v.up === 0).map((v) => v.name),
      downA = apps.filter((k) => D.mon[k] === "bad").map((k) => k + (D.code[k] ? " (" + D.code[k] + ")" : " (no answer)"));
    const sum = add(el("button", "mx-sum"), el("span", "mx-dim", hostsUp + "/" + hostsAll + " hosts · " + appsOk + "/" + apps.length + " apps · " + D.alerts.length + " alerts")); sum.type = "button";
    const lines = [["Hosts down", downH], ["VMs stopped", downV], ["Apps not answering", downA]].filter((x) => x[1].length);
    sum.appendChild(add(el("span", "mx-tip"), ...(lines.length ? lines.map(([t, l]) => add(el("span", "mx-tip-l"), el("b", null, t), el("span", "mx-dim", l.join(", "))))
      : [el("span", "mx-dim", "Every host, VM and app is answering.")])));
    // The ring and the word: hover either for how the score works, click for the docs page.
    const ringA = link("mx-score", SCORE_DOC); ringA.setAttribute("aria-label", state + ": how the score works"); ringA.appendChild(ring);
    const word = link("mx-score mx-state-t", SCORE_DOC, state);
    const how = add(el("span", "mx-tip mx-score-tip"),
      add(el("span", "mx-tip-h"), el("span", null, "How this is scored"), el("span", color(worst), "worst " + worst + " · avg " + Math.round(avg))),
      el("span", "mx-dim", "Each chip starts at 100. A firing alert takes 20 (critical), 6 (warning) or 2 (info) off the chip its name fits; hosts down, stopped VMs, full storage, stale backups, unhealthy Argo CD apps and expiring certificates take points too."),
      el("span", "mx-dim", "85+ green, 50\u201384 amber, under 50 red. The word follows the worst chip; the ring fills to the average."),
      el("span", "mx-tip-more", "Click for the full rules \u2197"));
    add(r, add(el("div", "mx-state"), ringA, add(el("div"), word, sum), how));
    const chips = el("div", "mx-chips");
    Object.keys(h).forEach((k) => { const x = h[k]; const c = add(el("button", "mx-chip"), el("i", color(x.score)), document.createTextNode(k)); c.type = "button";
      const tip = add(el("span", "mx-tip"), add(el("span", "mx-tip-h"), el("span", null, k), el("span", color(x.score), x.score + " / 100")), bar(x.score, "thin"),
        el("span", "mx-dim", x.why.length ? x.why.slice(0, 4).join(". ") + (x.why.length > 4 ? ". +" + (x.why.length - 4) + " more" : "") + "." : x.ok || "Nothing to report."));
      c.appendChild(tip); c.setAttribute("aria-label", k + ": " + x.score + " of 100"); chips.appendChild(c); });
    add(r, chips);
    const al = D.alerts.slice().sort((a, b) => (a.sev === "critical" ? 0 : 1) - (b.sev === "critical" ? 0 : 1) || (b.since || 0) - (a.since || 0));
    r.appendChild(el("h2", null, al.length ? "FIRING · " + al.length : "FIRING · none"));
    const list = el("div", "mx-list"); const now = Date.now() / 1000;
    // Each alert: name, where and since, then Alertmanager's summary in plain words; hover for the
    // description, click for the alert in Alertmanager.
    al.slice(0, 6).forEach((a) => { const am = amFor(a);
      const row = add(link("mx-alert", amLink(a.name)), el("i", a.sev === "critical" ? "bad" : a.sev === "info" ? "" : "warn"),
        add(el("div"), el("span", null, a.name), el("span", "mx-dim", [a.what, a.where === "talos" ? "talos" : "", a.since ? ago(now - a.since) + " ago" : ""].filter(Boolean).join(" · ")),
          am && am.summary ? el("span", "mx-sumline", am.summary) : null));
      if (am && (am.desc || am.summary)) row.title = am.desc || am.summary;
      list.appendChild(row); });
    if (al.length > 6) list.appendChild(link("mx-more", ALERTMANAGER, "+ " + (al.length - 6) + " more"));
    r.appendChild(list);
    r.appendChild(el("h2", null, "STORAGE"));
    storeRows().forEach((s) => add(r, add(link("mx-store", s.href), add(el("div", "mx-store-h"), add(el("span"), document.createTextNode(s.name + " "), el("span", "mx-dim", "· " + s.where)),
      el("b", tone(s.p), (s.p >= 99 ? s.p.toFixed(1) : Math.round(s.p)) + "%")), bar(s.p), el("span", "mx-dim", s.sub))));
    // Today: under storage, the rest of today's events and tomorrow's first; hidden with no feed.
    if (D.cal) { const now = Date.now(), d1 = new Date(); d1.setHours(24, 0, 0, 0); const end1 = d1.getTime();
      const today = D.cal.filter((e) => e.start < end1 && e.end > now), tmrw = D.cal.filter((e) => e.start >= end1 && !e.allDay)[0] || D.cal.filter((e) => e.start >= end1)[0];
      r.appendChild(el("h2", null, today.length ? "TODAY \u00b7 " + today.length : "TODAY"));
      if (!today.length) r.appendChild(el("span", "mx-dim mx-cal-none", "Nothing else today."));
      else { const l = el("div", "mx-list"); today.slice(0, 6).forEach((e) => { const on = e.start <= now && !e.allDay;
        l.appendChild(add(el("div", "mx-cal" + (on ? " on" : "")), el("b", null, e.allDay ? "all day" : clock(e.start)),
          add(el("div"), el("span", null, e.title), el("span", "mx-dim", [e.where, e.allDay ? "" : on ? "now \u00b7 until " + clock(e.end) : "in " + ago((e.start - now) / 1000)].filter(Boolean).join(" \u00b7 "))))); });
        if (today.length > 6) l.appendChild(el("span", "mx-dim", "+ " + (today.length - 6) + " more")); r.appendChild(l); }
      if (tmrw) r.appendChild(el("span", "mx-dim mx-cal-next", "Tomorrow: " + (tmrw.allDay ? "all day" : clock(tmrw.start)) + " " + tmrw.title)); }
    // Backups: a chip above (its score and reasons on hover); the details are the Grafana "Backups" dashboard, linked at the bottom.
    return r;
  }
  let flipTab = 0, flipAuto = true;
  function matrix() {
    const p = el("section", "mx-panel mx-matrix");
    const tabs = el("div", "mx-tabs"), names = ["Proxmox", "Talos"];
    names.forEach((n, i) => { const t = el("button", i === flipTab ? "on" : "", n); t.type = "button"; t.onclick = () => { flipTab = i; flipAuto = false; draw(); }; tabs.appendChild(t); });
    // Pause / resume the switching between the two views; picking a tab pauses it too.
    const pz = el("button", "mx-pause"); pz.type = "button"; pz.title = flipAuto ? "Pause switching" : "Resume switching"; pz.setAttribute("aria-label", pz.title);
    pz.innerHTML = flipAuto ? '<svg viewBox="0 0 10 10" width="10" height="10" aria-hidden="true"><rect x="1.5" y="1" width="2.4" height="8" rx=".6" fill="currentColor"/><rect x="6.1" y="1" width="2.4" height="8" rx=".6" fill="currentColor"/></svg>'
      : '<svg viewBox="0 0 10 10" width="10" height="10" aria-hidden="true"><path d="M2 1 9 5 2 9Z" fill="currentColor"/></svg>';
    pz.onclick = () => { flipAuto = !flipAuto; draw(); };
    add(p, add(el("div", "mx-matrix-h"), tabs, pz));
    const grid = el("div", "mx-mgrid");
    const col = (name, cpu, mem, dsk, down) => { const c = add(el("div", "mx-mcol" + (down ? " down" : "")), el("span", "mx-mname", name + (down ? " (down)" : "")));
      [["cpu", cpu], ["mem", mem], ["dsk", dsk]].forEach(([l, v]) => add(c, add(el("div", "mx-mrow"), el("span", "mx-k " + l, l), bar(v, "thin " + l), el("b", tone(v), v == null ? "–" : String(Math.round(v)))))); return c; };
    if (flipTab === 0) MATRIX_PVE.forEach((h) => grid.appendChild(col(h, D.node.cpu[h], D.node.mem[h], D.node.disk[h], D.node.up[h] === 0)));
    else if (D.k8s) {
      const cl = D.k8s.cluster || {}; grid.appendChild(col("cluster", cl.cpu && cl.cpu.percent, cl.memory && cl.memory.percent, D.lh.p, false));
      D.k8s.nodes.forEach((n) => grid.appendChild(col(n.name, n.cpu && n.cpu.percent, n.memory && n.memory.percent, null, n.ready === false)));
    } else grid.appendChild(el("span", "mx-dim", "no answer from the cluster"));
    return add(p, grid);
  }
  // The tile's icon (services.yaml "icon"), from our own small copies: config/icons, made by icons.sh. No
  // icon, or one that doesn't load: the two-letter chip.
  function tileIcon(s, name) {
    const chip = el("span", "mx-abbr", abbr(name)), ic = s.icon || "";
    if (!ic || /^(si|sh)-/.test(ic)) return chip;
    if (ic.startsWith("mdi-")) { const m = el("span", "mx-ico mdi"), u = "url(/icons/" + ic.replace(/-#.*$/, "") + ".svg)";
      m.style.webkitMaskImage = u; m.style.maskImage = u; return m; }
    const im = el("img", "mx-ico"); im.alt = ""; im.loading = "lazy"; im.onerror = () => im.replaceWith(chip);
    im.src = /^(https?:)?\//.test(ic) ? ic : "/icons/" + (/\.(svg|webp|png)$/.test(ic) ? ic : ic + ".png");
    return im;
  }
  function appTile(name) {
    const s = D.svc[name]; if (!s) return null;
    const st = D.mon[name];
    return add(link("mx-app", s.href), tileIcon(s, name), add(el("div", "mx-app-t"), el("span", null, name), s.description ? el("span", "mx-dim", s.description) : null), el("i", st || "none"));
  }
  // An app as a small chip: icon, name, status dot.
  function appChip(name, cls) {
    const s = D.svc[name]; if (!s) return null;
    if (PLANNED.includes(name)) { const p = add(el("span", (cls || "mx-achip") + " planned"), tileIcon(s, name), el("span", "mx-nm", name), el("small", null, "planned"));
      p.title = name + ": planned, not deployed yet" + (s.description ? " (" + s.description + ")" : ""); return p; }
    const c = add(link(cls || "mx-achip", s.href), tileIcon(s, name), el("span", "mx-nm", name), el("i", D.mon[name] || "none"));
    if (D.mon[name] === "bad") c.title = name + ": " + (D.code[name] ? "answered " + D.code[name] : "no answer");
    return c;
  }
  // The rack: one row per VM on RACK_HOST: name and role, CPU and memory bars, network, its apps.
  function rackCard() {
    const h = RACK_HOST, c = el("section", "mx-panel mx-rackp");
    const vms = D.vms.filter((v) => v.node === h).sort((a, b) => ((VM_ORDER.indexOf(a.name) + 1 || 99) - (VM_ORDER.indexOf(b.name) + 1 || 99)) || a.name.localeCompare(b.name));
    add(c, add(el("div", "mx-host-h"), add(el("span"), el("b", null, h + " "), el("span", "mx-dim", vms.length + " VMs")),
      // The host's own CPU and memory are in the Proxmox matrix above; here only the key to the bars.
      add(el("span", "mx-legend"), add(el("span", "mx-k cpu"), el("i"), document.createTextNode("cpu")), add(el("span", "mx-k mem"), el("i"), document.createTextNode("mem")))));
    const rows = el("div", "mx-rows");
    vms.forEach((v) => { const nm = v.name, node = D.node.up[nm] != null, cpu = node ? D.node.cpu[nm] : v.cpu, mem = node ? D.node.mem[nm] : v.mem;
      const row = el("div", "mx-row" + (v.up === 0 ? " down" : ""));
      const nmLine = add(el("span", "mx-row-nm"), el("b", null, nm));   // the name alone (icons and addresses removed 2026-12-17: too busy)
      add(row, add(el("div", "mx-row-n"), nmLine, el("span", "mx-dim", v.up === 0 ? "stopped" : VM_ROLE[nm] || "")));
      const bars = add(el("div", "mx-row-bars"), bar(cpu, "thin cpu"), bar(mem, "thin mem")); bars.title = "cpu " + (cpu == null ? "?" : Math.round(cpu)) + "% · mem " + (mem == null ? "?" : Math.round(mem)) + "% · up " + up(v.upt);
      const net = add(el("div", "mx-net"), add(el("span"), el("i", "rx", "\u2193 "), document.createTextNode(Bps(v.rx))), add(el("span"), el("i", "tx", "\u2191 "), document.createTextNode(Bps(v.tx))));
      const apps = add(el("div", "mx-chipset"), ...(VM_APPS[nm] || []).map((n) => appChip(n)).filter(Boolean));
      rows.appendChild(add(row, bars, net, apps)); });
    if (!vms.length) rows.appendChild(el("span", "mx-dim", "no VMs reported"));
    return add(c, rows);
  }
  function clusterCard() {
    const c = el("section", "mx-panel mx-cluster");
    const ready = D.k8s ? D.k8s.nodes.filter((n) => n.ready !== false).length + "/" + D.k8s.nodes.length + " ready" : "? ready";
    const sync = D.argo.n != null ? (D.argo.synced || 0) + "/" + D.argo.n + " synced" : "";
    const okAll = D.k8s && D.k8s.nodes.every((n) => n.ready !== false) && D.argo.synced === D.argo.n;
    add(c, add(el("div", "mx-host-h"), add(el("span"), el("b", null, "talos cluster "), el("span", "mx-dim", "pve-srv-2, 3, 4 · "), el("span", okAll ? "ok" : "warn", [ready, sync].filter(Boolean).join(" · ")))));
    const off = argoCallout(); if (off) c.appendChild(off);
    const placed = new Set([].concat(...Object.values(VM_APPS)));   // apps listed under a VM (Syncthing is a TrueNAS app)
    const apps = Object.values(D.svc).filter((s) => TALOS_GROUPS.includes(s.group) && !placed.has(s.name)).map((s) => s.name);
    const known = new Set([].concat(...TALOS_KINDS.map((k) => k[1])));
    // the kinds alphabetical, left to right, and the apps in each kind too; "Other" (apps not sorted into a kind yet) last
    const abc = (a, b) => a.localeCompare(b, undefined, { sensitivity: "base" });
    const kinds = TALOS_KINDS.slice().sort((a, b) => abc(a[0], b[0])).map(([k, names]) => [k, names.filter((n) => apps.includes(n)).sort(abc)]).concat([["Other", apps.filter((n) => !known.has(n)).sort(abc)]]);
    const g = el("div", "mx-kinds");
    kinds.filter((k) => k[1].length).forEach(([k, names]) => add(g, add(el("div", "mx-kind"), el("span", "mx-kind-n", k),
      add(el("div", "mx-kind-apps"), ...names.map((n) => usageTitle(appChip(n, "mx-tchip"), n)).filter(Boolean)))));
    return add(c, g);
  }
  // Under the cluster's header: each Argo CD app that isn't Synced + Healthy, with both states, linked
  // to its page in Argo CD. An app that waits for a manual Sync (cilium) says so. Nothing when all are fine.
  function argoCallout() {
    const off = (D.argo && D.argo.off) || []; if (!off.length) return null;
    const bad = off.some((a) => !/^(Healthy|Progressing)$/.test(a.health));
    const box = add(el("div", "mx-callout " + (bad ? "bad" : "warn")), el("span", "mx-callout-h", "Argo CD: " + off.length + " app" + (off.length > 1 ? "s" : "") + " not synced and healthy"));
    off.forEach((a) => { const r = link("mx-callout-r", ARGOCD + "/applications/argocd/" + encodeURIComponent(a.name));
      add(r, el("b", null, a.name), el("span", a.sync === "Synced" ? "ok" : "warn", a.sync || "?"), el("span", /^(Healthy)$/.test(a.health) ? "ok" : /^(Progressing|Suspended)$/.test(a.health) ? "warn" : "bad", a.health || "?"),
        a.manual ? el("span", "mx-dim", "waits for a manual Sync") : null);
      r.title = a.name + ": " + a.sync + ", " + a.health + (a.manual ? " (auto-sync off: press Sync in Argo CD after a merge)" : "") + ". Opens it in Argo CD.";
      box.appendChild(r); });
    return box;
  }
  // Hover on a cluster app: what its namespace uses now (CPU in cores, memory). The namespace is
  // the second part of its in-cluster status-check address (name.<namespace>.svc...).
  function usageTitle(chip, name) {
    if (!chip || !D.ns) return chip;
    const s = D.svc[name] || {}, m = /^https?:\/\/[^./]+\.([^./]+)\.svc/.exec(s.siteMonitor || ""); if (!m || m[1] === "kube-system") return chip;
    const ns = m[1], cpu = D.ns.cpu[ns], mem = D.ns.mem[ns]; if (cpu == null && mem == null) return chip;
    const cores = cpu == null ? "?" : cpu < 0.01 ? "<0.01" : cpu.toFixed(2);
    chip.title = (chip.title ? chip.title + "\n" : "") + name + " (" + ns + (ns === "monitoring" ? ", the whole stack" : "") + "): cpu " + cores + " cores \u00b7 mem " + bytes(mem);
    return chip;
  }
  function linksRow() {
    const c = el("nav", "mx-panel mx-links"); c.setAttribute("aria-label", "Grafana dashboards");
    const ic = tileIcon({ icon: "grafana.png" }, "Grafana"); ic.title = "Grafana dashboards"; c.appendChild(ic);
    // alphabetical, left to right, whatever order the list is in
    DASHBOARDS.slice().sort((a, b) => a[0].localeCompare(b[0])).forEach(([n, uid]) => c.appendChild(link("l", GRAFANA + "/d/" + uid, n + " \u2197")));
    return c;
  }
  function draw() {
    const h = health();
    const root = el("div"); root.id = "mix";
    const main = add(el("div", "mx-main"), matrix(), rackCard(), clusterCard(), linksRow());
    add(root, header(h), add(el("div", "mx-body"), rail(h), main));
    const old = document.getElementById("mix");
    if (old) old.replaceWith(root);
    else { const anchor = document.getElementById("information-widgets") || document.getElementById("layout-groups"); if (!anchor) return; anchor.parentNode.insertBefore(root, anchor); }
    if (!document.body.classList.contains("mix-on")) { document.body.classList.add("mix-on"); console.info("[mix] drawn"); }
  }

  let ready = false;
  let drawPending = false;
  function drawSoon() {
    if (!ready || drawPending) return;
    drawPending = true;
    setTimeout(() => { drawPending = false; draw(); }, 250);
  }
  // ---- the last numbers, kept in this browser ------------------------------------------------
  // Opening the page draws them at once and fresh ones replace them a moment later. The header says how
  // old they are while that lasts (and when the lab does not answer). The calendar is not kept: private.
  const LAST = "mx-last", KEEP = 7 * 86400000;
  function remember() {
    const o = Object.assign({}, D); delete o.cal;
    store.set(LAST, JSON.stringify(o));
  }
  function recall() {
    try { const o = JSON.parse(store.get(LAST) || "null");
      if (!o || !o.at || Date.now() - o.at > KEEP) return;
      Object.assign(D, o); ready = true; draw();
    } catch (e) { ready = false; console.warn("[mix] last numbers not usable:", e); store.set(LAST, "null"); }
  }
  let refreshing = false;
  async function refresh() {
    if (refreshing) return;
    refreshing = true;
    try { if (await loadMetrics(() => { if (!ready) { ready = true; draw(); } })) { ready = true; remember(); } if (ready) draw(); }
    catch (e) { console.error("[mix] not drawn:", e); }
    refreshing = false;
  }
  const visible = (f) => () => { if (!document.hidden) f(); };   // a tab nobody looks at asks for nothing
  async function start() {
    console.info("[mix] starting");
    // The script is running: keep Homepage's own tiles hidden (custom.css) however long the first
    // numbers take on a slow connection, and retry quickly until they arrive.
    document.body.classList.add("mix-loading");
    recall();
    for (let wait = 2000, first = true; first || !ready; wait = Math.min(wait * 2, 30000), first = false) {
      await refresh();
      if (!ready) await new Promise((r) => setTimeout(r, wait));
    }
    loadServices().then(() => { remember(); draw(); }).catch((e) => console.warn("[mix] services:", e));
    loadWeather().then(() => { remember(); draw(); }).catch(() => {});
    loadAlertmanager().then(() => ready && draw()).catch(() => {});
    loadCalendar().then(() => ready && draw()).catch(() => {});
    setInterval(visible(() => loadCalendar().then(() => ready && draw()).catch(() => {})), 600000);
    setInterval(visible(refresh), 30000);
    // Back to the tab: what is drawn stays, and fresh numbers come if it is older than half a minute.
    document.addEventListener("visibilitychange", visible(() => { if (Date.now() - (D.at || 0) > 30000) { draw(); refresh(); } }));
    setInterval(visible(() => loadAlertmanager().then(() => ready && draw()).catch(() => {})), 60000);
    setInterval(visible(() => loadServices().then(() => ready && draw()).catch(() => {})), 120000);
    setInterval(visible(() => loadWeather().then(() => ready && draw()).catch(() => {})), 1800000);
    setInterval(() => { if (ready && flipAuto && !document.hidden) { flipTab = (flipTab + 1) % 2; draw(); } }, 20000);   // the Proxmox / Talos flipper
  }
  document.addEventListener("click", () => { if (themeOpen) { themeOpen = false; draw(); } });
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && themeOpen) { themeOpen = false; draw(); } });
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
