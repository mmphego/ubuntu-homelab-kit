#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} != --isolated ]]; then
    exec python3 - <<'ISOLATE'
from pathlib import Path
import shutil
import subprocess
import tempfile
with tempfile.TemporaryDirectory() as work:
    for path in [*Path('.').glob('*.yaml'), 'lab', '.env.example', 'index.html', 'test.sh']:
        shutil.copy(path, work)
    subprocess.run(['bash', 'test.sh', '--isolated'], cwd=work, check=True)
ISOLATE
fi
./lab init
test "$(stat -c %a .env)" = 600
if ./lab init 2>/dev/null; then exit 1; fi
./lab validate
sed -i 's|^ROOT_DEVICE=.*|ROOT_DEVICE=/dev/disk/by-id/example|' .env
./lab validate
python3 - <<'PY'
import json
import subprocess
import runpy
from pathlib import Path

module = runpy.run_path('lab')
for stack, count in [('core', 2), ('media', 7), ('photos', 4)]:
    args = ['docker', 'compose', '-p', 'test', '-f', stack + '.yaml']
    if stack != 'core':
        args += ['-f', stack + '.io.yaml']
    config = json.loads(subprocess.check_output(args + ['config', '--format', 'json']))
    services = config['services']
    assert len(services) == count
    for name, svc in services.items():
        assert all(p['host_ip'] == '127.0.0.1' for p in svc.get('ports', []))
        if name in ['database', 'immich-machine-learning', 'sonarr', 'radarr']:
            limit = svc['blkio_config']['device_read_iops'][0]
            assert int(limit.get('rate', limit.get('Rate'))) > 0
        if name == 'jellyfin':
            assert any(v['target'] == '/library' and v['read_only'] for v in svc['volumes'])
    if stack != 'core':
        try:
            module['verify_storage'](stack, module['settings'](Path('.env')))
        except RuntimeError as error:
            assert '_UUID' in str(error)
        else:
            raise AssertionError('missing drive was accepted')
print('Passed Compose, loopback, disk limits, read-only media and missing drive checks.')
PY
