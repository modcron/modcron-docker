#!/bin/sh
# Writes the "Known issues" section of README.md from known-issues.txt (the one source; build-edge.sh puts the same list into the image).
set -eu
cd "$(dirname "$0")"
python3 - <<'PY'
import textwrap
items=[l.rstrip('\n') for l in open('known-issues.txt') if l.strip() and not l.startswith('#') and not l.startswith('Known issues in this build')]
sec="## Known issues in this pre-release\n\nWhat is known to be wrong in this `edge` (each build lists its own):\n\n"+"".join(textwrap.fill(x,118,initial_indent='- ',subsequent_indent='  ')+"\n" for x in items)+"\n"
s=open('README.md').read(); i=s.index('## Known issues'); j=s.index('## Plugins included')
open('README.md','w').write(s[:i]+sec+s[j:])
PY
