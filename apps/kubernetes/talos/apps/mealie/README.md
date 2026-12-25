---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Mealie

Recipes and meal plans: https://mealie.hughboi.cc.

| | |
|---|---|
| Sign-in | Pocket ID. No account is made for an email Mealie doesn't know: create the Mealie user first, with the Pocket ID email |
| Data | Recipes, pictures and the SQLite database: Longhorn `mealie-data` |
| Secrets | `mealie-env.sops.yaml` and `mealie-oidc.sops.yaml` (the Pocket ID client, made by `sso-clients.sh`) |

- The alert `SecretInImage` names this image: a key packed by its makers inside the image, not one of ours ([chapter 20](../../../../../docs/9-talos/20-Vulnerability-Scanning.md)).
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
- Liftr (workout and meal log) reads recipes, their nutrition and the meal plan over the API with a token of its own; `allow-from-liftr.yaml` lets only Liftr's pod reach port 9000 ([Liftr on Talos](../liftr/README.md)). A recipe's nutrition fields feed Liftr's calorie and protein totals.
