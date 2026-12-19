#!/usr/bin/env python3
"""Adds the section "MODIFIED THIRD-PARTY COMPONENTS" to THIRD-PARTY-NOTICES.

    modified-components.py <plugins-dir> <notices-out>

Every plugin jar shipped in the image carries META-INF/NOTICE. Where that NOTICE says a third-party component is modified
(an entry of the form "  <Name> <version> ..." followed by indented lines, or a block of lines in its "Third-party code
included in this repository's source" part), the entry is copied here word for word under the name of its plugin, so that
the image's top-level notices name every modification of a third-party component that ships in the image, and where its
source and diff are.

The build FAILS (exit 1) when
  - a modification entry names no place for its source or diff (a "source repository", "src/", "third-party/", "diff", "original:" or an
    address), or
  - the section does not hold every entry found (checked on the written file), or
  - a jar has no META-INF/NOTICE.
Components of the server itself and of the UI are not touched by this script: a modification there is named in notices.py's
own sections."""
import os, re, sys, zipfile

MOD = re.compile(r'\bmodified\b|\bmodifications?\b|\bpatched\b', re.I)
NEG = re.compile(r'\b(not|never|un)\s*modified|unmodified|not changed|are not changed|no modification', re.I)
PLACE = re.compile(r'source repository|src/|third-party/|diff|original:|https?://|tag v?\d', re.I)


def entries(notice):
    """blocks of the NOTICE: a paragraph (up to a blank line), cut further at an entry header of an indented list: a line with
    exactly 2 spaces of indent (not a "- " item, not a line starting "The " or "(") whose previous non-blank line is not itself indented by 2 (a wrapped header line)."""
    lines = notice.replace('\r', '').split('\n')
    ind = lambda l: len(l) - len(l.lstrip(' '))
    blocks, cur, after_blank = [], [], True
    for i, ln in enumerate(lines):
        if not ln.strip():
            if cur:
                blocks.append(cur)
            cur, after_blank = [], True
            continue
        prev = next((x for x in reversed(lines[:i]) if x.strip()), '')
        header = (ind(ln) == 2 and not ln.strip().startswith(('- ', 'The ', '(')) and (not prev or ind(prev) != 2))
        if cur and header:
            blocks.append(cur)
            cur = []
        cur.append(ln)
        after_blank = False
    if cur:
        blocks.append(cur)
    return blocks


def modified_blocks(notice):
    out = []
    for b in entries(notice):
        text = '\n'.join(b)
        if MOD.search(text) and not (NEG.search(text) and not re.search(r'\bmodified (by|copies)|are modified|is modified|modified source|modified copies|modified by', text, re.I)):
            out.append(b)
    return out


def main():
    pdir, out = sys.argv[1], sys.argv[2]
    tpn = os.path.join(out, 'THIRD-PARTY-NOTICES')
    text = open(tpn, encoding='utf-8').read()
    problems, sections, found = [], [], 0
    for jar in sorted(f for f in os.listdir(pdir) if f.endswith('.jar')):
        z = zipfile.ZipFile(os.path.join(pdir, jar))
        if 'META-INF/NOTICE' not in z.namelist():
            problems.append('%s: the jar has no META-INF/NOTICE' % jar)
            continue
        mf = z.read('META-INF/MANIFEST.MF').decode('utf-8', 'replace').replace('\r', '') if 'META-INF/MANIFEST.MF' in z.namelist() else ''
        pid = (re.search(r'^Modcron-Plugin-Id: (.*)$', mf, re.M) or [None, jar[:-4]])[1].strip()
        ver = (re.search(r'^Modcron-Plugin-Version: (.*)$', mf, re.M) or [None, '?'])[1].strip()
        blocks = modified_blocks(z.read('META-INF/NOTICE').decode('utf-8', 'replace'))
        if not blocks:
            continue
        sec = ['plugin %s %s (jar %s): its NOTICE names these modifications of third-party components, word for word:' % (pid, ver, jar), '']
        for b in blocks:
            body = '\n'.join(b)
            if not PLACE.search(body):
                problems.append('%s: a modification is named without a place for its source or diff: %s' % (jar, b[0].strip()[:100]))
            sec += ['    ' + l if l.strip() else '' for l in b]
            found += 1
        sections.append('\n'.join(sec).rstrip('\n') + '\n')
    if problems:
        open(os.path.join(out, 'FAILED'), 'a').write('\n'.join(problems) + '\n')
        for p in problems:
            print('modified-components: ' + p, file=sys.stderr)
        sys.exit(1)
    head = ['-' * 72, 'MODIFIED THIRD-PARTY COMPONENTS', '-' * 72,
            'Third-party components of this image that Modcron has modified, and where the modified source and the diff are. A component not',
            'named here is shipped exactly as its project published it. Each entry is copied from the NOTICE of the plugin that carries it.', '']
    body = '\n'.join(head) + ('\n'.join(sections) if sections else 'none in the plugins of this image\n')
    text = text.rstrip('\n') + '\n\n' + body
    open(tpn, 'w', encoding='utf-8').write(text)
    # check on the written file: every entry found is in it
    written = open(tpn, encoding='utf-8').read()
    miss = 0
    for jar in sorted(f for f in os.listdir(pdir) if f.endswith('.jar')):
        z = zipfile.ZipFile(os.path.join(pdir, jar))
        for b in modified_blocks(z.read('META-INF/NOTICE').decode('utf-8', 'replace')) if 'META-INF/NOTICE' in z.namelist() else []:
            if b[0].strip() not in written:
                miss += 1
                print('modified-components: entry missing in THIRD-PARTY-NOTICES: ' + b[0].strip()[:100], file=sys.stderr)
    if miss:
        sys.exit(1)
    print('modified-components: %d modification entr%s of third-party components named in THIRD-PARTY-NOTICES' % (found, 'y' if found == 1 else 'ies'))


main()
