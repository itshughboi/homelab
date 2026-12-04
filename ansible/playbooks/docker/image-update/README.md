# image-update

Pulls the latest image layers for all pinned-tag Docker Compose services on dock-prod and recreates containers where the image changed.

## What it does

Finds all compose projects under `/home/hughboi/code`, runs `docker compose pull` on each, then `docker compose up -d` to recreate only containers where the image digest changed. Does **not** change tags — only pulls new layers for already-pinned versions.

## Run

```sh
(cd ansible && ansible-playbook playbooks/docker/image-update/main.yaml -l dock-prod)   # by hand from the Mac
```

## Notes

- Use this for patch releases within a pinned tag (e.g., `grafana:10.x.x` → latest `10.x.x` build)
- To change a tag (major/minor bumps), update the compose file first via a Renovate PR, then run this
- Projects can be skipped by adding them to `skip_projects` in the vars
- Sends ntfy notification on completion with a summary of what changed

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `.gitea/workflows/scheduled.yaml`; run it by hand. Image changes normally arrive as a Renovate PR and deploy on merge through `sops-deploy`.

## Target

`docker` group, limited to `dock-prod` (`10.10.10.10`)
