---
tags: [area/talos, type/guide]
---

# Homepage health score

How the dashboard at https://home.hughboi.cc decides **Healthy / Degraded / Critical** and the six chips under it. The page works it out in the browser from the same numbers it shows (`apps/kubernetes/talos/apps/homepage/config/custom.js`, function `health()`); nothing is stored. Hover the summary for a short version, click it for this page.

## The six chips

Each chip starts at **100** every time the page redraws (every 30 seconds) and loses points for what is wrong right now. A chip never goes below 0.

| Chip | Loses points for |
|---|---|
| **Compute** | a host down (−15), a host at 85 % memory or more (−2), a VM stopped (−5), the central Prometheus not answering (−30), and any firing alert that matches no other chip |
| **Storage** | a pool, volume or datastore at 85 % or more: (use − 80) × 1.5, at most −30 (90 % costs 15, 100 % costs 30); storage alerts |
| **Backups** | a backup older than its allowed age (−10 each); backup, restore and snapshot alerts |
| **Network** | the UniFi poller not answering (−10); UniFi, DNS, Tailscale and probe alerts |
| **Cluster** | a Talos node not ready (−15), each unhealthy Argo CD app (−5), each app out of sync (−2), the cluster Prometheus not answering (−30); Kubernetes, etcd, Argo CD and Cilium alerts |
| **Security** | a certificate that expires within 14 days (−10); certificate, secret and drift alerts |

A firing alert costs **20** if critical, **6** if warning and **2** if info. Which chip it hits comes from its name: the first chip in the order Storage, Backups, Network, Security, Cluster whose words appear in it (for example *Backup*, *Restore* or *Snapshot* means Backups), otherwise Compute. Watchdog and InfoInhibitor never count. Hover a chip for its score and each reason with what it cost.

## Colours and the overall state

- A chip's dot is **green** at 85 or more, **amber** from 50 to 84, **red** below 50.
- The word (**Healthy**, **Degraded**, **Critical**) follows the **worst** chip, with the same cut-offs: one red chip makes the whole lab Critical.
- The ring's colour also follows the worst chip; how full it is shows the **average** of the six.
- So one warning alert (−6) leaves its chip at 94 and the lab Healthy; three warnings or one critical alert on the same chip (−18 or −20) make it Degraded.

## The line under it

`hosts · apps · alerts` counts what answers: hosts with node_exporter up, apps whose status check answered below HTTP 400, and the firing alerts. Hover it for what is down: hosts, stopped VMs, and apps not answering with the status they gave.

## Changing it

The weights and cut-offs are in `health()` and `color()` in `custom.js`, and the alert-name patterns in `CAT` just above them. Change them there and update this page in the same commit.
