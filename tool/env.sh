# For the other scripts, from the project's folder: uses the Flutter and Node of a folder "paperdesk-tools" beside the project if
# there is one, otherwise the installed ones.
T=$(cd .. && pwd)/paperdesk-tools
[ -d "$T/flutter/bin" ] && PATH="$T/flutter/bin:$PATH"
for d in "$T"/node/node-*-win-x64; do [ -d "$d" ] && PATH="$d:$PATH"; done
export PATH; flutter=flutter dart=dart python=python3
if command -v flutter.bat > /dev/null; then flutter=flutter.bat dart=dart.bat python=python; fi
