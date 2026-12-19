---
tags: [area/docs, type/decision]
reviewed: 2026-12-18
---

# 12. Docs: sections by system, ADRs, alert runbooks, tags

- **Status:** accepted
- **Date:** 2026-12-18

## Context

The docs had grown with the lab and fallen behind it: duplicates, retired setups still described, stories mixed into how-tos. A full re-architecture by purpose (build, run, reference, why) was considered and rejected: it would make every path unfamiliar and break around 115 references in code. The repo is also read as an Obsidian vault.

## Decision

Keep the numbered sections by system (`1-networking` to `9-talos`, the missing 7 stays) and fix the content: one page per topic, kebab-case file names, incident write-ups to `docs/incidents/` and other stories to `docs/history/`, retired pages to `_sunset/`. Add three team habits: decisions as ADRs (this folder), a runbook for every alert, generated from the rules into `docs/runbooks/` and linked from each notification, and front-matter tags on every note for Dataview. Rules: [Writing-Docs.md](../Writing-Docs.md).

## Consequences

- The map stays familiar; the content becomes trustworthy, checked by `scripts/ci/docs-check.sh`.
- Anchors use the docs site's style, so in Obsidian a link to a section opens the page at the top.
