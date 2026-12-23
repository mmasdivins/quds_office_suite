#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: bash run.sh EXCHANGE_DIRECTORY [--write]' >&2
  exit 2
}

[[ $# == 1 || ( $# == 2 && $2 == --write ) ]] || usage
[[ $(id -u) != 0 && $(uname -s) == Linux ]] || {
  echo 'Run with rootless Podman on a Linux host.' >&2
  exit 2
}

exchange=$(realpath -e -- "$1")
case "$exchange" in
  /|*:*|*$'\n'*) usage ;;
esac
for directory in "$exchange/inputs" "$exchange/outputs"; do
  [[ -d "$directory" && ! -L "$directory" ]] || {
    echo 'Create separate inputs and outputs directories under the exchange root.' >&2
    exit 2
  }
  special=$(find "$directory" -xdev ! -type f ! -type d -print -quit)
  [[ -z "$special" ]] || {
    echo 'Exchange directories may contain only regular files and directories.' >&2
    exit 2
  }
done

output_access=ro
if [[ $# == 2 ]]; then
  output_access=rw
fi

exec podman --remote=false run --pull=never --rm --interactive \
  --userns=keep-id --user "$(id -u):$(id -g)" \
  --network=none --http-proxy=false --unsetenv-all \
  --ipc=private --pid=private --cap-drop=ALL --security-opt=no-new-privileges \
  --read-only --read-only-tmpfs=false --image-volume=ignore \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=64m \
  --memory=768m --memory-swap=768m --cpus=1 --pids-limit=64 \
  --ulimit fsize=134217728:134217728 --timeout=600 --log-driver=none \
  --volume "$exchange/inputs:/exchange/inputs:ro,private,bind,nodev,nosuid,noexec" \
  --volume "$exchange/outputs:/exchange/outputs:${output_access},private,bind,nodev,nosuid,noexec" \
  localhost/crispoffice-mcp:local "${@:2}"
