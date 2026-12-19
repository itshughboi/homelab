---
tags: [area/docs, type/readme]
reviewed: 2026-12-19
---

# Docs

The same pages with a search box: https://docs.hughboi.cc. How pages are written and tagged: [Writing-Docs.md](Writing-Docs.md).

| You want to | Open |
|---|---|
| See the lab on one screen, or rebuild it | [QUICKSTART.md](QUICKSTART.md), then [BUILD.md](BUILD.md) |
| Know what breaks when something stops | [Dependency-Map.md](Dependency-Map.md) |
| Act on an alert | [runbooks/alerts.md](runbooks/alerts.md), [Notifications.md](Notifications.md) |
| Restore something | [Backup-Recovery.md](Backup-Recovery.md) |
| Get a change live, or choose between Docker and Talos | [Deployment-Routes.md](Deployment-Routes.md) |
| See what runs on a timer | [Schedules.md](Schedules.md) |
| See what is done and what is next | [Roadmap.md](Roadmap.md) |

| Section | About |
|---|---|
| [1-networking](1-networking/README.md) | VLANs, firewall, DNS, speeds measured |
| [2-proxmox](2-proxmox/index.md) | The hosts and their VMs |
| [3-athena](3-athena/index.md) | The management VM: Gitea, Semaphore, BIND, Ansible |
| [4-storage](4-storage/index.md) | TrueNAS and Proxmox Backup Server |
| [5-security](5-security/index.md) | Standard, secrets, certificates, encryption |
| [6-docker](6-docker/index.md) | Docker services and deploy on merge |
| [8-gitops](8-gitops/index.md) | Git workflow and SOPS |
| [9-talos](9-talos/index.md) | The Kubernetes cluster, chapter by chapter |
| [adr](adr/README.md), [history](history/README.md), [incidents](incidents/README.md), [audits](audits/README.md) | Decisions, why things changed, what went wrong, what was checked |
| [future](future/README.md), [_sunset](_sunset/index.md) | Ideas, and retired things |

The numbers follow the order a rebuild goes in. 7 was k3s, replaced by Talos (9) and now in `_sunset`; the others kept their numbers so that links stay good.
