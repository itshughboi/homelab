#!/usr/bin/env python3
"""Export the Kubernetes dashboards of the kube-prometheus-stack chart as plain JSON files.

The Talos Grafana gets these dashboards from the chart itself. The central Grafana on the monitor VM
has the same metrics (the cluster's Prometheus remote-writes everything) but no chart, so this
writes the dashboards into apps/docker/monitoring/grafana/dashboards/Kubernetes/ for it.
Re-run after upgrading the chart (apps/kubernetes/talos/argocd/apps/kube-prometheus-stack.yaml):

    scripts/k8s-dashboards-export.py            # chart version from the Argo CD app
    scripts/k8s-dashboards-export.py 92.10.1    # or a given version

No Helm needed: each dashboard is one line of Go template made of raw strings, a few values and
if/else on "multicluster"; this evaluates exactly that (and fails loudly on anything else).
"""
import io, json, pathlib, re, sys, tarfile, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "apps/docker/monitoring/grafana/dashboards/Kubernetes"
APP = ROOT / "apps/kubernetes/talos/argocd/apps/kube-prometheus-stack.yaml"
# Not on this cluster: Windows/AIX/macOS nodes, kube-proxy (Cilium replaces it), the multi-cluster view
SKIP = re.compile(r"windows|aix|darwin|^proxy$|multicluster")
VALUES = {  # what the chart would fill in: its defaults, and the job names this cluster uses
    ".Values.grafana.defaultDashboardsInterval": "1m",
    ".Values.grafana.defaultDashboardsTimezone": "browser",
    ".Values.grafana.defaultDashboardsEditable": "false",   # provisioned from git: change the chart, not the UI
    "$kubeletJob": "kubelet",
    "$kubeSchedulerJob": "kube-scheduler",
    "$kubeControllerManagerJob": "kube-controller-manager",
    "$kubeApiserverJob": "apiserver",
    "$kubeProxyJob": "kube-proxy",
}


def render(line: str, name: str) -> str:
    out, stack, i = [], [], 0          # stack of booleans: is the current branch active?
    while i < len(line):
        j = line.find("{{", i)
        if j < 0:
            if all(stack): out.append(line[i:])
            break
        if all(stack): out.append(line[i:j])
        if line.startswith("{{`", j):                       # raw string: {{`...`}}
            k = line.index("`}}", j + 3)
            if all(stack): out.append(line[j + 3:k])
            i = k + 3
            continue
        k = line.index("}}", j)
        act = line[j + 2:k].strip().strip("-").strip()
        i = k + 2
        if act.startswith("if "):
            if "multicluster" not in act: sys.exit(f"{name}: unknown condition: {act}")
            stack.append(False)                              # one cluster: the multicluster branches are off
        elif act == "else":
            stack[-1] = not stack[-1]
        elif act == "end":
            stack.pop()
        elif act in VALUES:
            if all(stack): out.append(VALUES[act])
        else:
            sys.exit(f"{name}: unknown template action: {act}")
    if stack: sys.exit(f"{name}: unbalanced if/end")
    return "".join(out)


def main():
    version = sys.argv[1] if len(sys.argv) > 1 else re.search(
        r"chart: kube-prometheus-stack\s+targetRevision: ([0-9.]+)", APP.read_text()).group(1)
    url = ("https://github.com/prometheus-community/helm-charts/releases/download/"
           f"kube-prometheus-stack-{version}/kube-prometheus-stack-{version}.tgz")
    src = sys.argv[2] if len(sys.argv) > 2 else None        # optional: an already downloaded .tgz
    data = pathlib.Path(src).read_bytes() if src else urllib.request.urlopen(url, timeout=60).read()
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.json"): old.unlink()
    n = 0
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        for m in sorted(tar.getmembers(), key=lambda m: m.name):
            mm = re.search(r"templates/grafana/dashboards-1\.14/([^/]+)\.yaml$", m.name)
            if not mm or SKIP.search(mm.group(1)): continue
            name = mm.group(1)
            text = tar.extractfile(m).read().decode()
            line = re.search(rf"^  {re.escape(name)}\.json: \|-\n    (.*)$", text, re.M)
            if not line: sys.exit(f"{name}: dashboard line not found")
            dash = json.loads(render(line.group(1), name))  # must be valid JSON, or stop
            (OUT / f"{name}.json").write_text(json.dumps(dash, indent=2, ensure_ascii=False) + "\n")
            print(f"  {name}.json  ({dash.get('title')})")
            n += 1
    (OUT / "README.md").write_text(
        "# Kubernetes dashboards (generated)\n\n"
        f"Exported from the kube-prometheus-stack chart **{version}** by `scripts/k8s-dashboards-export.py`. "
        "Don't edit these files: re-run the script after a chart upgrade. "
        "The Talos Grafana shows the same dashboards straight from the chart (folder *Kubernetes* there too).\n")
    print(f"{n} dashboards from chart {version} -> {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
