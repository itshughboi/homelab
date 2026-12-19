---
tags: [area/ansible, type/readme]
---

# setbook-image

Builds the setbook image (`apps/setbook`) on Athena from main and pushes it to Gitea's registry as `gitea.hughboi.cc/hughboi/setbook:<commit>` and `:latest`. Semaphore template `setbook-image`, started by `scripts/apply-on-merge.sh` after a merge that changes `apps/setbook/Dockerfile`, `api/` or `web/`.

- **Once:** make a Gitea token (Settings, Applications, scope package: Read and Write), then on the Mac run `ansible/playbooks/docker/setbook-image/token.sh` and commit the `registry.sops.yaml` it writes.
- **Each release:** merge the change to `apps/setbook`; the build runs by itself (ntfy `ci` says when it is done or failed). Then `kubectl -n setbook rollout restart deploy/setbook` (the Deployment pulls `:latest`; nothing restarts it yet).
- **The token** is decrypted on the controller and goes to `docker login` on stdin; the play logs out at the end, so no registry credentials stay on Athena.
- **The first build** writes `go.sum` inside the image (`apps/setbook/README.md`); copy it into the repo when you can, so builds are repeatable.
