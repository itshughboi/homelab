---
tags: [area/backups, type/history]
---

# 2026-10-25: Vaultwarden backups through n8n, retired

Moved from `apps/docker/vaultwarden/README.md`. The n8n workflow ran this backup daily over SSH with a password; it broke when password SSH was turned off (2026-10-22, `ubuntu/ssh-baseline`) and was replaced by the playbook `vaultwarden/backup.yaml`. The workflow as it was:

1. Schedule Trigger (8:00 am daily)
2. Execute command
   - Credentials to connect with (SSH Password account)
   - Resource: Command
   - Operation: Execute
   - Command (backs up sqlite database + data folder, zips it, encrypts it, puts into local
     backups, purges anything over 45 days, calculates backup size):
   ```sh
   sqlite3 /home/hughboi/data/vaultwarden/data/db.sqlite3 ".backup /home/hughboi/data/vaultwarden/data/db-backup.sqlite3" && sync && BACKUP_DIR="/home/hughboi/data/vaultwarden/backups" && mkdir -p "$BACKUP_DIR" && DATE=$(TZ="America/Denver" date +%F) && TAR_FILE="$BACKUP_DIR/vaultwarden-$DATE.tar.gz" && ENC_FILE="$TAR_FILE.age" && tar --warning=no-file-changed -czf "$TAR_FILE" -C /home/hughboi/data/vaultwarden data && age -r age15zjkhtmytnx5l6fhhpte6gg5ha9ede28tgwcd2ewxtwth9l5090sve0rv6 -o "$ENC_FILE" "$TAR_FILE" && sha256sum "$ENC_FILE" > "$ENC_FILE.sha256" && rm "$TAR_FILE" && rm /home/hughboi/data/vaultwarden/data/db-backup.sqlite3 && LATEST=$(ls -t "$BACKUP_DIR"/vaultwarden-*.tar.gz.age | head -1) && SIZE=$(du -h "$LATEST" | awk '{print $1}') && PURGED=$(find "$BACKUP_DIR" \( -name "*.tar.gz.age" -o -name "*.tar.gz.age.sha256" \) -type f -mtime +45 -print -delete | tr '\n' ' ') && printf "size=%s purged=%s\n" "$SIZE" "${PURGED:-None}"
   ```
   - Working Directory: `/home/hughboi/`
   - Settings: ALWAYS OUTPUT DATA / On Error (Continue)
3. IF
   - Condition: `{{ $json.code }}` is equal to **0** ← True Route
4. Success Path:
   - HTTP POST to `https://ntfy.hughboi.cc/n8n`
   - Body Content Type: Raw
   - Send Body (checked):
     ```
     Vaultwarden backup completed!
     Date/Time: {{ $now.format('yyyy-MM-dd HH:mm:ss') }}
     Content: {{ $json.stdout }}
     ```
5. Failure Path:
   - Body:
     ```
     Vaultwarden Backup FAILURE - {{ $now.format('yyyy-MM-dd HH:mm:ss') }}
     Error: {{ $json.stderr }}
     ```

## The monthly restore test in n8n

Also retired: every run of `vaultwarden/backup.yaml` now test-restores its own archive.

- Node 1 — Schedule
  - 1x month
- Node 2 — SSH
  - Find latest backup
  ```sh
  ls -t /home/hughboi/data/vaultwarden/backups/*.tar.gz.age | head -1
  ```
- Node 3 — Code (JavaScript)
  - Data modification (Raw → Structured)
  ```js
  return [{
    json: {
      ...$json,
      backup: $json.stdout.trim()
    }
  }];
  ```
- Node 4 — SSH
  - Decrypt backup (Expression):
  ```sh
  BACKUP="{{ $json.backup }}"
  BACKUP_DIR=$(dirname "$BACKUP")
  BACKUP_FILE=$(basename "$BACKUP")
  TMP=$(mktemp -d)

  # 1. Change to the directory so sha256sum finds the file correctly
  cd "$BACKUP_DIR"

  # 2. Verify Checksum
  if ! sha256sum -c "$BACKUP_FILE.sha256" > /dev/null 2>&1; then
      printf '{"status":"fail","error":"checksum_mismatch","backup":"%s"}' "$BACKUP"
      exit 0
  fi

  # 3. Decrypt
  if age -d -i ~/.config/age/keys.txt "$BACKUP_FILE" > "$TMP/vw.tar.gz" 2>/dev/null; then
      printf '{"status":"ok","backup":"%s","tmp":"%s"}' "$BACKUP" "$TMP"
  else
      printf '{"status":"fail","error":"decryption_failed","backup":"%s"}' "$BACKUP"
  fi
  ```
- Node 5 — Code (JavaScript)
  - JSON parse → object:
  ```js
  const data = JSON.parse($json.stdout);

  return [{
    json: {
      backup: data.backup,
      tmp: data.tmp.replace("tmp:", "")
    }
  }];
  ```
- Node 6 — SSH
  - Extract backup (Expression):
  ```sh
  TMP="{{ $json.tmp }}" && tar -xzf "$TMP/vw.tar.gz" -C "$TMP" && printf "$TMP"
  ```
- Node 7 — Code (JavaScript)
  ```js
  for (const item of $input.all()) {
    item.json.myNewField = 1;
  }

  return $input.all();
  ```
- Node 8 — SSH
  - Start vaultwarden test container (Expression):
  ```sh
  # 1. Setup path
  TMP=$(echo "{{ $json.stdout }}" | head -n 1 | tr -d '"')

  # 2. Start container and WAIT for it to be ready
  docker run -d --rm --name vw-test -p 8093:80 -v "$TMP/data:/data" vaultwarden/server:latest > /dev/null
  until curl -sf http://localhost:8093/alive > /dev/null; do sleep 1; done

  # 3. RUN THE CHECKS while it is still running
  STATUS="ok"
  ERROR=""
  if ! curl -sf http://localhost:8093/api/config > /dev/null; then
      ERROR="api_failed"
  elif ! (sqlite3 "$TMP/data/db.sqlite3" "PRAGMA integrity_check;" || sqlite3 "$TMP/db.sqlite3" "PRAGMA integrity_check;") | grep -q "ok"; then
      ERROR="sqlite_failed"
  fi

  # 4. NOW TEARDOWN (Only after checks are done)
  [ -n "$ERROR" ] && STATUS="fail"
  docker stop vw-test > /dev/null || true

  # 5. Output the result to n8n
  printf '{"status":"%s","error":"%s","backup":"%s"}\n' "$STATUS" "$ERROR" "{{ $('Extract Path').item.json.backup }}"
  ```
- Node 9 — IF
  ```
  {{ JSON.parse($('Start Test Container').item.json.stdout).status }} == ok
  ```
  - Success: POST to `https://ntfy.hughboi.cc/n8n`, raw body:
    `Vaultwarden Restore Test PASSED | Backup={{ $json.backup }} | Time={{ $now }}`
  - Failure: POST to `https://ntfy.hughboi.cc/n8n`, raw body:
    `Vaultwarden Restore Test FAILED | Error={{ $json.error }} | Backup={{ $json.backup }} | Time={{ $now }}`
