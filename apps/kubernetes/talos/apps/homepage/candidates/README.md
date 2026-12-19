---
tags: [area/talos, type/readme]
---

# Homepage design candidates

Alternative looks for the Talos Homepage (https://home.talos.hughboi.cc), kept so they can be
tried, compared and picked from later. **None of these is deployed**: the live look is
`../config/custom.css`; Kustomize only reads the files listed in `../kustomization.yaml`.

Each candidate is a complete `custom.css` (the live one plus its own section at the end), plus a
`settings.yaml` or `custom.js` only where it changes one. They use the same `services.yaml` and widgets as
the live page, so they show real data. Screenshots: `screenshots/desktop.jpg` (1920 px wide window)
and `screenshots/phone.jpg` (390 px, real device emulation). All were checked with no sideways
scrolling at phone, tablet (820), laptop (1280) and desktop (1920) widths.

**Live now: the mix** (all of `config/`, since 2026-12-15; saved as `2-the-mix`). Before it: d-matrix (since 2026-11-14, saved in `1-before-the-mix`), a-bento (since 2026-10-22). Going back to any of them is one copy (see *Adopt one*).

| Candidate | Idea | Changes settings? |
|---|---|---|
| [2-the-mix](2-the-mix/) | The complete dashboard (all of `config/`) as it was on 2026-12-15 after the speed fixes, before the compact rack design: the mix (status rail, matrix, full rack) | everything |
| [1-before-the-mix](1-before-the-mix/) | The complete dashboard (all of `config/`) as it was until 2026-12-15, before the design from `homepage-test` replaced it: d-matrix with its own services and script | everything |
| [0-classic](0-classic/) | The look until 2026-10-22: Proxmox and Storage as full-width rows of four, app groups as columns, hover bubbles for CPU/memory | no |
| [a-bento](a-bento/) | Every group a rounded panel in one even grid; hardware on top, apps three across, tiles two across; powered-off hosts as small "off" chips | no |
| [b-launcher](b-launcher/) | Apps as icon squares (phone home screen), big headline numbers on the hardware cards, glass panels on an aurora background. Better suited to a tablet | no |
| [c-console](c-console/) | Ops terminal: monospace, panes titled `~/group`, dense rows with live response times, stats as `label: value`; fits one 1080p screen | `statusStyle` off (response time as text) |
| [d-matrix](d-matrix/) | a-bento with the top bar as one matrix panel (nodes as columns, CPU / MEM / DISK as rows, Longhorn pool as usable space); turns into rows on a phone. Also replaces `custom.js` | no |

Saved 2026-10-22 from the redesign round (mockup gallery: https://claude.ai/artifact/CNh75axNDtENFu3BdiCxgF).

## Try one

```bash
apps/kubernetes/talos/apps/homepage/preview.sh up bento candidates/a-bento 3301
# open http://localhost:3301, then
apps/kubernetes/talos/apps/homepage/preview.sh down bento
```

The preview is a throwaway pod next to the real Homepage (same image, same secrets, same
in-cluster access); Argo CD doesn't touch it.

## Adopt one

Copy its `custom.css` (and `settings.yaml`, if it has one) over the files in `../config/`, open a PR,
merge. Argo CD rolls the Homepage. If the old layout still shows, click the refresh icon (bottom
right) once: Homepage rebuilds its cached page.

## Notes for whoever edits these

- Groups have no IDs; the CSS targets a group by a service inside it, e.g.
  `.services-group:has(li[data-name="Longhorn"])`. Renaming a service in `services.yaml` means
  updating that selector.
- Rules under `#layout-groups` win over plain class rules (the ID counts more), so per-group
  overrides need the `#layout-groups` prefix too.
- Homepage v1.13.1 class names; re-check after an image bump.
