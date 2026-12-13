#!/usr/bin/env python3
# Add games and BIOS from a local folder (a drive on the Mac) to the RomM library on TrueNAS.
# Only what the library doesn't have yet is copied:
#   - skipped: a game already on the NAS (same md5; for a one-file .zip, the file inside), or with the
#     same title as one there (another dump of a game you have); copies of the same game in the
#     source (the No-Intro named one, USA first, is kept); unreadable zips; a game whose title is
#     close to one on the NAS (Mario Kart 64 vs Mario Kart): listed as "similar", COPY_SIMILAR=1 copies them
#   - copied: everything else, under the ES-DE folder name (file names kept)
#   - nothing on the NAS is ever replaced. A different file at the same place is copied next to it
#     as "<name> (import <date>).<ext>" and listed under "both": check both, delete the one not wanted
#   - BIOS (if the source has bios/): the files RomM's player uses go to bios/<system>; the whole
#     folder goes as is to emulator-bios/ (RetroArch/EmuDeck layout, for Bazzite)
# Source layout: <src>/roms/<system>/..., <src>/bios/... (EmuDeck/RetroDECK style).
#   ROMS_SRC=/Volumes/LaCie/Roms python3 apps/kubernetes/talos/apps/romm/import.py           dry run
#   ROMS_SRC=/Volumes/LaCie/Roms APPLY=1 python3 apps/kubernetes/talos/apps/romm/import.py   copy
# Straight to TrueNAS over SSH (no other machine in between). Resumable: each file is written as
# .part and renamed when complete, and a file already there with the same size is skipped.
# Then: Scan in RomM with "New platforms" ticked.
import base64, collections, hashlib, json, os, re, subprocess, sys, zipfile
SRC = os.environ.get('ROMS_SRC', '/Volumes/LaCie/Roms')
NAS = os.environ.get('TRUENAS', 'hughboi@10.10.10.5')
KEY = os.path.expanduser(os.environ.get('SSH_KEY', '~/.ssh/homelab-mac_id_ed25519'))
G = '/mnt/The Archive/Gaming'
APPLY = os.environ.get('APPLY') == '1'
COPY_SIMILAR = os.environ.get('COPY_SIMILAR') == '1'
STAMP = __import__('datetime').date.today().isoformat()
# source folder name -> ES-DE folder name (RomM knows the ES-DE names)
MAP = {'gba': 'gba', 'gb': 'gb', 'gbc': 'gbc', 'n64': 'n64', 'nds': 'nds', '3ds': 'n3ds', 'n3ds': 'n3ds',
       'gamecube': 'gc', 'gc': 'gc', 'wii': 'wii', 'wiiu': 'wiiu', 'switch': 'switch', 'nes': 'nes',
       'snes': 'snes', 'psx': 'psx', 'ps2': 'ps2', 'genesis': 'genesis', 'megadrive': 'genesis'}
# one-off choices for a given source file: put it somewhere else (e.g. a hack/ under its game)
WW = 'Legend of Zelda, The - The Wind Waker (USA)'
SPECIAL = {
  'gamecube/Legend of Zelda, The - The Wind Waker (USA).iso': f'gc/{WW}/{WW}.iso',
  'gamecube/LegendofZeldaTheWindWakerUSAWidescreen.iso': f'gc/{WW}/hack/{WW} (Widescreen).iso',
  'gamecube/The Legend of Linka- The Wind Waker.iso': f'gc/{WW}/hack/The Legend of Linka - The Wind Waker.iso',
}
FIRMWARE = {'gb': ['gb_bios.bin'], 'gbc': ['gbc_bios.bin'], 'gba': ['gba_bios.bin'],
  'nds': ['bios7.bin', 'bios9.bin', 'firmware.bin', 'dsi_bios7.bin', 'dsi_bios9.bin', 'dsi_firmware.bin', 'dsi_nand.bin'],
  'gc': ['GC/USA/IPL.bin'], 'switch': ['switch/prod.keys', 'switch/title.keys', 'switch/firmware/Firmware.19.0.0.zip'],
  'wiiu': ['cemu/keys.txt']}

def ssh(cmd, data=None, **kw):
    return subprocess.run(['ssh', '-o', 'BatchMode=yes', '-i', KEY, NAS, cmd], input=data, check=True, **kw)
def b64(s): return base64.b64encode(s.encode()).decode()
def title(name):  # comparable title: no tags, no dump number, no "The"/"Version", letters and digits only
    t = re.sub(r'\[.*?\]|\(.*?\)', '', os.path.splitext(name)[0])
    t = re.sub(r'^\d{3,4} - ', '', t).lower().replace('&', 'and')
    return re.sub(r'[^a-z0-9]', '', re.sub(r'\b(the|version)\b', '', t))
def payload(path):  # (size, opener) of the game inside a one-file zip, else of the file
    if path.lower().endswith('.zip'):
        z = zipfile.ZipFile(path); m = [i for i in z.infolist() if not i.is_dir()]
        if len(m) == 1: return m[0].file_size, lambda: z.open(m[0])
    return os.path.getsize(path), lambda: open(path, 'rb')
def md5(opener):
    h = hashlib.md5()
    with opener() as f:
        for b in iter(lambda: f.read(1 << 20), b''): h.update(b)
    return h.hexdigest()

# the source: <system>/<file> or <system>/<game folder>/...
src = []
for d in sorted(os.listdir(f'{SRC}/roms')):
    if d.strip().lower() not in MAP:
        if not d.startswith('.'): print(f'not a known system folder, left out: roms/{d}')
        continue
    for root, _, files in os.walk(f'{SRC}/roms/{d}'):
        for f in sorted(files):
            if not (f.startswith('._') or f == '.DS_Store'): src.append(os.path.relpath(os.path.join(root, f), f'{SRC}/roms'))
def dest(r):
    sys_, rest = r.split('/', 1)
    return SPECIAL.get(r, f'{MAP[sys_.strip().lower()]}/{rest}')
def game(rel):  # the game a library path belongs to: its folder under the system, else the file
    p = rel.split('/'); return p[0], (p[1] if len(p) > 2 else p[-1])

bad, sizes = {}, {}
for r in src:
    try: sizes[r] = payload(f'{SRC}/roms/{r}')[0]
    except zipfile.BadZipFile as e: bad[r] = str(e)
# what the NAS has: every game file with its size, and the md5 of those a source file could match
nas_py = r'''
import os, sys, json, hashlib, zipfile
R = "/mnt/The Archive/Gaming/roms"; want = set(json.loads(sys.stdin.read())); out = []
for root, _, files in os.walk(R):
    for f in files:
        if f.endswith(".part"): continue
        p = os.path.join(root, f); s = os.path.getsize(p); op = lambda: open(p, "rb"); inner = s
        try:
            if f.lower().endswith(".zip"):
                z = zipfile.ZipFile(p); m = [i for i in z.infolist() if not i.is_dir()]
                if len(m) == 1: inner = m[0].file_size; op = lambda: z.open(m[0])
            h = None
            if inner in want:
                d = hashlib.md5()
                with op() as fh:
                    for b in iter(lambda: fh.read(1 << 20), b""): d.update(b)
                h = d.hexdigest()
        except Exception: h = None
        out.append([p[len(R)+1:], s, inner, h])
print(json.dumps(out))
'''
nas = json.loads(ssh(f'python3 -c "$(echo {b64(nas_py)} | base64 -d)"', json.dumps(sorted(set(sizes.values()))).encode(), capture_output=True).stdout)
nas_md5 = {h: rel for rel, _, _, h in nas if h}
nas_size = {rel: s for rel, s, _, _ in nas}
nas_titles = collections.defaultdict(dict)
for rel, _, _, _ in nas:
    s, g = game(rel); nas_titles[s][title(g)] = rel

# No-Intro named (tags in brackets) first, USA first, so those are the copies kept
order = sorted(sizes, key=lambda r: ('(' not in r, '(USA' not in r, r))
by_size = collections.Counter(sizes.values()); nas_hashed = {i for _, _, i, h in nas if h}
seen_md5, seen_title, plan, skip, check, both = {}, {}, [], [], [], []
for r in order:
    d = dest(r); sys_, g = game(d); t = title(g); here = f'{SRC}/roms/{r}'
    try: h = md5(payload(here)[1]) if (by_size[sizes[r]] > 1 or sizes[r] in nas_hashed) else None
    except zipfile.BadZipFile as e: bad[r] = str(e); continue
    if h and h in nas_md5: skip.append((r, f'already on the NAS: roms/{nas_md5[h]}')); continue
    if h and h in seen_md5: skip.append((r, f'identical to {seen_md5[h]}')); continue
    if r not in SPECIAL and t in nas_titles[sys_]: skip.append((r, f'same game on the NAS: roms/{nas_titles[sys_][t]}')); continue
    if r not in SPECIAL and (sys_, t) in seen_title: skip.append((r, f'same game as {seen_title[(sys_, t)]}')); continue
    if h: seen_md5[h] = r
    seen_title[(sys_, t)] = r
    near = [v for k, v in nas_titles[sys_].items() if len(k) > 5 and len(t) > 5 and (k in t or t in k)]
    if near:
        check.append((r, near[0]))
        if not COPY_SIMILAR: continue
    if d in nas_size:  # same path, different file: never replace, keep both
        if nas_size[d] == os.path.getsize(here): skip.append((r, f'already on the NAS: roms/{d}')); continue
        base, ext = os.path.splitext(d); alt = f'{base} (import {STAMP}){ext}'
        if any(k.startswith(f'{base} (import ') and v == os.path.getsize(here) for k, v in nas_size.items()):
            skip.append((r, f'already on the NAS next to roms/{d} (an earlier import)')); continue
        both.append((alt, d)); d = alt
    plan.append((r, d))
for r, e in bad.items(): skip.append((r, f'unreadable zip ({e}): not copied, check the file'))

plan.sort(key=lambda x: x[1])
total = sum(os.path.getsize(f'{SRC}/roms/{r}') for r, _ in plan)
for r, d in plan: print(f'copy  roms/{d}' + (f'   (from roms/{r})' if d.split('/', 1)[1] != r.split('/', 1)[1] else ''))
for r, why in sorted(skip): print(f'skip  roms/{r}  -- {why}')
for r, n in check: print(f'similar roms/{r}  -- ' + ('copied anyway (COPY_SIMILAR=1)' if COPY_SIMILAR else 'not copied') + f', the NAS has a similar title: roms/{n}')
for a, d in both: print(f'both  roms/{a}  -- a different file is already at roms/{d}: both kept, check them and delete one')
fw = []
if os.path.isdir(f'{SRC}/bios'):
    fw = [(f'{SRC}/bios/{f}', f'bios/{s}/{os.path.basename(f)}') for s, fs in FIRMWARE.items() for f in fs if os.path.exists(f'{SRC}/bios/{f}')]
    for a, b in fw: print(f'bios  {b}')
    print('bios  the whole bios/ folder, as is  ->  emulator-bios/')
print(f'\n{len(plan)} games to copy ({total/1e9:.1f} GB), {len(skip)} skipped, {len(check)} similar{"" if COPY_SIMILAR else " (not copied)"}, {len(both)} kept beside an existing file, {len(fw)} BIOS files for RomM')
if not APPLY: print('dry run: nothing copied. Run again with APPLY=1.'); sys.exit()

def put(local, d):  # d relative to Gaming. Never replaces: a file already there is left alone
    cmd = (f'p="{G}/$(echo {b64(d)} | base64 -d)"; if [ -e "$p" ]; then echo exists; exit 0; fi; '
           f'mkdir -p "$(dirname "$p")" && cat > "$p.part" && mv -n "$p.part" "$p"')
    with open(local, 'rb') as f: out = ssh(cmd, stdin=f, stdout=subprocess.PIPE).stdout
    print(f'  {"have" if out.strip() == b"exists" else "done"}  {d}', flush=True)
for i, (r, d) in enumerate(plan, 1):
    print(f'[{i}/{len(plan)}] {d}', flush=True); put(f'{SRC}/roms/{r}', f'roms/{d}')
for a, b in fw: put(a, b)
if os.path.isdir(f'{SRC}/bios'):  # thousands of small files: one stream, without macOS ._ files
    tar = subprocess.Popen(['tar', '-c', '-f', '-', '--exclude', '._*', '--exclude', '.DS_Store', '-C', f'{SRC}/bios', '.'],
                           stdout=subprocess.PIPE, env=dict(os.environ, COPYFILE_DISABLE='1'))
    ssh(f'mkdir -p "{G}/emulator-bios" && tar -x --skip-old-files -f - -C "{G}/emulator-bios" && du -sh "{G}/emulator-bios"', stdin=tar.stdout)
print('done. Now: Scan in RomM with "New platforms" ticked.')
