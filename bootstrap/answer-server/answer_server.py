#!/usr/bin/env python3
"""Proxmox automated-install answer server (for `prepare-iso --fetch-from http`).

At install time the Proxmox auto-installer POSTs a JSON blob of the machine's hardware
(including every NIC's MAC) to this server. It matches a MAC and returns that node's answer
file, read straight from the repo, so changing a node's config is just editing a file in git.

The root password hash is not in the answer files: they say @ROOT_PASSWORD_HASH@, and this
server decrypts answers/root-password-hash.age (age, pve-srv-1's bootstrap key) at startup and
fills it in. Made with bootstrap/set-root-password.sh.

Stdlib only (plus the `age` binary). It serves secrets (root password hash, SSH keys): it only runs
during an install session, on pve-srv-1's management IP (proxmox-answers.service). See README.md.
"""
import json
import logging
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ANSWERS_DIR = Path(os.environ.get("ANSWERS_DIR", "/root/homelab/bootstrap/answers"))
LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "8000"))
LISTEN_ADDR = os.environ.get("LISTEN_ADDR")  # required: the management IP, never 0.0.0.0
AGE_KEY_FILE = os.environ.get("AGE_KEY_FILE", "/root/.config/age/bootstrap.key")
HASH_FILE = ANSWERS_DIR / "root-password-hash.age"
PLACEHOLDER = b"@ROOT_PASSWORD_HASH@"

# MAC (lowercase, colon-separated) -> answer file. The installer reports every NIC, so any one
# of a node's MACs matches it. Ports seen in the installer's payload on 2026-10-24.
MAC_TO_NODE = {
    # pve-srv-1 runs everything else: never auto-install it from the shared stick. Uncomment
    # only on purpose, for a planned reinstall (its answer file is kept ready).
    # "04:7c:16:87:65:66": "pve-srv-1.toml",
    "c8:ff:bf:00:80:7c": "pve-srv-2.toml",  # eno1
    "c8:ff:bf:00:80:7d": "pve-srv-2.toml",  # enp4s0, the trunk port
    "1c:83:41:40:ff:0b": "pve-srv-3.toml",  # eno1
    "1c:83:41:40:ff:0c": "pve-srv-3.toml",  # enp4s0, the trunk port
    "c8:ff:bf:03:f3:50": "pve-srv-4.toml",  # eno1
    "c8:ff:bf:03:f3:51": "pve-srv-4.toml",  # enp3s0, the trunk port
    # Proxmox Backup Server VMs built by terraform/pbs (the MAC is set in its variables.tf).
    "bc:24:11:50:42:07": "pbs-test.toml",
}

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("answers")


def macs_from_payload(info) -> set[str]:
    """MACs from the installer's `network_interfaces: [{link, mac}]` (Proxmox 9.2)."""
    if not isinstance(info, dict):
        return set()
    return {str(n.get("mac", "")).lower() for n in info.get("network_interfaces") or []
            if isinstance(n, dict) and n.get("mac")}


def load_root_hash() -> bytes:
    """Decrypt the root password hash. Exits (without printing it) if that fails."""
    try:
        out = subprocess.run(["age", "-d", "-i", AGE_KEY_FILE, str(HASH_FILE)],
                             capture_output=True, check=True, timeout=30).stdout.strip()
    except FileNotFoundError:
        raise SystemExit("`age` not installed: apt install age")
    except subprocess.CalledProcessError as e:
        raise SystemExit(f"can't decrypt {HASH_FILE} with {AGE_KEY_FILE}: "
                         f"{e.stderr.decode(errors='replace').strip().splitlines()[0] if e.stderr.strip() else e.returncode}")
    if not (out.startswith(b"$6$") or out.startswith(b"$y$")) or b"\n" in out or b'"' in out:
        raise SystemExit(f"{HASH_FILE} doesn't hold a crypt hash: re-run set-root-password.sh")
    return out


ROOT_HASH = b""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):  # health check
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok\n")
        else:
            self.send_error(404)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0) or 0))
        client = self.client_address[0]
        # The raw payload is logged so a changed format (new Proxmox version) is easy to see.
        log.info("install request from %s; raw payload: %s", client, raw.decode("utf-8", "replace"))
        try:
            info = json.loads(raw or b"{}")
        except json.JSONDecodeError:
            info = None
        macs = macs_from_payload(info)

        node = next((MAC_TO_NODE[m] for m in macs if m in MAC_TO_NODE), None)
        if node is None:
            log.warning("no answer matched %s; MACs seen: %s", client, sorted(macs))
            self.send_error(404, "no matching answer for this host")
            return
        try:
            toml = (ANSWERS_DIR / node).read_bytes()
        except OSError as e:
            log.error("matched %s -> %s but can't read it: %s", client, node, e)
            self.send_error(500, f"answer file {node} unreadable")
            return
        if PLACEHOLDER in toml:
            toml = toml.replace(PLACEHOLDER, ROOT_HASH)
        log.info("matched %s -> serving %s (%d bytes)", client, node, len(toml))
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(toml)))
        self.end_headers()
        self.wfile.write(toml)

    def log_message(self, *args):  # silence the default access log; we log our own
        return


if __name__ == "__main__":
    if not LISTEN_ADDR or LISTEN_ADDR == "0.0.0.0":
        raise SystemExit("set LISTEN_ADDR to the management IP (e.g. 10.10.10.1)")
    if not ANSWERS_DIR.is_dir():
        raise SystemExit(f"ANSWERS_DIR {ANSWERS_DIR} not found")
    if not HASH_FILE.is_file():
        raise SystemExit(f"{HASH_FILE} missing: run bootstrap/set-root-password.sh and commit it")
    ROOT_HASH = load_root_hash()
    log.info("root password hash decrypted (%s)", HASH_FILE.name)
    log.info("serving answers from %s on %s:%d", ANSWERS_DIR, LISTEN_ADDR, LISTEN_PORT)
    ThreadingHTTPServer((LISTEN_ADDR, LISTEN_PORT), Handler).serve_forever()
