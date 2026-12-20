#!/usr/bin/env python3
"""Make RomM's covers one shape (2:3) with SteamGridDB's 600x900 art, one approved game at a time.

  covers.py preview            read-only: writes a page of the odd-shaped covers and up to 3 replacements each
  covers.py apply picks.json   uploads the ones picked on that page, through RomM's API

Output goes to $COVERS_OUT (default ~/gitea/romm-covers), including a copy of every current cover.
apply needs a RomM client API token that may edit roms, in $ROMM_TOKEN or the Mac keychain:
  security add-generic-password -a "$USER" -s romm-covers-token -w
The SteamGridDB key never leaves the RomM pod.
"""
import base64, hashlib, html, json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

OUT = Path(os.environ.get("COVERS_OUT", Path.home() / "gitea/romm-covers"))
URL = os.environ.get("ROMM_URL", "https://romm.hughboi.cc")
KUBE = ["kubectl", "--context", "admin@talos-minipc", "-n", "romm", "exec", "-i"]
ART = "https://cdn2.steamgriddb.com/"

# Runs inside the RomM pod: it has the covers, Pillow and the SteamGridDB key.
POD = r'''
import hashlib, io, json, os, re, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from PIL import Image

def get(url, auth=False):
    head = {"User-Agent": "romm-covers/1.0"}
    if auth:
        head["Authorization"] = "Bearer " + os.environ["STEAMGRIDDB_API_KEY"]
    with urllib.request.urlopen(urllib.request.Request(url, headers=head), timeout=20) as r:
        return r.read()

def api(path):
    return json.loads(get("https://www.steamgriddb.com/api/v2/" + path, True))["data"]

def look(rom):
    path = "/romm/resources/" + rom["cover"].split("?")[0]
    data, size = None, None
    if rom["cover"] and os.path.isfile(path):
        data = open(path, "rb").read()
        size = Image.open(io.BytesIO(data)).size
        if abs(size[0] / size[1] - 2 / 3) <= 0.03:
            return None
    out = dict(rom, size=size, sha=hashlib.sha256(data).hexdigest() if data else "", found="", options=[])
    try:
        game = rom["sgdb_id"]
        if game:
            out["found"] = api(f"games/id/{game}")["name"]
        else:
            term = re.sub(r"\(.*?\)|\[.*?\]", "", rom["name"]).strip()
            hits = api("search/autocomplete/" + urllib.parse.quote(term, safe=""))
            if not hits:
                return out
            game, out["found"] = hits[0]["id"], hits[0]["name"]
        grids = api(f"grids/game/{game}?dimensions=600x900&nsfw=false&humor=false&types=static")
        for g in grids[:3]:
            out["options"].append({"url": g["url"], "thumb": g["thumb"]})
    except Exception as e:
        out["error"] = f"{type(e).__name__}: {e}"
    return out

with ThreadPoolExecutor(4) as pool:
    print(json.dumps([r for r in pool.map(look, ROMS) if r]))
'''


def roms():
    sql = ("select json_object('id',r.id,'name',coalesce(r.name,r.fs_name),'platform',p.slug,"
           "'cover',coalesce(r.path_cover_l,''),'sgdb_id',r.sgdb_id) from roms r "
           "join platforms p on p.id=r.platform_id order by p.slug,r.name")
    cmd = KUBE + ["deploy/romm-mariadb", "--", "sh", "-c",
                  f'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mariadb -u root romm -N --raw -e "{sql}"']
    text = subprocess.run(cmd, check=True, capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout
    return [json.loads(line) for line in text.splitlines() if line]


def img(data, label):
    return f'<figure><img src="data:image/*;base64,{data}"><figcaption>{html.escape(label)}</figcaption></figure>'


def page(rows):
    cards = []
    for r in rows:
        now = f"now {r['size'][0]}x{r['size'][1]}" if r["size"] else "no cover"
        current = img(r["current"], now) if r["current"] else "<figure>no cover</figure>"
        picks = [f'<label><input type="radio" name="{r["id"]}" value="" checked>keep{current}</label>']
        picks += [f'<label><input type="radio" name="{r["id"]}" value="{html.escape(o["url"])}">use'
                  f'{img(o["thumb"], "600x900")}</label>' for o in r["options"]]
        note = f"SteamGridDB: {r['found']}" if r["found"] else "not found on SteamGridDB"
        note += f" ({r['error']})" if r.get("error") else ""
        cards.append(f"<section><h2>{html.escape(r['platform'])}: {html.escape(r['name'])}</h2>"
                     f"<p>{html.escape(note)}</p><div>{''.join(picks)}</div></section>")
    return """<!doctype html><meta charset="utf-8"><title>RomM covers</title>
<style>body{font:14px system-ui;margin:24px;background:#16161a;color:#eee}div{display:flex;gap:16px;flex-wrap:wrap}
img{width:160px;height:240px;object-fit:contain;background:#000;display:block}figure{margin:4px 0;width:160px}
button{position:fixed;top:12px;right:12px;font-size:16px;padding:10px 16px}</style>
<h1>%d covers that are not 2:3</h1><p>Pick art for the ones you want changed, then press Save picks.</p>
<button onclick="save()">Save picks</button>%s
<script>function save(){const p={};document.querySelectorAll('input:checked').forEach(i=>{if(i.value)p[i.name]=i.value});
const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(p)]));a.download='picks.json';a.click()}</script>
""" % (len(rows), "".join(cards))


def look_up(batch):
    """One short exec per batch: a long one can lose its stream part way."""
    script = POD.replace("in pool.map(look, ROMS)", f"in pool.map(look, json.loads({json.dumps(json.dumps(batch))}))")
    for attempt in range(3):
        try:
            run = subprocess.run(KUBE + ["deploy/romm", "-c", "romm", "--", "python3", "-"], input=script,
                                 capture_output=True, text=True, timeout=90)
            if run.returncode == 0:
                return json.loads(run.stdout)
            error = run.stderr[-800:]
        except (subprocess.TimeoutExpired, json.JSONDecodeError) as e:
            error = str(type(e).__name__)
    sys.exit("preview failed in the pod:\n" + error)


def original(r):
    """A copy of the current cover, the way back from a replacement. A cut-off transfer fails the hash."""
    path = r["cover"].split("?")[0]
    keep = OUT / "originals" / f"{r['id']}{Path(path).suffix}"
    for attempt in range(4):
        if keep.exists() and hashlib.sha256(keep.read_bytes()).hexdigest() == r["sha"]:
            return keep.read_bytes()
        got = subprocess.run(KUBE[:-1] + ["deploy/romm", "-c", "romm", "--", "cat", "/romm/resources/" + path],
                             capture_output=True, timeout=60, stdin=subprocess.DEVNULL)
        if hashlib.sha256(got.stdout).hexdigest() == r["sha"]:
            keep.write_bytes(got.stdout)
            return got.stdout
    sys.exit(f"could not copy the current cover of {r['name']} whole")


def images(r):
    r["current"] = base64.b64encode(original(r)).decode() if r["sha"] else ""
    for o in r["options"]:
        if not o["thumb"].startswith(ART):
            sys.exit("unexpected thumbnail address: " + o["thumb"])
        got = subprocess.run(["curl", "-sSf", "--max-time", "30", "--retry", "2", o["thumb"]],
                             capture_output=True, check=True, stdin=subprocess.DEVNULL)
        o["thumb"] = base64.b64encode(got.stdout).decode()
    return r


def preview():
    every = roms()
    with ThreadPoolExecutor(3) as pool:
        rows = [r for part in pool.map(look_up, [every[i:i + 20] for i in range(0, len(every), 20)]) for r in part]
    (OUT / "originals").mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(4) as pool:
        rows = list(pool.map(images, rows))
    (OUT / "preview.html").write_text(page(rows))
    print(f"{len(rows)} odd covers, {sum(bool(r['options']) for r in rows)} with replacements: {OUT / 'preview.html'}")


def token():
    if os.environ.get("ROMM_TOKEN"):
        return os.environ["ROMM_TOKEN"]
    return subprocess.run(["security", "find-generic-password", "-s", "romm-covers-token", "-w"],
                          check=True, capture_output=True, text=True).stdout.strip()


def apply(picks_file):
    picks = json.loads(Path(picks_file).read_text())
    for rom, art in picks.items():
        if not (rom.isdigit() and art.startswith(ART)):
            sys.exit(f"not a SteamGridDB pick, stopping: {rom} {art}")
    auth, failed = f"Authorization: Bearer {token()}\n", 0
    (OUT / "new").mkdir(parents=True, exist_ok=True)
    for rom, art in picks.items():
        file = OUT / "new" / f"{rom}{Path(art).suffix}"
        got = subprocess.run(["curl", "-sSf", "--max-time", "60", "-o", str(file), art], stdin=subprocess.DEVNULL)
        code = "download failed"
        if got.returncode == 0:
            # The token goes in on stdin, never on the command line.
            code = subprocess.run(["curl", "-sS", "--max-time", "60", "-o", "/dev/null", "-w", "%{http_code}", "-X", "PUT",
                                   "-H", "@-", "-F", f"artwork=@{file}", f"{URL}/api/roms/{rom}"],
                                  input=auth, capture_output=True, text=True).stdout
        failed += code != "200"
        print(rom, "ok" if code == "200" else f"FAILED ({code})")
    sys.exit(1 if failed else 0)


if sys.argv[1:] == ["preview"]:
    preview()
elif len(sys.argv) == 3 and sys.argv[1] == "apply":
    apply(sys.argv[2])
else:
    sys.exit(__doc__)
