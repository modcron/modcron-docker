#!/usr/bin/env python3
"""Third-party notices for plugin jars that are shipped as RELEASED jars, taken from the shipped jar itself.

    jar-notices.py <plugins-dir> <notices-out> [<plugin-id,plugin-id,...> already covered by notices.py]

Every catalogue jar carries its own META-INF/LICENSE, META-INF/NOTICE and META-INF/LICENSES/ (the listing rule). For each
jar in <plugins-dir> that is not already covered, this appends a section to <notices-out>/THIRD-PARTY-NOTICES (the jar's
NOTICE verbatim, the licence files it carries, the embedded libraries of its lib/ folder) and copies the jar's licence
files to <notices-out>/licenses/components/plugin-<id>/. It FAILS (exit 1) when a shipped jar has no LICENSE or no NOTICE,
when an embedded library (lib/*.jar) has no licence text in META-INF/LICENSES/ or is not named in the NOTICE.
That is true to the bytes shipped: nothing is rebuilt.
"""
import hashlib, os, re, sys, zipfile

def main():
    pdir, out = sys.argv[1], sys.argv[2]
    skip = set(x for x in (sys.argv[3] if len(sys.argv) > 3 else '').split(',') if x)
    tpn = os.path.join(out, 'THIRD-PARTY-NOTICES')
    text = open(tpn, encoding='utf-8').read()
    sections, summary, flagged, problems = [], [], [], []
    for jar in sorted(f for f in os.listdir(pdir) if f.endswith('.jar')):
        path = os.path.join(pdir, jar)
        z = zipfile.ZipFile(path)
        names = z.namelist()
        if 'META-INF/MANIFEST.MF' not in names:
            problems.append('%s: the jar has no manifest' % jar); continue
        mf = z.read('META-INF/MANIFEST.MF').decode('utf-8', 'replace').replace('\r', '')
        def mfv(k):
            m = re.search(r'^%s: (.*)$' % re.escape(k), mf, re.M)
            return m.group(1).strip() if m else ''
        pid, ver = mfv('Modcron-Plugin-Id'), mfv('Modcron-Plugin-Version')
        if not pid:
            problems.append('%s: no Modcron-Plugin-Id in the manifest' % jar); continue
        if pid in skip:
            continue
        sha = hashlib.sha256(open(path, 'rb').read()).hexdigest()
        where = '%s %s (released jar %s, sha256 %s)' % (pid, ver, jar, sha[:16])
        if 'META-INF/LICENSE' not in names:
            problems.append('%s: the jar has no META-INF/LICENSE' % where)
        if 'META-INF/NOTICE' not in names:
            problems.append('%s: the jar has no META-INF/NOTICE' % where); continue
        notice = z.read('META-INF/NOTICE').decode('utf-8', 'replace').replace('\r', '')
        lic_files = sorted(n for n in names if n.startswith('META-INF/LICENSES/') and not n.endswith('/'))
        libs = sorted(n for n in names if n.startswith('lib/') and n.endswith('.jar'))
        for lib in libs:
            base = os.path.basename(lib)[:-4]                    # angus-mail-2.0.5
            art = re.sub(r'-\d[\w.\-]*$', '', base).replace('.', '-').lower()   # angus-mail
            has_text = any(os.path.basename(f).lower().startswith(art + '-') and not os.path.basename(f).lower().endswith('notice.md')
                           for f in lic_files)
            if not has_text:
                problems.append('%s: embedded library %s has no licence text in META-INF/LICENSES/' % (where, lib))
            if os.path.basename(lib) not in notice:
                problems.append('%s: embedded library %s is not named in the jar\'s NOTICE' % (where, lib))
        # code shaded in (relocated under .../shaded/<library>/): the NOTICE must name each library
        shaded = sorted(set(m.group(1) for m in (re.search(r'/shaded/([^/]+)/', n) for n in names if n.endswith('.class')) if m))
        for lib in shaded:
            if not re.search(r'(?<![A-Za-z0-9])' + re.escape(lib) + r'(?![A-Za-z0-9])', notice, re.I):   # a whole word: 'io' is not 'version'
                problems.append('%s: the jar shades in code under shaded/%s/ but its NOTICE does not name it' % (where, lib))
        dest = os.path.join(out, 'licenses', 'components', 'plugin-' + pid)
        os.makedirs(dest, exist_ok=True)
        for n in ['META-INF/LICENSE', 'META-INF/NOTICE'] + lic_files:
            if n in names:
                with open(os.path.join(dest, os.path.basename(n)), 'wb') as fh:
                    fh.write(z.read(n))
        short = pid.replace('modcron-nodes-', '')
        summary.append('  plugin %-12s (%s %s, released jar)   %d licence file(s), %d unmodified lib/ jar(s); shaded-in libraries are named in its NOTICE below'
                       % (short, pid, ver, len(lic_files), len(libs)))
        for f in lic_files:
            b = os.path.basename(f)
            if re.search(r'EPL|GPL|LGPL|MPL|CDDL', b) and not b.lower().endswith('notice.md'):
                flagged.append('  * %s [plugin %s] : licence text %s in the jar (see its NOTICE for the licence we rely on and the source address)' % (b, short, b))
        sec = ['-' * 72, 'PLUGIN %s (released jar): from the jar\'s own NOTICE and LICENSES' % short.upper(), '-' * 72,
               'plugin  : %s %s' % (pid, ver), 'jar     : %s (sha256 %s)' % (jar, sha),
               'licence files in the jar (META-INF/LICENSES/): %s' % (', '.join(os.path.basename(f) for f in lic_files) or 'none'),
               'embedded libraries (lib/): %s' % (', '.join(os.path.basename(l) for l in libs) or 'none'),
               'copies   : licenses/components/plugin-%s/' % pid, '', 'NOTICE of the jar (verbatim):', '']
        sec += ['    ' + l if l.strip() else '' for l in notice.rstrip('\n').split('\n')]
        sections.append('\n'.join(sec) + '\n')
    if problems:
        open(os.path.join(out, 'FAILED'), 'a').write('\n'.join(problems) + '\n')
        for p in problems:
            print('jar-notices: ' + p, file=sys.stderr)
        sys.exit(1)
    if summary:
        anchor = re.search(r'^  UI \(modcron-ui.*$', text, re.M)
        text = text[:anchor.end()] + '\n' + '\n'.join(summary) + text[anchor.end():] if anchor else text
        m = re.search(r'^COPYLEFT / RESTRICTED-LICENCE COMPONENTS \(flagged\)\n', text, re.M)
        if m and flagged:
            text = text[:m.end()] + '\n'.join(flagged) + '\n' + text[m.end():]
        text = text.rstrip('\n') + '\n\n' + '\n'.join(sections)
        open(tpn, 'w', encoding='utf-8').write(text)
    print('jar-notices: %d released jar(s) added to THIRD-PARTY-NOTICES; every one has LICENSE, NOTICE and a licence text for each embedded library' % len(sections))

main()
