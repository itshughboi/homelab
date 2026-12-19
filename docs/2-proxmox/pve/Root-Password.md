---
tags: [area/proxmox, type/runbook]
reviewed: 2026-12-18
---

# Change the Proxmox root password

The root password lives in two places, and they must stay the same:

| Where | What uses it |
|---|---|
| root on each Proxmox host (`/etc/shadow`, the *Linux PAM* realm) | The web UI (`https://<host>:8006`, user `root`, realm *Linux PAM*), the console, SSH with a password |
| `bootstrap/answers/root-password-hash.age` (encrypted) | Every **future install**: the answer server (and `make-isos.sh`) put it into the answer files in place of `@ROOT_PASSWORD_HASH@`. A reinstalled or new node comes up with it |

One playbook changes both from one prompt.

## Run it

1. Pick the password and **save it in Vaultwarden first** ("Proxmox root"). At least 12 characters; a long passphrase is best (see the cracking table in [5-security/Hash-Leak-Check.md](../../5-security/Hash-Leak-Check.md)).
2. From the Mac:

   ```bash
   cd ~/gitea/homelab && git pull
   cd ansible
   ansible-playbook playbooks/proxmox/root-password/main.yaml -l pve-srv-1,pve-srv-2,pve-srv-3,pve-srv-4 \
     -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ```

   The `-e ...` part is needed from the Mac: the inventory names Athena's key (`homelab-athena_id_ed25519`, what Semaphore uses), which isn't on the Mac.

   **Paste the password from Vaultwarden into both prompts** (don't retype it). It sets root's password on each host, **checks each host stored exactly that**, rewrites `bootstrap/answers/root-password-hash.age` and **checks that too** (`install hash: matches`). A mismatch stops the run with a failed task. List only hosts that are on (an unreachable host just fails its own part). The output shows each host's `passwd -S root` line with today's date.
3. Commit the new hash file in a PR and merge it:

   ```bash
   cd ~/gitea/homelab
   git switch -c root-password-$(date +%F)
   git add bootstrap/answers/root-password-hash.age
   git commit -m "Install password: new root password hash"
   git push origin HEAD:refs/for/main -o topic=root-password -o title="New install password hash"
   ```

4. After the merge, on pve-srv-1: `git -C /root/homelab pull` (the answer server reads the file from there when it starts).
5. Check, any time later:

   ```bash
   scripts/check-root-password.sh
   ```

   A hidden popup asks for the password; you get one line per host plus the install hash, each `matches` or `does NOT match`. Nothing is printed or saved. Then log in to a web UI: user `root`, realm **Linux PAM standard authentication** (root doesn't exist in the "Proxmox VE" realm).

**If a host shows `UNREACHABLE`** (the reason is hidden because the task is `no_log`), check it with `ansible <host> -m ping -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519`:

- `REMOTE HOST IDENTIFICATION HAS CHANGED`: the node was reinstalled and your Mac still has its old host key. Run `ssh-keygen -R <ip>`, then `ssh -i ~/.ssh/homelab-mac_id_ed25519 root@<ip> true` and answer `yes` (compare the fingerprint with the node's console or the install log if in doubt).
- `Permission denied (publickey,password)`: the `-e ansible_ssh_private_key_file=...` part is missing.

- Web UI says `authentication failure (401)` with realm Linux PAM: the host has a different password from the one you're typing. Run `scripts/check-root-password.sh` to see which hosts match; re-run the playbook for the others, pasting from Vaultwarden.

Re-run with `-l` set to just the hosts that failed; it's safe to run again. **Every run rewrites the install hash with the password typed in that run**, so the last run must use the right password (the check above confirms it).

**Safe by design:** the password never reaches a command line, a file or a log. Ansible sends it to `chpasswd` and to `bootstrap/set-root-password.sh --stdin` on standard input, and every task that sees it is `no_log`. Each host stores its own hash (yescrypt). The install hash in git is SHA-512, encrypted with age to the keys in `bootstrap/answers/recipients.txt` (homelab, Mac, pve-srv-1/2/3).

## When

- Now and then, or after anyone else had the password.
- **Right away** if `scripts/check-hash-leaks.py` matches it anywhere ([Hash-Leak-Check.md](../../5-security/Hash-Leak-Check.md)), or if a key in `recipients.txt` leaks (remove that key from the file first, then run this).
- After adding a node: run it with `-l <new node>` so it matches the others (an installed node already has it if the hash file was current when it was installed).

## History

- **2026-10-25:** pve-srv-2/3 were installed with `root-password = "<hash>"`, which Proxmox reads as the *plain* password, so their root password was the hash text itself. pve-srv-1's dated from 2025-02-22 and matched a hash on the public GitHub mirror. This playbook was written to rotate all of them at once. On its first use the second run (pve-srv-2/3) got a different password from the Vaultwarden one, and also rewrote the install hash with it; pve-srv-1 was right. Found with the checker, fixed by re-running with a pasted password. Since then the playbook verifies each host and the install hash itself, and `scripts/check-root-password.sh` exists.
