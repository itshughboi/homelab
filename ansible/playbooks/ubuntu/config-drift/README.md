---
tags: [area/ansible, type/readme]
---

# config-drift

Checks every hour that the live configuration still matches git, and alerts when it does not. It only reads.

## Why

The UniFi firewall and the Tailscale policy and device tags are files in git, applied by scripts (the UniFi ones from the Mac; the Tailscale policy and DNS file and the DNS records by the pipeline after a merge, `scripts/apply-on-merge.sh`). Nothing pulled them the way Argo CD pulls the Talos apps, so a change made in a console stayed unnoticed: on 2026-11-28 the Tailscale gateway turned out to have 13 approved routes where 3 were wanted. This check is the missing half: git says what should be, the check says whether it is.

## What it does

A systemd timer on Athena runs `scripts/config-drift.sh` every hour. The script pulls nothing itself (the unit does a `git pull` first), runs the read-only mode of each script and writes one metric per check.

| Check | Compares | Login (read-only) |
|---|---|---|
| `unifi-firewall` | live firewall vs `network/unifi/firewall.yaml` | the view-only UniFi account in `network/unifi/poller-secrets.sops.yaml` |
| `unifi-networks`, `unifi-dhcp`, `unifi-wifi` | live networks, DHCP pools and DNS, Wi-Fi networks vs `network/unifi/networks.tsv`, `dhcp.tsv`, `wifi.tsv` | the same read-only UniFi account |
| `unifi-clients` | client names and fixed addresses vs `network/unifi/clients.tsv` | the same account |
| `tailscale-policy` | live policy vs `network/tailscale/policy.hujson` | OAuth client `homelab-readonly` in `network/tailscale/secrets.sops.yaml` |
| `tailscale-devices` | tags, key expiry and approved routes vs `network/tailscale/devices.tsv` | the same client |
| `tailscale-dns` | nameservers, MagicDNS, search domains and split DNS vs `network/tailscale/dns.json` | the same client (scope DNS Read) |
| `dns-records` | the static records BIND serves vs `network/dns/hughboi.cc.tsv` (`scripts/dns-records.sh check`) | none: it asks BIND for each record |
| `pve-backup-jobs` | the backup jobs on pve-srv-1 and the mini-PC cluster vs `proxmox/backup-jobs.json` (`scripts/pve-backup-jobs.sh`) | the check's own SSH key (below) |
| `opentofu-bootstrap`, `opentofu-vms` | the VMs on pve-srv-1 vs `opentofu/bootstrap` and `opentofu/vms` (`scripts/tofu.sh <folder> drift`, a plan) | the read-only Proxmox token `tofu@pve!plan` (`opentofu/vms/proxmox-plan.sops.yaml`) and the OpenTofu state on Athena |
| `pbs-jobs` | PBS's prune and verify jobs and garbage-collection times vs `proxmox/pbs-jobs.json` (`scripts/pbs-jobs.sh`) | the same key |
| `root-tfa` | `root@pam` on pve-srv-1, the mini-PC cluster and PBS still has a second factor (TOTP) and recovery keys (`scripts/root-tfa.sh`); set by hand, so the rule is "must have one" rather than a file | the same key |

The two job checks read as root over SSH, like the scripts do from the Mac, but with a key that can only read. The playbook makes it on Athena (`~/.ssh/homelab-drift_ed25519`, it never leaves Athena) and pins its line in root's `authorized_keys` on pve-srv-1, pve-srv-2 (the file is shared by the whole mini-PC cluster) and PBS to `from="10.10.10.8",restrict,command="/usr/local/sbin/homelab-drift-read"`. sshd then runs only that script, which runs the read commands the job scripts and `scripts/root-tfa.sh` send (job lists, and root@pam's list of second factors: types and IDs, no secrets), word for word, and refuses and logs anything else (`journalctl -t homelab-drift-read`). A stolen copy of the key is useless away from Athena, and on Athena it can only read job lists. The hosts' SSH keys go into the check user's `known_hosts` from the hosts themselves, through Ansible's own login.

Metric: `homelab_config_drift{check="..."}` is 0 (in sync), 1 (drift) or 2 (the check could not run). Alerts in `apps/docker/monitoring/prometheus/rules/drift.yaml`: `ConfigDrift`, `ConfigDriftCheckFailing`, `ConfigDriftCheckStale`.

Not checked: `scripts/unifi-ports.sh` (a one-off change, not a file) and `scripts/unifi-speedtest.sh`.

## The hosts themselves (nightly)

The checks above compare files with APIs. The hosts' own configuration (what the config playbooks set) is checked nightly a different way: `ansible-drift.timer` (02:30 Denver, installed by this playbook) runs `scripts/ansible-drift.sh`, which starts the Semaphore template `ansible-drift`: the playbooks in `ansible/playbooks/ubuntu/drift-check/main.yaml`, with `--check --diff`, never applied. A task that would change something means the host drifted: `homelab_config_drift{check="ansible-<host>"}` is 1, and `ConfigDrift` fires as for the other checks; a failed or unreachable host is 2. The diff of every would-be change is in Semaphore's task history and in `~/.local/state/ansible-drift/last.log` on Athena. `AnsibleDriftCheckStale` fires when the run itself stops.

Only playbooks that are clean in check mode are in the list (read-only command tasks carry `check_mode: false`); its header says how to add one. The secondary BIND (`dns_secondary`) is left out until it is live.

## Set up

1. Tailscale admin console → Settings → Trust credentials → OAuth client `homelab-readonly`: Policy File Read, Devices Core Read, Devices Routes Read, DNS Read, nothing with Write.
2. On the Mac: `scripts/tailscale-readonly-secret.sh` (asks for the ID and the secret, hidden), commit the file it writes, merge.
3. `(cd ansible && ansible-playbook playbooks/ubuntu/config-drift/main.yaml)` (from the Mac add `-e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519`). It ends by showing the first result.

## When it alerts

`ConfigDrift` names the check. On Athena, `cd ~/homelab && scripts/config-drift.sh` prints what differs. Then decide which side is right: apply git to the live system (`scripts/unifi-firewall.sh apply --apply`, `scripts/tailscale-devices.sh --apply NAME`; the Tailscale policy and DNS file and the DNS records are applied by the pipeline on a merge, see `ansible/playbooks/ubuntu/tailscale-apply/README.md`), or take the live change into git (`export`) with a PR that says why. While a change is in progress (applied from a branch that is not merged yet) the check reports drift until the merge: that is expected, and why the alert waits two hours.
