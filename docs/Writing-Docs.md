---
tags: [area/docs, type/reference]
reviewed: 2026-12-18
---

# Writing docs

Every folder's docs come in up to three kinds of file, each with one job. Mixing them is how a README ends up describing a setup that stopped existing two months ago.

| File | What it holds | What it doesn't |
|---|---|---|
| `README.md` | How it works **today**: what the folder is, the few commands you actually run (usually a script or a Semaphore template), the rules and gotchas. Short; links out for detail. This is the page Gitea shows. | By-hand steps that the automation already does, history, incident stories, retired setups |
| `MANUAL.md` | The by-hand fallback, next to the README: how to do the same thing without the pipeline (automation down, or someone following along without it). The README links to it in one line. Its first line says when it was last checked against the automation. | How things run today (that's the README) |
| `docs/history/YYYY-MM-DD-<topic>.md` | **Why** something changed: overhauls, incidents, migrations, retirements. Written once and not edited afterwards, like the audits. Indexed in [docs/history/README.md](history/README.md). | Instructions. If a rule came out of it ("mount NFS with `_netdev,nofail`"), the rule goes in the README, with a link to the story |
| `docs/adr/NNNN-<title>.md` | A **decision**: context, what was decided, consequences ([ADR format](adr/0001-record-architecture-decisions.md)). Written once; a reversed decision is a new ADR that supersedes it | How it is done (that's the README), the story of getting there (that's history) |

Also: audits in [docs/audits/](audits/README.md); retired code and its README in a `_sunset/` folder next to where it lived.

## Style

- One line per paragraph or list item: no hard-wrapped lines.
- Commands: one per code block, with the `cd` (or `z homelab`) they need, and the branch if it matters.
- Dates as `YYYY-MM-DD`. A "today" statement in a README carries its date, so it can be found when it goes stale.
- Paths in backticks, relative to the repo root, or as relative links. CI checks that they exist.

## Keeping them current

- A PR that changes how something is run changes its README in the same PR. If a README isn't affected, nothing to do.
- CI checks every changed Markdown file (`scripts/ci/docs-check.sh`): relative links and backticked repo paths exist; no history or changelog sections in a README; no hard-wrapped paragraphs; no doc still names a path the branch deleted or renamed. Folders the branch changed without touching their README are listed as a note.
- The README staleness report (`scripts/docs-staleness.sh`) lists each README whose folder has changed since the README last did. It runs monthly from `.gitea/workflows/scheduled.yaml` and sends the list to ntfy `/ci`; run it any time to see which READMEs to read again.
- **Alerts have runbooks.** A new alert rule gets a `summary`, a `description` that says what to do, and a comment above it on why it exists; then `scripts/alerts-doc.py --add-urls` (its `runbook_url`) and `scripts/alerts-doc.py --write` (its section in `docs/runbooks/alerts.md`). CI fails otherwise.

## Tags

Every note starts with front matter (the repo is an Obsidian vault; Dataview queries it, [Dashboard.md](../Dashboard.md) has the views):

```yaml
---
tags: [area/storage, type/readme]
reviewed: 2026-12-18
---
```

- **One `area/`**, the part of the lab it is about: `network`, `dns`, `proxmox`, `athena`, `ansible`, `storage`, `backups`, `security`, `docker`, `monitoring`, `gitops`, `talos`, `opentofu`, `ci`, `docs`, `planning`, `overview`. They match the Gitea issue labels where one exists.
- **One `type/`**, what kind of page it is: `readme` (how it works today), `manual` (by hand), `guide` (a runbook chapter that teaches), `reference`, `runbook` (from a symptom to a fix), `decision` (ADR), `incident`, `history`, `audit`, `retired` (`_sunset/`), `idea`.
- **`reviewed`** (optional): the day the page was last checked line by line against the repo. The dashboard lists pages not reviewed for 90 days.
- Not on `CLAUDE.md`, `AGENTS.md` and the root `README.md`. Generated pages get theirs from their generator. CI (`scripts/ci/docs-check.sh`) checks the tags of every note a branch changes.
