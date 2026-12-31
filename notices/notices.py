#!/usr/bin/env python3
"""Generates THIRD-PARTY-NOTICES + licenses/ for the Modcron Docker image. Called by notices.sh.

Ground truth, in this order: the shipped jars (BOOT-INF/lib of the server jar; the original dependency jars of each
shaded plugin jar, checked against the shaded jar's contents), the Maven license metadata (pom <licenses>, parent
chain included) and, for the UI, license-checker output. Exit code 1 if any shipped component has no known licence
or if something in a shipped jar cannot be accounted for."""
import json, os, re, shutil, subprocess, sys, zipfile, hashlib
from collections import OrderedDict, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, 'data')
ROOT = os.path.abspath(os.environ['MODCRON_ROOT'])
OUT = os.path.abspath(os.environ['NOTICES_OUT'])
M2 = os.path.expanduser(os.environ.get('M2_REPO', '~/.m2/repository'))
SERVER_JAR = os.environ['SERVER_JAR']
# Plugin repos inside the image (PLUGIN_REPOS, comma-separated), each a part of its own.
PLUGINS = OrderedDict(
    ('plugin %s (%s)' % (r.replace('modcron-nodes-', '').replace('modcron-nodes', 'standard'), r), r)
    for r in os.environ.get('PLUGIN_REPOS', 'modcron-nodes,modcron-nodes-google,modcron-nodes-microsoft').split(','))
FIRST_PARTY_GROUPS = {'com.modcron'}
REPACKAGER_JARS = {'spring-boot-jarmode-tools': 'org.springframework.boot'}
# EPL-2.0 requires telling recipients where the source is: exact tag at the version shipped (tags checked to exist)
EPL_SOURCE = {('ch.qos.logback', 'logback-classic'): 'https://github.com/qos-ch/logback/tree/v_{v}',
              ('ch.qos.logback', 'logback-core'): 'https://github.com/qos-ch/logback/tree/v_{v}',
              ('jakarta.annotation', 'jakarta.annotation-api'): 'https://github.com/jakartaee/common-annotations-api/tree/{v}',
              ('org.eclipse.paho', 'org.eclipse.paho.client.mqttv3'): 'https://github.com/eclipse-paho/paho.mqtt.java/tree/v{v}'}
# artefacts whose pom has no licence but whose jar ships the licence text (LICENSE.txt): name, and a phrase that must be in that text
LICENCE_IN_JAR = {('com.pi4j', 'pi4j-plugin-ffm'): ('Apache License, Version 2.0', 'Apache License')}
PROPRIETARY = {('io.luumo', 'luumo-ledger-core'): 'Luumo Factory, proprietary'}

# ---- licence names (as written in poms / license-checker) -> SPDX -------------------------------------------------
NAME_TO_SPDX = [
    (r'^apache[- ]?(license|software license)?,? ?(version )?2(\.0)?$|^the apache (software )?license,? version 2\.0$|^apache-2\.0$|^apache license, version 2\.0$|^the apache software license, version 2\.0$', 'Apache-2.0'),
    (r'^mit( license)?$|^the mit license$', 'MIT'),
    (r'^bsd[- ]?2[- ]clause( license)?$|^bsd-2-clause$', 'BSD-2-Clause'),
    (r'^bsd[- ]?3[- ]clause( license)?$|^bsd-3-clause$|^new bsd license$', 'BSD-3-Clause'),
    (r'^isc( license)?$', 'ISC'),
    (r'^(epl|eclipse public license)[ -]*(v|version )?-? ?2(\.0)?$|^eclipse public license - version 2\.0$|^epl-2\.0$', 'EPL-2.0'),
    (r'^lgpl-2\.1-only$', 'LGPL-2.1-only'),
    (r'^gpl2 w/ cpe$|^gpl-2\.0-with-classpath-exception$', 'GPL-2.0-only WITH Classpath-exception-2.0'),
    (r'^universal permissive license,? version 1\.0$|^upl-1\.0$|^upl$', 'UPL-1.0'),
    (r'^unicode/icu license$', 'Unicode-3.0'),
    (r'^mpl-2\.0$|^mozilla public license,? version 2\.0$', 'MPL-2.0'),
]
# Multiple <license> entries in a pom are alternatives (Maven docs) unless listed here as cumulative.
CUMULATIVE = {('org.graalvm.js', 'js-language'), ('org.graalvm.js', 'js'), ('org.graalvm.js', 'js-community'),
              ('org.graalvm.polyglot', 'js-community')}
# Which alternative we rely on when a component offers a choice (per SPDX id in the alternatives).
ELECT_ORDER = ['Apache-2.0', 'MIT', 'BSD-3-Clause', 'BSD-2-Clause', 'ISC', 'UPL-1.0', 'EPL-2.0', 'MPL-2.0',
               'Unicode-3.0', 'LGPL-2.1-only', 'GPL-2.0-only WITH Classpath-exception-2.0']
COPYLEFT = {'EPL-2.0': 'weak copyleft (file/module level)', 'MPL-2.0': 'weak copyleft (file level)',
            'LGPL-2.1-only': 'weak copyleft (library)', 'GPL-2.0-only WITH Classpath-exception-2.0': 'GPL with Classpath Exception',
            'GPL-2.0-only': 'strong copyleft', 'GPL-3.0-only': 'strong copyleft', 'AGPL-3.0-only': 'network copyleft',
            'LGPL-3.0-only': 'weak copyleft (library)', 'CDDL-1.0': 'weak copyleft', 'CDDL-1.1': 'weak copyleft'}
TEXT_FILE = {  # SPDX id -> file(s) in data/spdx-texts, written to licenses/<id>.txt
    'Apache-2.0': ['Apache-2.0.txt'], 'MIT': ['MIT.txt'], 'BSD-2-Clause': ['BSD-2-Clause.txt'],
    'BSD-3-Clause': ['BSD-3-Clause.txt'], 'ISC': ['ISC.txt'], 'EPL-2.0': ['EPL-2.0.txt'], 'MPL-2.0': ['MPL-2.0.txt'],
    'UPL-1.0': ['UPL-1.0.txt'], 'GPL-2.0-only': ['GPL-2.0-only.txt'], 'LGPL-2.1-only': ['LGPL-2.1-only.txt'],
    'Unicode-3.0': ['Unicode-3.0.txt'],
    'GPL-2.0-only WITH Classpath-exception-2.0': ['GPL-2.0-only.txt', 'Classpath-exception-2.0.txt'],
}
LIC_FILE_RE = re.compile(r'^(META-INF/)?(licen[sc]e|notice|copying)[^/]*$|^about\.html$|^META-INF/(licen[sc]es?|notice)/[^/]+$', re.I)

problems = []      # fatal: no known licence, unaccounted code
warnings = []      # not fatal: things to know
parts = OrderedDict()   # part -> list of components


def sh(cmd, cwd=None, check=True):
    r = subprocess.run(cmd, cwd=cwd, shell=isinstance(cmd, str), capture_output=True, text=True)
    if check and r.returncode:
        sys.exit('command failed: %s\n%s%s' % (cmd, r.stdout[-2000:], r.stderr[-2000:]))
    return r.stdout


def spdx_of(name):
    n = re.sub(r'<!--.*?-->', '', name or '', flags=re.S)
    n = re.sub(r'\s+', ' ', n).strip().lower()
    for rx, sp in NAME_TO_SPDX:
        if re.search(rx, n):
            return sp
    return None


# ---- Maven poms --------------------------------------------------------------------------------------------------
def pom_path(g, a, v):
    return '%s/%s/%s/%s/%s-%s.pom' % (M2, g.replace('.', '/'), a, v, a, v)


def pom_info(g, a, v, depth=0):
    """licenses (own, else inherited), url, scm url, organization, walking the parent chain."""
    f = pom_path(g, a, v)
    if not os.path.exists(f):
        return None
    t = open(f, encoding='utf-8').read()
    par = re.search(r'<parent>\s*<groupId>(.*?)</groupId>\s*<artifactId>(.*?)</artifactId>\s*<version>(.*?)</version>', t, re.S)
    body = re.sub(r'<parent>.*?</parent>', '', t, flags=re.S)
    body = re.sub(r'<(dependencies|build|profiles|dependencyManagement|reporting|pluginRepositories|repositories|modules)>.*?</\1>', '', body, flags=re.S)
    lic = [re.sub(r'\s+', ' ', re.sub(r'<(url|distribution|comments)>.*?</\1>', '', m, flags=re.S)).strip()
           for m in re.findall(r'<license>(.*?)</license>', body, re.S)]
    lic = [re.sub(r'</?name>', '', re.sub(r'<!--.*?-->', '', x, flags=re.S)).strip() for x in lic]
    def tag(rx):
        m = re.search(rx, body, re.S)
        return m.group(1).strip() if m else None
    scm = tag(r'<scm>.*?<url>(.*?)</url>')
    url = tag(r'</(?:parent|modelVersion)>.*?<url>(.*?)</url>') if False else tag(r'(?:</description>|</name>|</version>)\s*<url>(.*?)</url>')
    org = tag(r'<organization>\s*<name>(.*?)</name>')
    if scm:
        scm = re.sub(r'^scm:git:', '', scm); scm = re.sub(r'^git@github\.com:', 'https://github.com/', scm)
        scm = re.sub(r'^git://', 'https://', scm); scm = re.sub(r'\.git$', '', scm)
    info = dict(licenses=lic, url=url, scm=scm, org=org)
    if par and depth < 8:
        pi = pom_info(*par.groups(), depth + 1)
        if pi:
            for k in ('licenses',):
                if not info[k]:
                    info[k] = pi[k]
            for k in ('url', 'scm', 'org'):
                if not info[k]:
                    info[k] = pi[k]
    return info


def jar_for(g, a, v):
    return '%s/%s/%s/%s/%s-%s.jar' % (M2, g.replace('.', '/'), a, v, a, v)


def dependency_list(repo_dir):
    """runtime-scope Maven dependencies of a module: [(g, a, type, v, scope)] via mvn on the command line."""
    outf = os.path.join(OUT, '.work', 'deps-%s.txt' % os.path.basename(repo_dir))
    os.makedirs(os.path.dirname(outf), exist_ok=True)
    if os.path.exists(outf):
        os.remove(outf)
    sh(['mvn', '-B', '-q', '-o', 'dependency:list', '-DincludeScope=runtime', '-DoutputFile=' + outf, '-Dsort=true'], cwd=repo_dir, check=False)
    if not os.path.exists(outf):  # offline failed (artifact missing locally): retry online
        sh(['mvn', '-B', '-q', 'dependency:list', '-DincludeScope=runtime', '-DoutputFile=' + outf, '-Dsort=true'], cwd=repo_dir)
    res = []
    for l in open(outf):
        m = re.match(r'\s+([^:\s]+):([^:\s]+):([^:\s]+):([^:\s]+):(\w+)', l)
        if m:
            res.append(m.groups())
    return res


def resolve_licence(g, a, v, comp):
    """fills comp['raw'], comp['spdx'] (expression), comp['elected'] (list of SPDX ids that apply), url, org."""
    if (g, a) in PROPRIETARY:
        comp.update(raw=[PROPRIETARY[(g, a)]], spdx='LicenseRef-Luumo-Proprietary', elected=['LicenseRef-Luumo-Proprietary'],
                    note='Luumo Factory library, proprietary; no licence text is shipped here (as briefed)')
        return
    pi = pom_info(g, a, v)
    if pi is None:
        problems.append('%s:%s:%s: pom not found in %s, licence unknown' % (g, a, v, M2))
        comp.update(raw=[], spdx=None, elected=[])
        return
    comp['url'] = pi['scm'] or pi['url']
    if not pi['licenses'] and (g, a) in LICENCE_IN_JAR:
        # the pom names no licence, but the jar itself ships its licence text: take it from there (checked below, never assumed)
        want = LICENCE_IN_JAR[(g, a)]
        try:
            import zipfile
            with zipfile.ZipFile(jar_for(g, a, v)) as z:
                txt = z.read('LICENSE.txt').decode('utf-8', 'replace')
            if want[1] in txt:
                pi['licenses'] = [want[0]]
        except Exception:
            pass
    comp['org'] = pi['org']
    comp['raw'] = pi['licenses']
    ids = []
    for n in pi['licenses']:
        sp = spdx_of(n)
        if not sp:
            problems.append('%s:%s:%s: licence "%s" is not a known licence name' % (g, a, v, n))
        ids.append(sp)
    if not pi['licenses']:
        problems.append('%s:%s:%s: no licence in pom (nor in its parents)' % (g, a, v))
    if None in ids or not ids:
        comp.update(spdx=None, elected=[])
        return
    ids = list(OrderedDict.fromkeys(ids))
    if len(ids) == 1:
        comp.update(spdx=ids[0], elected=ids)
    elif (g, a) in CUMULATIVE:
        comp.update(spdx=' AND '.join(ids), elected=ids)
    else:
        el = sorted(ids, key=lambda x: ELECT_ORDER.index(x) if x in ELECT_ORDER else 99)[0]
        comp.update(spdx=' OR '.join(ids), elected=[el], dual=True,
                    alts=ids, note='dual-licensed (%s): used under %s; the texts of both licences are included' % (' OR '.join(ids), el))


def jar_license_files(jarfile, dest_sub, comp):
    """copy the component's own LICENSE*/NOTICE* from a jar to licenses/components/<dest_sub>/; record names."""
    files = []
    if not jarfile or not os.path.exists(jarfile):
        return files
    with zipfile.ZipFile(jarfile) as z:
        for n in z.namelist():
            if n.endswith('/') or not LIC_FILE_RE.match(n):
                continue
            data = z.read(n)
            tgt = os.path.join(OUT, 'licenses', 'components', dest_sub, n.replace('/', '__'))
            os.makedirs(os.path.dirname(tgt), exist_ok=True)
            open(tgt, 'wb').write(data)
            files.append(os.path.relpath(tgt, os.path.join(OUT, 'licenses')))
    return files


def add(part, comp):
    parts.setdefault(part, []).append(comp)


def data_file(*p):
    f = os.path.join(DATA, *p)
    if not os.path.exists(f):
        sys.exit('missing vendored file %s' % f)
    return f


def copy_data(src, dest_sub, name=None):
    tgt = os.path.join(OUT, 'licenses', 'components', dest_sub, name or os.path.basename(src))
    os.makedirs(os.path.dirname(tgt), exist_ok=True)
    shutil.copy(src, tgt)
    return os.path.relpath(tgt, os.path.join(OUT, 'licenses'))


def safe(s):
    return re.sub(r'[^A-Za-z0-9._+-]', '_', s)


# ---- server ------------------------------------------------------------------------------------------------------
def do_server():
    part = 'server (modcron-core: modcron-server Spring Boot jar)'
    repo = os.path.join(ROOT, 'modcron-core', 'modcron-server')
    deps = {'%s-%s.jar' % (a, v): (g, a, v) for g, a, t, v, s in dependency_list(repo) if t == 'jar'}
    zf = zipfile.ZipFile(SERVER_JAR)
    libs = sorted(n for n in zf.namelist() if n.startswith('BOOT-INF/lib/') and n.endswith('.jar'))
    tmp = os.path.join(OUT, '.work', 'serverlibs')
    os.makedirs(tmp, exist_ok=True)
    for n in libs:
        fn = os.path.basename(n)
        path = os.path.join(tmp, fn)
        open(path, 'wb').write(zf.read(n))
        # GAV: from the jar's own pom.properties if it has one, else from the Maven dependency list
        gav = None
        with zipfile.ZipFile(path) as jz:
            for e in jz.namelist():
                if e.startswith('META-INF/maven/') and e.endswith('/pom.properties'):
                    p = dict(l.split('=', 1) for l in jz.read(e).decode().splitlines() if '=' in l and not l.startswith('#'))
                    gav = (p['groupId'], p['artifactId'], p['version'])
        if fn in deps:
            if gav and gav != deps[fn]:
                problems.append('%s: pom.properties says %s but Maven resolves %s' % (fn, gav, deps[fn]))
            gav = deps[fn]
        if not gav:   # jars added by the spring-boot-maven-plugin repackaging are not declared dependencies
            m = re.match(r'(.+?)-(\d[^/]*)\.jar$', fn)
            if m and m.group(1) in REPACKAGER_JARS:
                gav = (REPACKAGER_JARS[m.group(1)], m.group(1), m.group(2))
                if not os.path.exists(pom_path(*gav)):   # fetch its pom from Maven Central into the local repository
                    pp = pom_path(*gav); os.makedirs(os.path.dirname(pp), exist_ok=True)
                    sh(['curl', '-sfL', '-o', pp, 'https://repo.maven.apache.org/maven2/%s/%s/%s/%s-%s.pom' % (gav[0].replace('.', '/'), gav[1], gav[2], gav[1], gav[2])])
                warnings.append('%s: not a declared dependency (added by the Spring Boot repackaging); identified as %s:%s:%s' % ((fn,) + gav))
        if not gav:
            problems.append('%s: shipped jar not in the Maven runtime dependency list and has no pom.properties; unknown component' % fn)
            continue
        g, a, v = gav
        if g in FIRST_PARTY_GROUPS:
            continue
        comp = dict(name='%s:%s' % (g, a), version=v, where='server (BOOT-INF/lib/%s)' % fn, g=g, a=a)
        resolve_licence(g, a, v, comp)
        if (g, a) in EPL_SOURCE:
            comp['url'] = EPL_SOURCE[(g, a)].format(v=v)
            comp['note'] = (comp.get('note', '') + '; ' if comp.get('note') else '') + 'EPL-2.0: source code of this exact version: ' + comp['url']
        comp['files'] = jar_license_files(path, 'server/%s-%s' % (safe(a), v), comp)
        if not comp.get('url'):
            comp['url'] = 'https://central.sonatype.com/artifact/%s/%s/%s' % (g, a, v)
        add(part, comp)
        if (g, a) == ('com.github.luben', 'zstd-jni'):
            # the jar bundles native libzstd builds for many platforms; none of the licence files is in the jar
            comp['files'] = [copy_data(data_file('upstream', 'zstd-jni-LICENSE'), 'server/zstd-jni-%s' % v)]
            c2 = dict(alts=['BSD-3-Clause', 'GPL-2.0-only'], name='facebook/zstd (native libzstd inside zstd-jni)', version='1.5.7', where='server (native libs inside %s)' % fn,
                      raw=['BSD-3-Clause OR GPL-2.0-only (upstream dual licence)'], spdx='BSD-3-Clause OR GPL-2.0-only', elected=['BSD-3-Clause'], dual=True,
                      note='upstream zstd is BSD-3-Clause OR GPL-2.0: used under BSD-3-Clause (text in this component\'s files and licenses/BSD-3-Clause.txt); the GPL-2.0 text is included too. zstd version assumed from zstd-jni 1.5.7-9 (zstd 1.5.7)',
                      url='https://github.com/facebook/zstd/tree/v1.5.7', files=[copy_data(data_file('upstream', 'zstd-LICENSE'), 'server/zstd-1.5.7')])
            add(part, c2)
    # code in the server jar that is not in BOOT-INF/lib and not Modcron's own: the Spring Boot loader
    names = zf.namelist()
    sb = next((c for c in parts[part] if c['name'] == 'org.springframework.boot:spring-boot'), None)
    if any(n.startswith('org/springframework/boot/loader/') for n in names):
        if not sb:
            problems.append('server jar contains the Spring Boot loader but spring-boot is not among its libs')
        else:
            c = dict(sb); c['name'] = 'org.springframework.boot:spring-boot-loader'
            c['where'] = 'server (org/springframework/boot/loader/ at the root of the jar)'
            add(part, c)
    other = sorted({'/'.join(n.split('/')[:3]) for n in names if not n.endswith('/')
                    and not n.startswith(('BOOT-INF/', 'META-INF/', 'org/springframework/boot/loader/'))})
    if other:
        problems.append('server jar: unaccounted entries outside BOOT-INF/META-INF/loader: %s' % other[:10])
    classes = sorted({'/'.join(n.split('/')[:4]) for n in names if n.startswith('BOOT-INF/classes/') and n.endswith('.class')})
    odd = [c for c in classes if not c.startswith('BOOT-INF/classes/com/modcron')]
    if odd:
        problems.append('server jar: BOOT-INF/classes holds code that is not com.modcron: %s' % odd[:10])


# ---- plugins (shaded jars) ---------------------------------------------------------------------------------------
def do_plugin(part, repo_name):
    repo = os.path.join(ROOT, repo_name)
    tdir = os.path.join(repo, 'target')
    cands = [f for f in os.listdir(tdir) if re.match(r'modcron-nodes.*\.jar$', f) and not f.startswith('original-')
             and not f.endswith(('-sources.jar', '-javadoc.jar', '-tests.jar'))]
    if len(cands) != 1:
        sys.exit('%s: expected exactly one plugin jar in %s, found %s' % (part, tdir, cands))
    jar = os.path.join(tdir, cands[0])
    zf = zipfile.ZipFile(jar)
    shipped = set(n for n in zf.namelist() if not n.endswith('/'))
    covered = set()
    # Shade relocations (<pattern> -> <shadedPattern> in the plugin's pom): a library moved under the plugin's own package is
    # in the jar at its new path, so its entries are looked up there.
    relocs = []
    try:
        pom = open(os.path.join(repo, 'pom.xml'), encoding='utf-8').read()
        for pat, shaded in re.findall(r'<relocation>\s*<pattern>([^<]+)</pattern>\s*<shadedPattern>([^<]+)</shadedPattern>', pom):
            relocs.append((pat.strip().replace('.', '/') + '/', shaded.strip().replace('.', '/') + '/'))
    except OSError:
        pass
    def relocated(n):
        for p, q in relocs:
            if n.startswith(p):
                return q + n[len(p):]
        return n
    dsub = {'modcron-nodes': 'standard'}.get(repo_name, repo_name.replace('modcron-nodes-', ''))
    for g, a, t, v, scope in dependency_list(repo):
        if g in FIRST_PARTY_GROUPS:
            continue
        if t == 'pom':   # aggregator pom (e.g. js-community): no code of its own
            continue
        jf = jar_for(g, a, v)
        if not os.path.exists(jf):
            problems.append('%s: %s:%s:%s jar not in %s' % (part, g, a, v, M2))
            continue
        with zipfile.ZipFile(jf) as jz:
            ents = [relocated(n) for n in jz.namelist() if not n.endswith('/') and not n.startswith('META-INF/')]
            missing = [n for n in ents if n not in shipped]
            if ents and len(missing) > 0.5 * len(ents):
                problems.append('%s: %s:%s is a runtime dependency but is not in the shaded plugin jar (%d of %d entries missing); check scope/shading' % (part, g, a, len(missing), len(ents)))
                continue
            covered.update(ents)
        comp = dict(name='%s:%s' % (g, a), version=v, where='%s (shaded into %s)' % (part.split(' (')[0], cands[0]), g=g, a=a)
        resolve_licence(g, a, v, comp)
        if (g, a) == ('org.eclipse.paho', 'org.eclipse.paho.client.mqttv3'):
            comp['url'] = EPL_SOURCE[(g, a)].format(v=v)
            comp['note'] = 'used under EPL-2.0 (pom; the jar\'s about.html also offers EDL-1.0 = BSD-3-Clause). EPL-2.0: source code of this exact version: ' + comp['url']
        comp['files'] = jar_license_files(jf, '%s/%s-%s' % (dsub, safe(a), v), comp)
        if not comp.get('url'):
            comp['url'] = 'https://central.sonatype.com/artifact/%s/%s/%s' % (g, a, v)
        add(part, comp)
    parts.setdefault(part, [])
    rest = sorted(n for n in shipped if n not in covered and not n.startswith(('META-INF/', 'com/modcron/')) and n not in ('about.html',))
    rest = [n for n in rest if not LIC_FILE_RE.match(n)]
    # The plugin's PATCHED copy of Paho: an inner class (Outer$Inner.class) of a patched Paho source file is the plugin's own code in that copy, not a
    # foreign library. Only when the outer file's source stands in this repo's src/main/java AND the patch folder third-party/paho-patched/README.md names it.
    def patched_paho_inner(n):
        if not (n.startswith('org/eclipse/paho/client/mqttv3/') and n.endswith('.class') and '$' in n):
            return False
        outer = n.split('$')[0] + '.java'
        if not os.path.isfile(os.path.join(repo, 'src', 'main', 'java', outer)):
            return False
        try:
            readme = open(os.path.join(repo, 'third-party', 'paho-patched', 'README.md'), encoding='utf-8').read()
        except OSError:
            return False
        return os.path.basename(outer) in readme
    rest = [n for n in rest if not patched_paho_inner(n)]
    if rest:
        problems.append('%s: %d class/resource files in the shaded jar come from no listed dependency, e.g. %s' % (part, len(rest), rest[:5]))
    # specific third-party code inside the GraalVM JS engine that its poms do not declare
    if any(n == 'com/oracle/truffle/js/runtime/external/DToA.class' for n in shipped):
        add(part, dict(name='DToA (David M. Gay / Rhino 1.7.9, inside org.graalvm.js:js-language)', version='from Rhino 1.7.9',
                       where='%s (com/oracle/truffle/js/runtime/external/DToA.class)' % part.split(' (')[0],
                       raw=['MPL-2.0 (per graaljs 3rd_party_licenses.txt) + Lucent/David M. Gay notice'], spdx='MPL-2.0', elected=['MPL-2.0'],
                       note='MPL-2.0 is file-level copyleft: DToA.java is unmodified here; its source: '
                            'https://github.com/oracle/graaljs/blob/vm-25.0.1/graal-js/src/com.oracle.truffle.js/src/com/oracle/truffle/js/runtime/external/DToA.java '
                            '(copy in licenses/components/standard/graaljs-DToA/)',
                       url='https://github.com/oracle/graaljs/blob/vm-25.0.1/graal-js/src/com.oracle.truffle.js/src/com/oracle/truffle/js/runtime/external/DToA.java',
                       files=[copy_data(data_file('upstream', 'DToA.java'), 'standard/graaljs-DToA'),
                              copy_data(data_file('upstream', 'graaljs-3rd_party_licenses.txt'), 'standard/graaljs-DToA')],
                       copyleft_note=True))
    if any(n == 'com/oracle/truffle/js/runtime/external/XSum.class' for n in shipped):
        add(part, dict(name='xsum (Radford M. Neal, inside org.graalvm.js:js-language)', version='2024 version', where='%s (com/oracle/truffle/js/runtime/external/XSum.class)' % part.split(' (')[0],
                       raw=['MIT-style notice in the source header (Radford M. Neal); Oracle wrapper under UPL-1.0'], spdx='MIT', elected=['MIT'],
                       url='https://gitlab.com/radfordneal/xsum', files=[copy_data(data_file('upstream', 'xsum-NOTICE.txt'), 'standard/graaljs-xsum')]))
    if any(n.startswith('com/oracle/truffle/js/runtime/doubleconv/') for n in shipped):
        add(part, dict(name='double-conversion 3.3.0 (Google/V8 authors, ported in js-language)', version='3.3.0', where='%s (com/oracle/truffle/js/runtime/doubleconv/)' % part.split(' (')[0],
                       raw=['BSD-3-Clause (per graaljs 3rd_party_licenses.txt)'], spdx='BSD-3-Clause', elected=['BSD-3-Clause'],
                       url='https://github.com/google/double-conversion', files=[copy_data(data_file('upstream', 'graaljs-3rd_party_licenses.txt'), 'standard/graaljs-double-conversion')]))
    # GraalVM component files: licence texts with Oracle's copyright, and the ICU licence (also covers its data)
    for c in parts[part]:
        gg = c.get('g', '')   # pin GraalVM source links to the release tag (vm-<version>)
        if gg == 'org.graalvm.js':
            c['url'] = 'https://github.com/oracle/graaljs/tree/vm-%s' % c['version']
        elif gg.startswith('org.graalvm.'):
            sub = {'org.graalvm.sdk': 'sdk', 'org.graalvm.polyglot': 'sdk', 'org.graalvm.regex': 'regex'}.get(gg, 'truffle')
            c['url'] = 'https://github.com/oracle/graal/tree/vm-%s/%s' % (c['version'], sub)
        if c.get('g', '').startswith('org.graalvm.') and 'UPL-1.0' in c.get('elected', []):
            c['files'] = c.get('files', []) + [copy_data(data_file('upstream', 'graaljs-LICENSE' if c['g'] == 'org.graalvm.js' else 'graal-UPL-LICENSE.md'), '%s/graalvm-upl' % dsub, 'LICENSE-%s' % safe(c['a'])) ]
        if c.get('a') == 'icu4j' and c.get('g') == 'org.graalvm.shadowed':
            c['files'] = c.get('files', []) + [copy_data(data_file('upstream', 'icu-LICENSE.txt'), '%s/icu4j' % dsub)]
            c['note'] = 'ICU4J shaded by GraalVM (ICU version not stated in the jar); licence file is ICU\'s own LICENSE (Unicode licence + the notices for its data)'
        if c.get('a') == 'xz' and c.get('g') == 'org.graalvm.shadowed':
            c['note'] = 'org.tukaani.xz (XZ for Java) shaded by GraalVM; the pom declares UPL-1.0; XZ for Java itself is public domain upstream'


# ---- UI ---------------------------------------------------------------------------------------------------------
def do_ui():
    part = 'UI (modcron-ui: production npm packages in the Vite bundle)'
    repo = os.path.join(ROOT, 'modcron-ui')
    if not os.path.isdir(os.path.join(repo, 'node_modules')):
        sh(['npm', 'ci', '--no-audit', '--no-fund'], cwd=repo)
    if not os.path.isdir(os.path.join(repo, 'dist')):
        warnings.append('modcron-ui/dist does not exist: the list is the production npm closure, not checked against a bundle')
    out = subprocess.run(['npx', '--yes', 'license-checker-rseidelsohn', '--production', '--json', '--excludePrivatePackages'],
                         cwd=repo, capture_output=True, text=True)
    if out.returncode:
        sys.exit('license-checker failed: %s' % out.stderr[-1500:])
    data = json.loads(out.stdout)
    parts.setdefault(part, [])
    for key, v in sorted(data.items()):
        name, ver = key.rsplit('@', 1)
        lic = v.get('licenses')
        lics = lic if isinstance(lic, list) else [lic]
        norm = []
        for l in lics:
            l = (l or '').replace('*', '').strip('() ')
            parts_ = re.split(r'\s+(?:OR|AND)\s+', l)
            for p in parts_:
                sp = spdx_of(p) or (p if p in ('MIT', 'ISC', 'Apache-2.0', 'BSD-3-Clause', 'BSD-2-Clause') else None)
                norm.append(sp)
                if not sp:
                    problems.append('UI %s: licence "%s" unknown' % (key, l))
        if not any(norm) and not lics:
            problems.append('UI %s: no licence' % key)
        ids = [x for x in OrderedDict.fromkeys(norm) if x]
        comp = dict(name=name, version=ver, where='UI (npm, production)', raw=lics, spdx=' OR '.join(ids) if ids else None,
                    elected=ids[:1] if len(ids) > 1 else ids, url=(v.get('repository') or 'https://www.npmjs.com/package/' + name).replace('git+', ''),
                    files=[])
        lf = v.get('licenseFile')
        if lf and os.path.isfile(lf) and re.search(r'licen[sc]e|copying', os.path.basename(lf), re.I):
            tgt = os.path.join(OUT, 'licenses', 'components', 'ui', '%s-%s' % (safe(name), ver), os.path.basename(lf))
            os.makedirs(os.path.dirname(tgt), exist_ok=True); shutil.copy(lf, tgt)
            comp['files'].append(os.path.relpath(tgt, os.path.join(OUT, 'licenses')))
        pkgdir = v.get('path')
        if pkgdir and os.path.isdir(pkgdir):
            for f in os.listdir(pkgdir):
                if re.match(r'(notice|copying)', f, re.I) and os.path.isfile(os.path.join(pkgdir, f)):
                    tgt = os.path.join(OUT, 'licenses', 'components', 'ui', '%s-%s' % (safe(name), ver), f)
                    os.makedirs(os.path.dirname(tgt), exist_ok=True); shutil.copy(os.path.join(pkgdir, f), tgt)
                    comp['files'].append(os.path.relpath(tgt, os.path.join(OUT, 'licenses')))
        if not comp['files']:
            warnings.append('UI %s@%s: licence %s, but the package ships no licence file (text from SPDX template; copyright holder not stated: %s)' % (name, ver, comp['spdx'], v.get('publisher')))
            comp['pub'] = v.get('publisher')
        add(part, comp)


# ---- output -----------------------------------------------------------------------------------------------------
def write_out():
    lic_used = OrderedDict()
    for part, comps in parts.items():
        for c in comps:
            for sp in c.get('elected', []) + c.get('alts', []):
                lic_used.setdefault(sp, []).append(c['name'])
    os.makedirs(os.path.join(OUT, 'licenses'), exist_ok=True)
    for sp in lic_used:
        if sp == 'LicenseRef-Luumo-Proprietary':
            continue
        files = TEXT_FILE.get(sp)
        if not files:
            problems.append('no licence text on file for %s' % sp)
            continue
        body = []
        for f in files:
            body.append(open(data_file('spdx-texts', f), encoding='utf-8').read().rstrip() + '\n')
        open(os.path.join(OUT, 'licenses', sp.replace(' ', '_') + '.txt'), 'w').write(('\n\n' + '=' * 78 + '\n\n').join(body))
    L = []
    w = L.append
    w('THIRD-PARTY NOTICES for Modcron (Docker image ghcr.io/modcron/modcron)')
    w('=' * 72)
    w('Generated by notices.sh from the dependency lists and shipped jars; do not edit by hand.')
    w('Modcron\'s own components (com.modcron:*) are not listed. The Temurin JRE base image carries its own legal files.')
    w('Full licence texts: licenses/<SPDX id>.txt. Each component\'s own LICENSE/NOTICE files: licenses/components/.')
    w('Where a component offers a choice of licences, the licence we rely on is shown as "used under".')
    w('')
    w('SUMMARY')
    for part, comps in parts.items():
        w('  %-70s %3d components' % (part, len(comps)))
    w('')
    flagged = [(p, c) for p, cs in parts.items() for c in cs if any(sp in COPYLEFT for sp in re.split(r' AND | OR ', c.get('spdx') or ''))]
    if flagged:
        w('COPYLEFT / RESTRICTED-LICENCE COMPONENTS (flagged)')
        for p, c in flagged:
            kinds = ', '.join(sorted({COPYLEFT[sp] for sp in re.split(r' AND | OR ', c['spdx']) if sp in COPYLEFT}))
            relied = any(sp in COPYLEFT for sp in c['elected'])
            w('  * %s %s [%s] : %s ; used under: %s ; %s%s' % (c['name'], c['version'], p.split(' (')[0], c['spdx'], ' + '.join(c['elected']), kinds,
                                                           '' if relied else ' (offered as an option, not relied on)'))
        w('')
    for part, comps in parts.items():
        w('-' * 72)
        w('%s: %d components' % (part.upper(), len(comps)))
        w('-' * 72)
        for c in sorted(comps, key=lambda c: c['name'].lower()):
            w('%s %s' % (c['name'], c['version']))
            w('    licence : %s%s' % (c.get('spdx') or 'UNKNOWN', '' if len(c.get('elected', [])) < 1 or c.get('spdx') == (c['elected'][0] if len(c['elected']) == 1 else None) else '   (used under: %s)' % ' + '.join(c['elected'])))
            w('    where   : %s' % c['where'])
            w('    source  : %s' % c.get('url', 'n/a'))
            if c.get('org'):
                w('    by      : %s' % c['org'])
            if c.get('pub'):
                w('    by      : %s (package publisher)' % c['pub'])
            if c.get('note'):
                w('    note    : %s' % c['note'])
            if c.get('files'):
                w('    files   : %s' % ', '.join('licenses/' + f for f in c['files']))
            w('')
    open(os.path.join(OUT, 'THIRD-PARTY-NOTICES'), 'w').write('\n'.join(L))
    json.dump(dict(parts={p: [{k: v for k, v in c.items() if k in ('name', 'version', 'spdx', 'elected', 'where', 'url', 'files', 'note')} for c in cs] for p, cs in parts.items()},
                   warnings=warnings, problems=problems), open(os.path.join(OUT, 'notices.json'), 'w'), indent=1)


def main():
    if os.path.exists(OUT):
        for x in ('THIRD-PARTY-NOTICES', 'notices.json', 'licenses', 'FAILED'):
            p = os.path.join(OUT, x)
            shutil.rmtree(p) if os.path.isdir(p) else (os.remove(p) if os.path.exists(p) else None)
    os.makedirs(OUT, exist_ok=True)
    do_server()
    for part, repo in PLUGINS.items():
        do_plugin(part, repo)
    do_ui()
    write_out()
    shutil.rmtree(os.path.join(OUT, '.work'), ignore_errors=True)
    for p, cs in parts.items():
        print('%-72s %3d' % (p, len(cs)))
    for wmsg in warnings:
        print('warning:', wmsg)
    if problems:
        open(os.path.join(OUT, 'FAILED'), 'w').write('\n'.join(problems) + '\n')
        print('\nFAILED: %d problem(s):' % len(problems), file=sys.stderr)
        for p in problems:
            print('  - ' + p, file=sys.stderr)
        sys.exit(1)
    print('OK: every shipped component has a known licence')


main()
