# homepage-test

A second Homepage at `https://home-test.talos.hughboi.cc` with the new dashboard design ("Final 3 · the mix" from the dashboard design canvas) for a few days next to the real one at `home.talos.hughboi.cc`. The page is drawn by the "THE MIX" section at the end of `config/custom.js` (styles: the same section of `config/custom.css`): header with weather and the alert bell, a status rail (overall health and six scored chips, firing alerts, storage bars, last good backup), the Proxmox/Talos matrix and the rack of hosts, VMs and apps. Homepage's own groups in `config/services.yaml` stay underneath as the fallback and as the data source: the script reads Prometheus through the Unifi and Synology tiles, TrueNAS and PBS through theirs, so those tiles must keep their widgets. Not built yet: the calendar (needs the two calendar URLs in the secret) and the Home Assistant panel.

- Same image and the same logins as `../homepage`: `homepage-env.sops.yaml` here is a copy of that file (same keys), so a secret changed there must be copied here too while both exist.
- Its own `config/`, so nothing here changes the real dashboard. Argo CD applies it like any other app folder.
- Allowed into other apps' namespaces like the real one (`components/default-deny-ingress`, `allow-from-homepage`).

Promote: copy `config/` over `../homepage/config/` in a PR. Retire: move this folder to `_sunset/`, merge, then delete the namespace by hand (runbook 11.5) and the cluster-wide `homepage-test` ClusterRole and ClusterRoleBinding go with the app.
