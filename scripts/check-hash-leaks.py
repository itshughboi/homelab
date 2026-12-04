#!/usr/bin/env python3
"""Check whether a password of yours is sitting in a git repo's history as a password hash.

Finds every crypt-style password hash ever committed to a repo (all branches, all commits, not
just the current files), asks for a password without echoing it, and reports which hashes it
matches and where each one was committed. Use it before making a repo public, after a leak scare,
or to find out whether "that old hash in git" is a password you still use.

    scripts/check-hash-leaks.py                 # this repo: ask for a password, test it
    scripts/check-hash-leaks.py ~/code/other    # another repo (any local clone)
    scripts/check-hash-leaks.py --list          # only list the hashes found, no password

Run it once per password you want to test. Exit code 1 = a match (the password is leaked).

How it asks: a macOS popup with a hidden field (nothing typed into the terminal, nothing saved);
elsewhere a hidden terminal prompt. `--stdin` reads the password from standard input (for tests).

Hash types: SHA-512/256 crypt ($6$/$5$, e.g. Proxmox answer files, /etc/shadow), yescrypt ($y$,
current Debian/Ubuntu shadow), bcrypt ($2a$/$2b$/$2y$, e.g. web apps, htpasswd). Each hash is
checked with whatever this machine has: perl's crypt (Linux: all of the crypt types), OpenSSL 3
($6$/$5$), htpasswd (bcrypt). A hash nothing here can verify is reported as "can't check here".
"""
import argparse
import getpass
import os
import re
import shutil
import subprocess
import sys
import tempfile

B64 = r"[./A-Za-z0-9]"
HASH_RE = re.compile(
    rf"\$(?:6|5)\$(?:rounds=\d+\$)?{B64}{{1,16}}\${B64}{{43,86}}"   # SHA-512 / SHA-256 crypt
    rf"|\$y\${B64}+\${B64}+\${B64}{{43}}"                           # yescrypt
    rf"|\$2[aby]\$\d\d\${B64}{{53}}"                                # bcrypt
)


def find_hashes(repo):
    """{hash: (first commit, file)} for every hash in any commit of any branch."""
    proc = subprocess.Popen(
        ["git", "-C", repo, "log", "--all", "-p", "--no-color", "--no-ext-diff",
         "--format=commit %h", "--reverse"],
        stdout=subprocess.PIPE, text=True, errors="replace")
    found, commit, path = {}, "?", "?"
    for line in proc.stdout:
        if line.startswith("commit "):
            commit = line.split()[1]
        elif line.startswith("+++ b/"):
            path = line[6:].rstrip("\n")
        elif line.startswith("+") and "$" in line:
            for h in HASH_RE.findall(line):
                found.setdefault(h, (commit, path))
    if proc.wait() != 0:
        sys.exit(f"git log failed: is {repo} a git repository?")
    return found


def ask_password(from_stdin):
    if from_stdin:
        return sys.stdin.read().rstrip("\n")
    if sys.platform == "darwin" and shutil.which("osascript"):
        script = ('text returned of (display dialog "Password to test against the hashes in git:" '
                  'default answer "" with hidden answer with title "Hash leak check" '
                  'buttons {"Cancel", "Check"} default button "Check")')
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit("Cancelled.")
        return r.stdout.rstrip("\n")
    return getpass.getpass("Password to test (hidden): ")


def openssl3():
    for c in ("/opt/homebrew/opt/openssl@3/bin/openssl", "/usr/local/opt/openssl@3/bin/openssl",
              shutil.which("openssl")):
        if c and os.path.exists(c):
            r = subprocess.run([c, "passwd", "-6", "-salt", "x", "-stdin"], input="x",
                               capture_output=True, text=True)
            if r.returncode == 0 and r.stdout.startswith("$6$"):
                return c
    return None


def perl_crypt(password, h):
    """perl's crypt() uses the system libc: on Linux it does $6$, $5$, $y$ and bcrypt."""
    if not shutil.which("perl"):
        return None
    r = subprocess.run(["perl", "-e", 'local $/; my $p = <STDIN>; print crypt($p, $ENV{H}) // ""'],
                       input=password, capture_output=True, text=True, env={**os.environ, "H": h})
    out = r.stdout
    if r.returncode != 0 or not out.startswith(h[:3]):   # this libc can't do that hash type
        return None
    return out == h


def check(password, h, ossl):
    result = perl_crypt(password, h)
    if result is not None:
        return result
    if h[:3] in ("$6$", "$5$") and ossl and "rounds=" not in h:
        salt = h.split("$")[2]
        r = subprocess.run([ossl, "passwd", f"-{h[1]}", "-salt", salt, "-stdin"],
                           input=password, capture_output=True, text=True)
        return r.stdout.strip() == h
    if h.startswith("$2") and shutil.which("htpasswd"):
        with tempfile.NamedTemporaryFile("w", delete=True) as f:
            f.write(f"u:{h}\n")
            f.flush()
            r = subprocess.run(["htpasswd", "-i", "-v", f.name, "u"], input=password,
                               capture_output=True, text=True)
        return r.returncode == 0
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("repo", nargs="?", default=".", help="path to a git clone (default: here)")
    ap.add_argument("--list", action="store_true", help="only list the hashes found")
    ap.add_argument("--stdin", action="store_true", help="read the password from stdin")
    a = ap.parse_args()

    found = find_hashes(a.repo)
    if not found:
        print("No password hashes anywhere in this repo's history.")
        return 0
    print(f"{len(found)} password hash(es) in the history of {os.path.abspath(a.repo)}:")
    for h, (c, p) in found.items():
        print(f"  {h[:20]}...  first in {c}  {p}")
    if a.list:
        return 0

    password = ask_password(a.stdin)
    ossl = openssl3()
    matches, unchecked = [], []
    for h, (c, p) in found.items():
        r = check(password, h, ossl)
        if r:
            matches.append((h, c, p))
        elif r is None:
            unchecked.append((h, c, p))
    del password

    print()
    for h, c, p in matches:
        print(f"MATCH: {h[:20]}...  {p} (commit {c})")
    for h, c, p in unchecked:
        print(f"can't check here: {h[:20]}...  {p} (run this on a Linux host to check it)")
    if matches:
        print("\nThat password is in this repo's history: change it everywhere it's used.")
        return 1
    print(f"No match against the {len(found) - len(unchecked)} hash(es) checked.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
