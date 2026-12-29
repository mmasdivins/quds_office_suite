#!/usr/bin/env bash
# Checks the given pure Dart packages one after another on a single runner and
# reports every failing package, not only the first.
set -uo pipefail
export PYTHONPATH="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$0")/../../packages"
(($#)) || set -- $(python3 -c "from plan import LIGHT; print(*LIGHT)")
failed=()
for package in "$@"; do
  echo "::group::$package"
  (
    set -e
    cd "$package"
    case $package in quds_tasks_* | crispoffice_*)
      dart format --output=none --set-exit-if-changed lib test ;;
    esac
    dart analyze --fatal-infos
    dart test
    if [[ $package == crisp_marker ]]; then
      dart test --platform node
    fi
    if [[ $package == quds_mail_transport ]]; then
      dart test --platform node test/ews_unsupported_test.dart \
        test/ews_configuration_test.dart test/unsupported_test.dart \
        test/cloud_unsupported_test.dart
    fi
    if [[ $package == quds_tasks_* && -f test/compile/portable_import.dart ]]; then
      mkdir -p build/ci
      dart compile js test/compile/portable_import.dart -o build/ci/portable.js
      node -e 'globalThis.self = globalThis; require("./build/ci/portable.js")'
    fi
  ) || failed+=("$package")
  echo '::endgroup::'
done
if ((${#failed[@]})); then
  echo "::error::Failed: ${failed[*]}"
  exit 1
fi
