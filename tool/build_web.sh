#!/bin/bash
# Builds the browser version into build/web (on Windows in Git Bash). Usage: tool/build_web.sh [base path, default /]
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.." && . tool/env.sh || exit 1
# Everything comes from the app's own address, so that it also starts offline.
# The list of problems names places in main.dart.js. The map that tells which lines of the source those are stays here.
BUILD="$(date '+%Y-%m-%d %H:%M') $(git rev-parse --short HEAD 2>/dev/null)"
$flutter build web --release --source-maps --dart-define="BUILD=$BUILD" --no-web-resources-cdn --base-href "${1:-/}" < /dev/null || exit 1
mkdir -p build/maps && mv build/web/main.dart.js.map "build/maps/${BUILD##* }.map" && rm -f build/web/*.js.map
rm -f build/web/flutter_service_worker.js build/web/.last_build_id
bash tool/get_speech.sh build/web/speech/model || exit 1
$python - <<'P'
import hashlib, json, pathlib
root = pathlib.Path('build/web')
skip = {'sw.js', '_headers', '_worker.js', '_routes.json', 'privacy.html', 'flutter_service_worker.js', '.last_build_id', 'version.json'}
# The app draws with canvaskit/; its other variants are never asked for, nor are the debugging symbols.
files = sorted(f for f in root.rglob('*') if f.is_file() and f.name not in skip and f.suffix not in ('.symbols', '.map')
               and not f.stem.startswith(('skwasm', 'wimp')) and f.parent.name != 'webparagraph' and f.parent.name != 'model')
# The start page goes by './': the host redirects index.html there, and a browser refuses a redirected page from a service worker.
rel = ['./' if f == root / 'index.html' else f.relative_to(root).as_posix() for f in files]
version = hashlib.sha256(b''.join(r.encode() + hashlib.sha256(f.read_bytes()).digest() for r, f in zip(rel, files))).hexdigest()[:12]
sw = root / 'sw.js'
sw.write_text(sw.read_text('utf-8').replace('@VERSION@', version).replace('/*FILES*/', ', '.join(json.dumps([r, f.stat().st_size]) for r, f in zip(rel, files))), 'utf-8')
print(f'version {version}, {len(files)} files, {sum(f.stat().st_size for f in files) / 1e6:.1f} MB')
for f in sorted(files, key=lambda f: -f.stat().st_size)[:12]: print(f'{f.stat().st_size / 1e6:6.1f} MB  {f.relative_to(root).as_posix()}')
P
