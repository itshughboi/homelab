---
tags: [area/talos, type/readme]
---

# d-matrix: the top bar as one matrix panel

The live look (a-bento) with one change: the row of cluster / node / Longhorn tiles at the top becomes a single panel. Nodes are columns, CPU / MEM / DISK are rows, and the Longhorn pool sits on the right as usable space.

| Width | Layout | Screenshot |
|---|---|---|
| Wide | Matrix with the pool on the right | `screenshots/wide.png` |
| Half window (up to 1100 px) | Same matrix, number above each bar, pool as a footer line | `screenshots/half-window.png` |
| Phone (up to 640 px) | Turned: one row per node, one column per metric | `screenshots/phone.png` |

The screenshots are the panel alone, drawn from a saved copy of the real API responses (2026-11-14), not the whole page.

## How it works

- `custom.js` (the live one plus the "Cluster matrix" block at the end) reads `/api/widgets/kubernetes` and `/api/widgets/longhorn` every 10 s. Those are the routes Homepage's own top-bar tiles use, so the numbers are the same.
- `custom.css` (the live one plus the "CLUSTER MATRIX" section at the end) styles the panel and hides the built-in top bar, but only once the matrix has drawn (`body.hlm-on`). If the script fails, the old top bar stays.
- The kubernetes and longhorn widgets stay in `widgets.yaml`.
- Node names link to their Grafana dashboard, the pool to Longhorn's node page. Hover a cell for the absolute numbers.

## The pool number

"Usable free" is what you can still store, not the raw sum the old tiles showed: for each disk, free space minus Longhorn's reserve, added up, divided by the replica count (`REPLICAS = 2` at the top of the block; keep it equal to `defaultReplicaCount` in `platform/longhorn/values.yaml`). The DISK row is raw, per disk, because it answers a different question: is one node's disk filling up.

## Try it

```bash
apps/kubernetes/talos/apps/homepage/preview.sh up matrix candidates/d-matrix 3304
# open http://localhost:3304, then
apps/kubernetes/talos/apps/homepage/preview.sh down matrix
```

## Adopt it

Copy `custom.css` and `custom.js` over the files in `../../config/`, PR, merge.
