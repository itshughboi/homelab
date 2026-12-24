---
tags: [area/ansible, type/readme]
---

# liftr-image

Builds the Liftr image (`apps/liftr`) on Athena from main and pushes it to Gitea's registry as `gitea.hughboi.cc/hughboi/liftr:<commit>` and `:latest`. Semaphore template `liftr-image`, started by `scripts/apply-on-merge.sh` after a merge that changes `apps/liftr/` (or by hand). The Go tests run inside the build, so a failing test stops the image.

- **Each release:** merge the change to `apps/liftr`; the build runs by itself. Then `kubectl -n liftr rollout restart deploy/liftr` (the Deployment pulls `:latest`; nothing restarts it yet).
- **The token** is the one `setbook-image` uses (`../setbook-image/registry.sops.yaml`, a Gitea token with `write:package`), decrypted on the controller and given to `docker login` on stdin; the play logs out at the end, so no registry credentials stay on Athena.
- **The cluster pulls** with its own read-only login (`apps/kubernetes/talos/apps/liftr/gitea-registry.sops.yaml`, made by `scripts/gitea-registry-logins.sh liftr`).
