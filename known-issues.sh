#!/bin/sh
# Writes the "Known issues" section of README.md from known-issues.txt (the one source; before numbers build-edge.sh put the same list into the image); KNOWN_ISSUES_SRC=known-issues/<number>.txt for a numbered edge.
set -eu
cd "$(dirname "$0")"
python3 - <<'PY'
import textwrap
items=[l.rstrip('\n') for l in open(__import__('os').environ.get('KNOWN_ISSUES_SRC','known-issues.txt')) if l.strip() and not l.startswith('#') and not l.startswith('Known issues in this build')]
def fmt(x):
    # a line that starts with a space and a dash is a sub-item of the item before it: shown indented, not a numbered issue
    if x.startswith(' -') or x.startswith('\t-'): return textwrap.fill(x.strip()[1:].strip(),114,initial_indent='  - ',subsequent_indent='    ')+"\n"
    return textwrap.fill(x,118,initial_indent='- ',subsequent_indent='  ')+"\n"
sec="## Known issues in this pre-release\n\nWhat is known to be wrong in this `edge` (each build lists its own):\n\n"+"".join(fmt(x) for x in items)+"\n"
s=open('README.md').read(); i=s.index('## Known issues'); j=s.index('## Plugins included')
open('README.md','w').write(s[:i]+sec+s[j:])
PY
