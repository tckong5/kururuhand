#!/usr/bin/env python3
"""The drawing (hand.svg + pose.js) → the parts used by the app (Assets/Rig) and the pictures the tests compare with. Usage: python3 export.py [folder for the pictures]"""
import base64, html, json, re, shutil, subprocess, sys, tempfile
from pathlib import Path
here = Path(__file__).parent; root = here.parent.parent
REFS = [[p, 'st'] for p in (0, .5, 1, 1.3, 1.6, 2, 2.4, 2.8, 3.3, 3.7, 4, 4.2, 4.36, 4.45, 4.7)] + \
       [[p, 'hm'] for p in (3.2, 3.5, 3.7, 4, 4.12, 4.2, 4.25, 4.5, 4.8)] + [[p, 'rd'] for p in (3.2, 3.5, 3.8, 4, 4.24, 4.5, 4.8)]
page = (here / 'export.html').read_text().replace('<!--SVG-->', (here / 'hand.svg').read_text()) \
    .replace('/*POSE*/', (here / 'pose.js').read_text() + 'const REFS=' + json.dumps(REFS) + ';')
with tempfile.TemporaryDirectory() as t:
    f = Path(t) / 'e.html'; f.write_text(page)
    dom = subprocess.run(['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '--headless=new', '--disable-gpu', '--no-first-run',
                          f'--user-data-dir={t}/u', '--virtual-time-budget=120000', '--dump-dom', f.as_uri()], capture_output=True, text=True, timeout=110).stdout
s = html.unescape(re.search(r'<pre id="out">(.*?)</pre>', dom, re.S)[1])
if not s.startswith('{'): sys.exit(s or 'nothing came out')
d = json.loads(s)
out = root / 'Assets/Rig'; shutil.rmtree(out, ignore_errors=True); out.mkdir(parents=True)
for n, b in d['parts']: (out / f'{n}.png').write_bytes(base64.b64decode(b))
(out / 'rig.json').write_text(json.dumps(d['tree']))
if len(sys.argv) > 1:
    r = Path(sys.argv[1]); r.mkdir(parents=True, exist_ok=True)
    for n, b in d['refs']: (r / f'{n}.png').write_bytes(base64.b64decode(b))
print(len(d['parts']), 'parts,', len(d['refs']), 'refs')
