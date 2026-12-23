#!/usr/bin/env bash
# Tests the CLI with the real credential store of a CI runner. Do not run it on
# your own computer: on Linux it writes to the default keyring.
set -euo pipefail
cd "$(dirname "$0")/../../packages/crispoffice_cli"

case "$(uname -s)" in
  Darwin)
    keychain="$RUNNER_TEMP/crispoffice.keychain-db"
    security create-keychain -p test "$keychain"
    security set-keychain-settings "$keychain"
    security unlock-keychain -p test "$keychain"
    CRISPOFFICE_TEST_NATIVE_STORE="$keychain" dart test
    ;;
  Linux)
    plugin=$(python3 - <<'PY'
import json
from urllib.parse import unquote, urlparse
packages = json.load(open('../../.dart_tool/package_config.json'))['packages']
root = next(p['rootUri'] for p in packages if p['name'] == 'flutter_secure_storage_linux')
print(unquote(urlparse(root).path))
PY
)
    program="$RUNNER_TEMP/keyring_plugin"
    # The flags must optimize as a release build of the app does.
    g++ -std=c++17 -O3 -DNDEBUG -I"$plugin/linux/include" ../../tool/ci/keyring_plugin.cc \
      -o "$program" $(pkg-config --cflags --libs libsecret-1 gio-2.0)
    export CRISPOFFICE_TEST_NATIVE_STORE=keyring CRISPOFFICE_TEST_KEYRING_PLUGIN="$program"
    dbus-run-session -- bash -c '
      printf test | gnome-keyring-daemon --unlock --components=secrets > /dev/null
      dart test'
    ;;
  *)
    dart test
    ;;
esac

# The program must also work when compiled.
mkdir -p build
dart compile exe bin/crispoffice.dart -o build/crispoffice.exe
build/crispoffice.exe --json --store session accounts list
