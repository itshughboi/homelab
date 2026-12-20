---
tags: [area/docker, type/readme]
reviewed: 2026-12-19
---

# audiolab

setbook's audio worker, on dock-prod. It reads the two concert shares read-only and sends what it measures to setbook, which shows it under Explore, Recordings (https://setbook.hughboi.cc). It has no page and listens on nothing. The code and what it measures: `apps/setbook/audiolab`, `apps/setbook/docs/modules/audiolab.md`.

- **Sign-in:** a token (`AUDIOLAB_TOKEN`, `.env.sops`), the same one setbook holds; setbook also only lets dock-prod's address use that route. Replace it with `scripts/setbook-audio-token.sh`.
- **First run:** it reads every file once for checksums, then analyses one at a time. On a large library that takes days; `docker logs audiolab` shows where it is. `docker stop audiolab` pauses it, and it carries on where it was.
- **Data:** none here. Everything it finds is in setbook's database.
- **Release:** a change to the worker's code needs a new image tag in `compose.yaml` to be deployed.
