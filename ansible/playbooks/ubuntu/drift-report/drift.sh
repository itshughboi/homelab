#!/usr/bin/env bash
# Read-only. Lists what on this host was configured outside the OS packages: the things that have to
# come from a playbook (or be written down) for the host to be rebuildable. Run by main.yaml as root.
# A line here is not a problem by itself: it is either owned by a playbook, or a to-do.
set -u
REPO_HINT=${1:-/home/hughboi/homelab}
sec() { printf '\n== %s\n' "$1"; }
none() { [ -s "$1" ] && sed 's/^/  /' "$1" || echo "  (none)"; }
T=$(mktemp); trap 'rm -f "$T"' EXIT
unowned() { # files under the given paths that no package owns
  for p in "$@"; do [ -e "$p" ] || continue
    find "$p" -xdev \( -type f -o -type l \) 2>/dev/null | while read -r f; do
      dpkg -S "$f" >/dev/null 2>&1 || echo "$f"
    done
  done
}

echo "DRIFT REPORT $(hostname)  $(. /etc/os-release; echo "$PRETTY_NAME")  kernel $(uname -r)  $(date -u +%F)"

sec "cron: user crontabs"
for u in $(cut -d: -f1 /etc/passwd); do
  crontab -l -u "$u" 2>/dev/null | grep -vE '^\s*(#|$)' | sed "s/^/$u: /"
done > "$T"; none "$T"

sec "cron: files in /etc/cron.* that no package owns"
unowned /etc/cron.d /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /etc/cron.monthly | grep -v '/\.placeholder$' > "$T"; none "$T"

sec "systemd: unit files in /etc/systemd/system that no package owns (hand-made or playbook-made)"
find /etc/systemd/system -maxdepth 1 -type f 2>/dev/null | while read -r f; do dpkg -S "$f" >/dev/null 2>&1 || echo "$(basename "$f")  [$(systemctl is-enabled "$(basename "$f")" 2>/dev/null || echo -)/$(systemctl is-active "$(basename "$f")" 2>/dev/null)]"; done | sort > "$T"; none "$T"

sec "systemd: drop-in overrides (*.d/*.conf) that no package owns"
find /etc/systemd -path '*.d/*.conf' -type f 2>/dev/null | while read -r f; do dpkg -S "$f" >/dev/null 2>&1 || echo "$f"; done | sort > "$T"; none "$T"

sec "systemd: failed units"
systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' > "$T"; none "$T"

sec "/etc: package config files that were changed from the packaged version"
dpkg --verify 2>/dev/null | awk '$2=="c" {print $3}' | grep -vE '^/etc/(machine-id|hostname)$' | sort > "$T"; none "$T"

sec "/etc: added files in the usual configuration folders (no package owns them)"
unowned /etc/sysctl.d /etc/sudoers.d /etc/apt/sources.list.d /etc/apt/apt.conf.d /etc/apt/keyrings /etc/docker /etc/netplan \
  /etc/ssh/sshd_config.d /etc/modules-load.d /etc/modprobe.d /etc/udev/rules.d /etc/logrotate.d /etc/samba \
  /etc/exports /etc/exports.d /etc/security/limits.d /etc/fail2ban /etc/tmpfiles.d /etc/NetworkManager /etc/network/interfaces.d \
  /etc/default 2>/dev/null | grep -vE 'cloud|\.dpkg-|README|/etc/default/(grub|locale|keyboard)$' | sort > "$T"; none "$T"

sec "fstab: lines outside a managed block (not root/boot/swap)"
awk '/# BEGIN /{m=1} /# END /{m=0; next} !m' /etc/fstab | grep -vE '^\s*(#|$)' | awk '$2!="/" && $2!~"^/boot" && $3!="swap" && $2!="none"' > "$T"; none "$T"

sec "/etc/hosts: lines beyond localhost"
grep -vE '^\s*(#|$)|localhost|ip6-|^127\.0\.1\.1' /etc/hosts > "$T"; none "$T"

sec "packages: installed by hand after the OS install"
if [ -f /var/log/installer/initial-status.gz ]; then
  comm -23 <(apt-mark showmanual | sort -u) <(gzip -dc /var/log/installer/initial-status.gz | sed -n 's/^Package: //p' | sort -u) > "$T"
else
  # cloud image / Proxmox: no installer record, so use the apt history (what was asked for by name)
  { zcat -f /var/log/apt/history.log* 2>/dev/null | grep -hoP '^Commandline: (apt|apt-get) install \K.*' | tr ' ' '\n' | grep -vE '^-|^$|=|::' ; } | sort -u > "$T"
fi
{ tr '\n' ' ' < "$T" | fold -s -w 110; echo; } | grep -v '^$' > "$T.2"; none "$T.2"; rm -f "$T.2"

sec "software outside packages: /usr/local/bin, /usr/local/sbin, /opt"
{ ls -1 /usr/local/bin /usr/local/sbin 2>/dev/null | grep -vE '^(/|$)' ; ls -1d /opt/*/ 2>/dev/null; } | sort -u > "$T"; none "$T"

sec "users: accounts that can log in, their groups, number of SSH keys"
awk -F: '($3>=1000 || $3==0) && $7 !~ /(nologin|false)$/ {print $1" "$6}' /etc/passwd | while read -r u h; do
  k=0; [ -f "$h/.ssh/authorized_keys" ] && k=$(grep -cvE '^\s*(#|$)' "$h/.ssh/authorized_keys")
  echo "$u  groups: $(id -nG "$u" | tr ' ' ',')  ssh keys: $k"
done > "$T"; none "$T"

if command -v docker >/dev/null 2>&1; then
  sec "docker: containers not started from a compose folder under $REPO_HINT"
  docker ps -a --format '{{.Names}}|{{.Label "com.docker.compose.project.working_dir"}}|{{.Image}}' 2>/dev/null \
    | awk -F'|' -v r="$REPO_HINT" 'index($2, r)!=1 {print $1"  ("($2==""?"docker run, no compose":$2)")  "$3}' > "$T"; none "$T"
  sec "docker: host folders bound into containers that are outside the repo and /mnt (data folders a rebuild must recreate)"
  docker ps -a --format '{{.Names}}' 2>/dev/null | while read -r c; do
    docker inspect "$c" --format '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}{{println}}{{end}}{{end}}' 2>/dev/null
  done | grep -vE "^($REPO_HINT|/mnt/|/var/run/|/run/|/etc/localtime|/etc/timezone|/proc|/sys|/dev|/var/lib/docker|/$|$)" \
    | awk -F/ '{print (NF>5 ? "/"$2"/"$3"/"$4"/"$5 : $0)}' | sort | uniq -c | awk '{print $2"  ("$1" binds)"}' > "$T"; none "$T"
fi

sec "state"
echo "  reboot required: $([ -f /var/run/reboot-required ] && echo yes || echo no)   pending updates: $(apt list --upgradable 2>/dev/null | grep -c upgradable)   disk /: $(df -h / | awk 'NR==2{print $5}')   swap used: $(free -m | awk '/Swap/{ if ($2>0) printf "%d%%", $3*100/$2; else print "none"}')"
