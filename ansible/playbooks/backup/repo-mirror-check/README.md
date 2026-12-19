---
tags: [area/ansible, type/readme]
---

# repo-mirror-check

Every six hours Athena checks that the private GitHub copy of this repo (`github.com/itshughboi/homelab-mirror`, pushed by Gitea's push mirror) is at the same commit as Gitea, and that it is still private. It reports like a backup (`repo-mirror`), so a mirror that stops or a repo that turns public is a critical alert and an urgent ntfy.

```sh
(cd ansible && ansible-playbook playbooks/backup/repo-mirror-check/main.yaml)
```

In Semaphore: template `repo-mirror-check`. On Athena, by hand: `sudo systemctl start repo-mirror-check; journalctl -u repo-mirror-check -n 5`.

Keep in mind:

- It reads GitHub with a deploy key that only exists on Athena. The first run makes the key, prints its public half and stops; add it to the GitHub repo as a read-only deploy key, then run again. A rebuilt Athena makes a new key: delete the old one in GitHub.
- GitHub being behind is fine for 10 hours after the newest commit; longer fails. So does anything that is not simply "behind", and a repo that answers without a login (public).
- When it fails because the mirror stopped: Gitea, the repo, Settings, Mirror Settings shows the error; `scripts/github-mirror-token.sh --list` shows every mirror's last sync, and swaps in a new token when the old one expired.
