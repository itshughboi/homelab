---
tags: [area/docs, type/decision]
reviewed: 2026-12-18
---

# 1. Record architecture decisions

- **Status:** accepted
- **Date:** 2026-12-18

## Context

Why the lab is built the way it is lived in many places: the Roadmap's "decided" notes, `docs/history/` stories, README asides and commit messages. Finding the reason for a choice meant reading all of them, and a reversed decision left its old reasoning behind in pages that still looked current.

## Decision

Every significant architecture decision gets an Architecture Decision Record in `docs/adr/`, in Michael Nygard's format: a number, a title, status, date, context, decision, consequences. One decision per file, `NNNN-title-in-kebab-case.md`, numbered in order, listed in [README.md](README.md).

An ADR is not edited once accepted, except its status. A changed decision is a new ADR that says "Supersedes N", and the old one's status becomes "Superseded by M". `docs/history/` keeps the stories of incidents and migrations; an ADR is the decision itself, short enough to read in two minutes.

## Consequences

- A newcomer, or the owner in a year, reads `docs/adr/` to learn why, and the pages elsewhere to learn how.
- Reversing a decision is a visible act, with its own context.
- Decisions taken before 2026-12-18 are written down after the fact (ADRs 2 to 12), dated when they were made, from the Roadmap and the history pages.
