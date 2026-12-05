# Vendored licence texts and upstream files (used by ../notices.sh, no network needed at run time)
- spdx-texts/: SPDX licence-list-data texts (https://github.com/spdx/license-list-data, fetched 2026-12-04). MIT/BSD texts are SPDX templates: the copyright lines are in each component's own licence file under licenses/components/.
- upstream/graaljs-LICENSE, graaljs-3rd_party_licenses.txt, DToA.java: oracle/graaljs tag vm-25.0.1 (UPL; third-party list incl. Rhino DToA under MPL-2.0).
- upstream/graal-UPL-LICENSE.md: oracle/graal tag vm-25.0.1, truffle/LICENSE.md (same text in sdk/ and regex/).
- upstream/icu-LICENSE.txt: unicode-org/icu main LICENSE (the pom of org.graalvm.shadowed:icu4j points here).
- upstream/zstd-jni-LICENSE (luben/zstd-jni v1.5.7-9), zstd-LICENSE (facebook/zstd v1.5.7): the zstd-jni jar carries no licence file.
- upstream/xsum-NOTICE.txt: the notice from the header of XSum.java (graaljs vm-25.0.1).
Update when GraalVM, zstd-jni or ICU versions change (the script does not re-fetch).
