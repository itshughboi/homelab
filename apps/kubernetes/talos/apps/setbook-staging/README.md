---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# setbook staging

The next release of setbook, at https://setbook-staging.hughboi.cc behind the Pocket ID sign-in: its own database, the image built from `apps/setbook` on the `setbook-staging` branch of this repository. It doesn't collect posters, so the sources are asked only once.

- **Release to staging:** run the Semaphore template `setbook-image-staging`, then `kubectl -n setbook-staging rollout restart deploy/setbook`.
- **Manifests:** `../setbook`, patched by `kustomization.yaml`. It reads the same secrets as production.
