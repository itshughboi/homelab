#!/usr/bin/env bash
# The owner's own copies of the keys that decrypt the lab's data: Vaultwarden and paper.
#   - PBS encryption keys, one per Proxmox installation (pve-srv-1, minipc): every backup to PBS.
#     From ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml (scripts/pbs-host-key.sh).
#   - TrueNAS dataset keys: every dataset with its own key (datasets.tsv, encryption "key").
#     From storage/truenas/dataset-keys.secrets.sops.yaml (scripts/truenas-datasets.sh keys).
# Without a copy of a key, what it encrypts cannot be read once the machine holding it is lost.
#
#   scripts/key-copies.sh                        # show every key (owner only, in a terminal)
#   scripts/key-copies.sh --print                # a page per PBS key + one for TrueNAS, to the printer
#   pbpaste | scripts/key-copies.sh --check      # which key(s) a saved copy matches (shows no secret)
#
# Showing SHOWS THE SECRETS: run it yourself in your own terminal, never in CI, never through an
# assistant (it refuses when its output is not a terminal, so it cannot be piped or redirected into a
# file). It says what to put in Vaultwarden for each key:
#   - PBS: a secure note "PBS key <name>" with the key file (the lines between BEGIN and END), plus a
#     QR code of it on screen;
#   - TrueNAS: one secure note "TrueNAS dataset keys" with the JSON shown ({"dataset": "key", ...}),
#     which is also the key file TrueNAS takes in Datasets > Unlock.
# Then clear the screen and the scrollback (Cmd+K in Terminal/iTerm).
# --print sends the same to the printer with lp (PRINTER=<name> for another one; lpstat -p lists
# them): no file to save, no QR code (the text filter has no block characters). CUPS spools the job
# on the Mac's (FileVault) disk until it has printed.
# --check reads a pasted copy (a Vaultwarden note, a typed-back page) and says which keys in it match,
# by name and fingerprint, or that it matches none, without showing them.
#
# Nothing is written to disk. The PBS QR codes come from proxmox-backup-client on a Proxmox host
# (pve-srv-2; the Mac has no PBS client), which reads the key from stdin over SSH.
# A TrueNAS entry that is not a 64-character hex key is not a key (until 2026-12-18 the file held job
# numbers): it is reported and skipped; save the real keys with scripts/truenas-datasets.sh keys.
# SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
PBS_FILE=${PBS_KEYS_FILE:-$REPO/ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml}
DS_FILE=${DATASET_KEYS_FILE:-$REPO/storage/truenas/dataset-keys.secrets.sops.yaml}
HOST=${PVE_HOST:-root@10.10.10.2}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)
[ -f "$KEY" ] && SSH+=(-i "$KEY")
for c in sops python3; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done

dec() { sops -d --input-type yaml --output-type json "$1"; }   # the whole file, as JSON on stdout
pbs_names() { dec "$PBS_FILE" | python3 -c 'import json,sys; print("\n".join(json.load(sys.stdin)))'; }
pbs_key() { sops -d --input-type yaml --output-type yaml --extract "[\"$1\"]" "$PBS_FILE" | base64 -d; }
# The TrueNAS keys as one JSON object, only the entries that are real keys; the others on stderr.
ds_json() {
  dec "$DS_FILE" | python3 -c '
import json, re, sys
d = json.load(sys.stdin); good = {}
for k, v in d.items():
    if re.fullmatch(r"[0-9a-fA-F]{64}", str(v)): good[k] = str(v)
    else: print(f"TrueNAS {k}: not a key in the file (run scripts/truenas-datasets.sh keys): skipped", file=sys.stderr)
print(json.dumps(good, indent=2))'
}

case ${1:-show} in
  --check)
    [ -t 0 ] && { echo "paste the copy into stdin: pbpaste | $0 --check"; exit 2; }
    # Compare in Python with both files' contents on its stdin: no secret on a command line or on screen.
    { cat; printf '\n\x1e'; dec "$PBS_FILE"; printf '\x1e'; dec "$DS_FILE"; } | python3 -c '
import base64, json, re, sys
pasted, pbs, ds = sys.stdin.read().split("\x1e")
pbs, ds = json.loads(pbs), json.loads(ds)
found = 0
for name, b64 in pbs.items():
    k = json.loads(base64.b64decode(b64))
    if k["data"] in pasted:
        fp = k["fingerprint"]
        print(f"matches the PBS key \"{name}\" (fingerprint {fp}): this copy is good."); found += 1
for name, v in ds.items():
    if re.fullmatch(r"[0-9a-fA-F]{64}", str(v)) and str(v).lower() in pasted.lower():
        print(f"matches the TrueNAS key of \"{name}\": this copy is good."); found += 1
if found == 0:
    print("matches NO key: this copy would not decrypt anything. Copy it again."); sys.exit(1)
real = [n for n, v in ds.items() if re.fullmatch(r"[0-9a-fA-F]{64}", str(v))]
missing = [n for n in real if str(ds[n]).lower() not in pasted.lower()]
if any(str(v).lower() in pasted.lower() for v in ds.values()) and missing:
    print("TrueNAS keys NOT in this copy: " + ", ".join(missing))'
    exit $? ;;
  --print)
    command -v lp >/dev/null || { echo "lp not found"; exit 2; }
    LP=(lp ${PRINTER:+-d "$PRINTER"} -o cpi=16 -o lpi=8 -o page-left=36 -o page-right=36 -o page-top=54)
    pages=0
    for n in $(pbs_names); do
      {
        printf 'PBS encryption key "%s"   (homelab, printed %s)\n\n' "$n" "$(date +%Y-%m-%d)"
        printf 'Decrypts every Proxmox Backup Server backup of:\n  %s\n\n' "$([ "$n" = minipc ] && echo 'the mini PCs (pve-srv-2/3/4: the Talos nodes, their host config)' || echo "$n (its VMs and its host config)")"
        pbs_key "$n" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin), indent=2))'
        printf '\nRestore with it: save the lines from { to } as key.json, then\n'
        printf '  Proxmox: Datacenter > Storage > pbs > Encryption > Upload\n  (or the playbook ansible/playbooks/proxmox/pbs-storage)\n'
        printf '  or: proxmox-backup-client restore <snapshot> <archive> <target> --keyfile key.json\n'
        printf 'Other copies: Vaultwarden note "PBS key %s"\n  and SOPS ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml\n' "$n"
      } | "${LP[@]}" -t "PBS key $n" >/dev/null
      pages=$((pages + 1))
    done
    ds=$(ds_json)
    if [ "$ds" != "{}" ]; then
      {
        printf 'TrueNAS dataset keys   (homelab, printed %s)\n\n' "$(date +%Y-%m-%d)"
        printf 'Each unlocks one dataset with its own key, and every dataset under it.\n\n'
        printf '%s\n' "$ds"
        printf '\nUnlock with them: save the lines from { to } as keys.json, then\n'
        printf '  TrueNAS: Datasets > (the dataset) > Unlock > Unlock with key file\n'
        printf '  or type one key in the same dialog.\n'
        printf 'Other copies: Vaultwarden note "TrueNAS dataset keys"\n  and SOPS storage/truenas/dataset-keys.secrets.sops.yaml\n'
      } | "${LP[@]}" -t "TrueNAS dataset keys" >/dev/null
      pages=$((pages + 1))
    fi
    echo "sent $pages pages to ${PRINTER:-the default printer}: check they printed whole, then keep them in the safe."
    exit 0 ;;
  show) ;;
  *) echo "usage: $0 [--print|--check]"; exit 1 ;;
esac

[ -t 1 ] || { echo "refusing: this shows secrets and its output is not a terminal (do not pipe or redirect it)"; exit 1; }
for n in $(pbs_names); do
  printf '\n==================== PBS key "%s" ====================\n' "$n"
  printf 'Vaultwarden: secure note "PBS key %s", the lines between BEGIN and END.\n\n' "$n"
  pbs_key "$n" | "${SSH[@]}" "$HOST" 'proxmox-backup-client key paperkey /dev/stdin --output-format text'
done
ds=$(ds_json)
printf '\n==================== TrueNAS dataset keys ====================\n'
if [ "$ds" = "{}" ]; then
  printf 'none saved yet: run scripts/truenas-datasets.sh keys, then this again.\n'
else
  printf 'Vaultwarden: secure note "TrueNAS dataset keys", the lines from { to }.\n\n%s\n' "$ds"
fi
printf '\nDone. Clear the screen and the scrollback now (Cmd+K).\n'
