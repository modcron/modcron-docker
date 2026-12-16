# Known issues, per Modcron version

`<number>.txt` (such as `0.3.200.txt`) lists what is known to be wrong in that build; the page
`https://modcron.com/known-issues/<number>` is made from it. The file is written after the build,
from what the tests found, and may be edited later: the image carries only the address, never the list.
Same format as `../known-issues.txt` (one issue a line; ` - ` sub-items). An empty file with a `#` comment says "none known".
`promote.sh edge <number>` refuses a number that has no file here (committed).
