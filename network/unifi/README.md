---
tags: [area/network, type/readme]
---

# UniFi in git

UniFi is changed with scripts, not by hand in the UI. Each script reads what it should set from a file in this folder (or holds it in the script when it is one small thing), shows what it would change, and only writes with `--apply`. Running a script twice changes nothing the second time, so the files here are the record of how the controller is set up and can be applied again after a rebuild.

OpenTofu was tried first and dropped: the UniFi providers lag behind the controller (zone firewall, Network 10). The scripts call the controller's own API with `curl` and `jq`, which is what the UI does.

| What | Kept in | Script |
|---|---|---|
| Firewall policies (and zones, by command) | `firewall.yaml` | `scripts/unifi-firewall.sh apply` (below) |
| Networks: VLAN, subnet, mDNS, IGMP snooping, isolation | `networks.tsv` | `scripts/unifi-networks.sh` |
| Wi-Fi: which network, on or off, speed limit | `wifi.tsv` | `scripts/unifi-wifi.sh` |
| DHCP pool and DNS per network; Teleport, Site Magic VPN and guest portal off | `dhcp.tsv` | `scripts/unifi-dhcp.sh` |
| Client names, fixed addresses, stale clients to forget (a MAC UniFi has not seen yet is created with its name and address; a client to forget waits until it is disconnected) | `clients.tsv` | `scripts/unifi-clients.sh` |
| Port forwards (none) and UPnP (off): checked, not applied; a forward is created in the UI after it is added to the file | `port-forwards.tsv` | `scripts/unifi-portforwards.sh` |
| Gateway ports 2 and 3 on Management, mDNS off on OOB | in the script | `scripts/unifi-ports.sh` |
| Speed test schedule (once a day at midnight) | in the script | `scripts/unifi-speedtest.sh` |
| Read-only dump of everything else (networks, Wi-Fi, devices, ports, settings, clients) for reviews | not in git: `talos/lab/rendered/unifi-audit/` | `scripts/unifi-audit.sh` |

How to make a change (since 2026-12-01 the five files `networks.tsv`, `dhcp.tsv`, `wifi.tsv`, `firewall.yaml` and `clients.tsv` apply themselves on merge, like the Tailscale files):

1. Edit the file on a branch.
2. Run the script without arguments and read the plan. A line starting with `ok` means no change.
3. Commit, open a PR, merge. CI's "Apply config files" job starts the Semaphore template `unifi-apply` for each changed file (in the order networks, dhcp, wifi, firewall, clients). The playbook runs on Athena with the admin login from `apply-secrets.sops.yaml`, which only Athena can decrypt, then runs the script again with the read-only account and fails unless the controller matches the file. A failure turns the job red and pings ntfy `ci`.
4. By hand still works (and is the way for `unifi-ports.sh`, `unifi-speedtest.sh` and the firewall zone commands, which have no file): run the script with `--apply`; it asks for the password of `homelab-api`, typed hidden, not stored.

The admin login is stored with `scripts/unifi-apply-secret.sh` (hidden prompt, tests the login first, writes the encrypted file; run it again after changing the password).

Every script here works with both kinds of controller and finds out which one it is talking to: the old standalone controller (retired 2026-12-10, `apps/docker/_sunset/unifi`) and UniFi OS Server on the `unifi` VM (`ansible/playbooks/ubuntu/setup-unifi`). They talk to `https://unifi.hughboi.cc` unless told otherwise. One run against the server directly, past Traefik (its own certificate is self-signed, hence the second variable): `UNIFI_URL=https://10.10.10.13:11443 UNIFI_INSECURE=1 scripts/unifi-networks.sh`. How it tells them apart and what differs: the top of `scripts/unifi-login.sh`. Two things UniFi OS does differently that the scripts allow for: it refuses logins that come too fast (HTTP 429 after a handful within a few minutes), so the hourly drift check logs in once and shares that session between its checks; and from Network 11 IGMP snooping is one site setting with a list of networks, so the IGMP column of `networks.tsv` is compared with, and written to, that list.

What still happens in the UI: creating a Wi-Fi network (its password is a secret and is not kept in git), deleting anything except a firewall policy (the compare scripts never delete; they list what is on the controller but not in the file as `extra`; `scripts/unifi-firewall.sh delete-policy` removes a firewall policy), the order of firewall policies, and settings no file covers yet (port names, switch ports). When one of those is needed a second time, it gets a script.

They log in at `https://unifi.hughboi.cc`, so they work from the Mac at home or over Tailscale.

What has been run against the live controller, and what has not (2026-11-27):

| Script | Proven live | Written but not yet run live |
|---|---|---|
| `unifi-dhcp.sh`, `unifi-clients.sh`, `unifi-ports.sh`, `unifi-speedtest.sh` | plan and `--apply` | nothing |
| `unifi-firewall.sh` | `export`, `diff`, `rename-zone`, `create-zone`, `rename-policies`, and `apply` for updating a policy (a description was changed from the file, and `export` returned the same file) | `apply` creating a new policy has never been sent |
| `unifi-networks.sh` | the plan, against the live controller (0 changes) | updating uses the same request as `unifi-dhcp.sh`. Creating a network has never been sent |
| `unifi-wifi.sh` | the plan, against the live controller (0 changes) | updating has never been sent |

The first time one of the unproven writes is used, try it on something harmless (a paused rule, an unused network) and update this table.

## Firewall

`firewall.yaml` is a readable copy of the zone-based firewall on the UniFi controller: every custom policy, the port and address groups they use, and (for reference) which network sits in which zone. The 345 built-in policies are not listed.

The file is written by a script, not by hand:

| Command | What it does |
|---|---|
| `scripts/unifi-firewall.sh export` | Rewrites `firewall.yaml` from the live controller. |
| `scripts/unifi-firewall.sh diff` | Compares the live controller with the file. Exit code 1 and a diff when they disagree. |

Both only read from the controller. The login is the view-only account `unifi-poller`: the script takes it from `network/unifi/poller-secrets.sops.yaml` where the age key is (Athena, so the hourly drift check types nothing). On the Mac, which cannot decrypt that file, it asks for a login.

Three commands write to the controller, for the things the UI cannot do or that are tedious by hand. They need the local admin account: `UNIFI_USER=homelab-api scripts/unifi-firewall.sh <command>`, and the password is asked for (it is in Vaultwarden).

| Command | What it does |
|---|---|
| `rename-zone <old> <new>` | Renames a zone. Policies follow, since they reference the zone by id. |
| `create-zone <name> [network ...]` | Creates a zone and moves the named networks into it. Use it for every new network, which UniFi otherwise leaves in the built-in Internal zone. |
| `rename-policies <file>` | Renames policies from a file with `old name<TAB>new name` per line. |

Run `export` after any of them. What the API wants (found 2026-11-27, undocumented by Ubiquiti): a zone update takes only `_id`, `name` and `network_ids`; a policy update takes the policy as returned with the changed field. A network update needs the whole network record (a partial one answers `api.err.MissingIPAddress`). A setting update takes the setting as returned with the changed field. Device ports are set with `port_overrides` on the device. The speed test's scheduled task cannot be set directly; it follows the `auto_speedtest` setting.

## Firewall workflow

1. Edit the policy in `firewall.yaml`, or add a new block. Keep the quoting as it is: every value after the colon is written the way `export` writes it. A new policy needs `name`, `action`, `from`, `to`, `allow_return` and `why`; leave `order` out.
2. `scripts/unifi-firewall.sh apply` shows the plan: `update` with the fields that differ, `create` for a new policy, `extra` for a policy on the controller that is not in the file (never touched by `apply`).
3. `UNIFI_USER=homelab-api scripts/unifi-firewall.sh apply --apply` writes it.
4. `scripts/unifi-firewall.sh export` refreshes the file (it fills in `order`), then commit it in a PR with the issue it belongs to.

To retire a rule, set `enabled: false` and apply: rules are paused, not deleted.

To delete a policy for good (a leftover that `apply` lists as `extra`, or one first taken out of the file): `UNIFI_USER=homelab-api scripts/unifi-firewall.sh delete-policy "<name>"` shows it, the same with `--apply` deletes it and reads the list again to check it is gone. It refuses a policy that is still in the file, a built-in one, and a name that two policies share. A policy that uses something `apply` has no name for (a port group, a schedule under a key it does not know) is refused with a message; change that one in the UI and run `export`.

`diff` before starting tells you whether someone (you, last month) changed something in the UI without recording it.

## Not built yet

- **Port names and switch ports from a file**, after the re-cabling (#283).

Built since: the drift check. `scripts/config-drift.sh` runs `unifi-firewall.sh diff` and the plans of the networks, DHCP, Wi-Fi and clients scripts every hour on Athena (`ansible/playbooks/ubuntu/config-drift`), and the alert rules are in `apps/docker/monitoring/prometheus/rules/drift.yaml`. `unifi-ports.sh` and `unifi-speedtest.sh` are not checked.

## Reading a policy

```yaml
- name: "Allow Talos -> Management (dock-prod HTTPS, Alertmanager)"
  action: allow
  from: "Talos"              # source zone
  to: "Management"           # destination zone
  to_ips: ["10.10.10.10"]    # absent = anything in the zone
  to_ports: "9094,443"       # absent = every port
  enabled: false             # only written when the rule is paused
  order: 10002               # position among the custom policies of this zone pair
  allow_return: true         # UniFi's "auto allow return traffic"
  why: "Pocket ID SSO Auth needed"
```

A setting the script has no name for (schedule, connection state, ICMP type, IP version) appears under `other:` whenever it is not the UI default, so nothing is dropped silently.
