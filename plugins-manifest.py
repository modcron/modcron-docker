#!/usr/bin/env python3
"""Writes <plugins folder>/plugins.json: the list of the plugins the image carries, from the exact jar files.
usage: plugins-manifest.py <folder> <image name> <ids that are kept for upgrades but not part of the starter set, comma separated> [<base plugins.json>]
With a base manifest (the Raspberry Pi image: the base image's list), its entries are kept and the jars of <folder> are added (a jar of the same plugin id replaces the entry).
Format: {"image": "...", "plugins": [{"id", "file", "version", "sha256", "starter"}]}. Fails on a jar without a plugin descriptor,
a file name that is not <plugin id>.jar, or a kept id that is not in the folder."""
import sys, os, json, zipfile, hashlib
folder, image, kept = sys.argv[1], sys.argv[2], [k for k in (sys.argv[3] if len(sys.argv) > 3 else '').split(',') if k]
base = sys.argv[4] if len(sys.argv) > 4 else None
out = json.load(open(base))['plugins'] if base else []
for f in sorted(os.listdir(folder)):
    if not f.endswith('.jar'): continue
    p = os.path.join(folder, f)
    m = dict(l.split(': ', 1) for l in zipfile.ZipFile(p).read('META-INF/MANIFEST.MF').decode().replace('\r', '').splitlines() if ': ' in l)
    pid, ver = m.get('Modcron-Plugin-Id'), m.get('Modcron-Plugin-Version')
    if not pid or not ver: sys.exit('%s has no plugin descriptor' % f)
    if f != pid + '.jar': sys.exit('%s: the file name must be the plugin id (%s.jar)' % (f, pid))
    out = [o for o in out if o['id'] != pid]
    out.append({'id': pid, 'file': f, 'version': ver, 'sha256': hashlib.sha256(open(p, 'rb').read()).hexdigest(), 'starter': pid not in kept})
missing = [k for k in kept if k not in [o['id'] for o in out]] if not base else []
if missing: sys.exit('kept-for-upgrades plugin not in the folder: ' + ', '.join(missing))
if not out or (not base and not any(f.endswith('.jar') for f in os.listdir(folder))): sys.exit('no plugin jars in ' + folder)
with open(os.path.join(folder, 'plugins.json'), 'w') as fh: json.dump({'image': image, 'plugins': out}, fh, indent=1); fh.write('\n')
print('plugins.json: %d plugins (%d kept for upgrades only: %s)' % (len(out), len(kept), ','.join(kept) or '-'))
