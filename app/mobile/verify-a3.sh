#!/usr/bin/env bash
# From a prepared Linux-native mobile checkout with the A1 dependencies cached.
set -euo pipefail
cd "$(dirname "$0")"
export OMADSP_RUST_MODEL="${OMADSP_RUST_MODEL:-../../crates/omadsp-core/src/model.rs}"
test -r "$OMADSP_RUST_MODEL"
flutter pub get --offline --enforce-lockfile
flutter analyze --no-pub
mkdir -p build/a3
flutter test --no-pub --machine > build/a3/flutter.jsonl || {
    tail -30 build/a3/flutter.jsonl
    exit 1
}
if [[ ! -x android/gradlew ]]; then
    flutter build apk --no-pub --debug --target-platform android-arm64
fi
(cd android && ./gradlew --offline --no-watch-fs --max-workers=2 :app:testDebugUnitTest -Ptarget-platform=android-arm64)
python3 - <<'PY'
from pathlib import Path
from xml.etree import ElementTree
import json

build = Path('build')
checks = []
cases = {}
passed = False
for line in (build/'a3/flutter.jsonl').read_text().splitlines():
    if not line.strip():
        continue
    event = json.loads(line)
    if isinstance(event, list) and all(item.get('event') == 'test.startedProcess' for item in event):
        continue
    if event['type'] == 'testStart':
        test = event['test']
        cases[test['id']] = test['name']
    elif event['type'] == 'testDone' and not event.get('hidden'):
        if event.get('skipped') or event['result'] != 'success':
            raise SystemExit('Incomplete Flutter case')
        checks.append('Flutter | ' + cases[event['testID']])
    elif event['type'] == 'done':
        passed = event['success']
if not passed or len(checks) < 13:
    raise SystemExit('Missing Flutter results')
n = len(checks)
for name, minimum in [('CompatibilityTest',5),('SessionRackTest',10)]:
    reports = list((build/'app/test-results/testDebugUnitTest').glob('TEST-*.'+name+'.xml'))
    if len(reports) != 1:
        raise SystemExit('Missing or duplicate report for '+name)
    root = ElementTree.parse(reports[0]).getroot()
    tests = root.findall('testcase')
    if len(tests) < minimum or any(int(root.get(k)) for k in ['skipped','errors','failures']):
        raise SystemExit('Incomplete JVM results for '+name)
    checks.extend('JVM | '+case.get('name') for case in tests)
summary = f'PASS | {n} Flutter and {len(checks)-n} JVM cases'
report = [summary, 'Offline fixtures only. No player, hardware or energy measurements.', *checks]
(build/'a3/checks.txt').write_text('\n'.join(report)+'\n')
print(summary)
PY
