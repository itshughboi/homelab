#!/usr/bin/env python3
"""Prints the ntfy webhook URL Alertmanager uses, from readable templates.

The title and text of an alert in ntfy are ntfy templates carried in the URL (tpl=yes), so they have
to be percent-encoded, which makes them unreadable in apps/docker/monitoring/alertmanager/alertmanager.yaml.
Edit TITLE or MESSAGE here, run this, and paste the URLs into that file.

  scripts/ntfy-alert-url.py                 the three kinds, topic talos-alerts / <topic>
  scripts/ntfy-alert-url.py --decode URL    the reverse: show the templates inside a URL
"""
import sys
import urllib.parse

BASE = "https://ntfy.hughboi.cc"
MESSAGE = ('{{range .alerts}}{{if and (eq $.status "firing") (eq .status "resolved")}}✅ {{end}}'
           '{{or .annotations.summary .annotations.description .labels.alertname}}{{if .labels.pod}} ({{.labels.namespace}}/{{.labels.pod}})'
           '{{else if .labels.namespace}} ({{.labels.namespace}}){{end}}{{"\\n"}}{{end}}')
# kind: (icon while firing, ntfy priority or None, topic)
KINDS = {
    "info": ("⚠️", None, "talos-alerts"),
    "warning or critical": ("🚨", "high", "talos-alerts"),
    "backup": ("🚨 💾", "urgent", "<topic>"),
}


def title(icon):
    return '{{if eq .status "resolved"}}✅ resolved:{{else}}' + icon + '{{end}} {{.commonLabels.alertname}}'


def url(icon, priority, topic):
    parts = ["tpl=yes", "title=" + urllib.parse.quote(title(icon), safe=""),
             "message=" + urllib.parse.quote(MESSAGE, safe="")]
    if priority:
        parts.append("priority=" + priority)
    return f"{BASE}/{topic}?" + "&".join(parts)


if len(sys.argv) == 3 and sys.argv[1] == "--decode":
    for key, value in urllib.parse.parse_qsl(urllib.parse.urlsplit(sys.argv[2]).query):
        print(f"{key}: {value}")
else:
    for kind, (icon, priority, topic) in KINDS.items():
        print(f"# {kind}\n{url(icon, priority, topic)}\n")
