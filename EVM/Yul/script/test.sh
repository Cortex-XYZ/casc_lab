#!/usr/bin/env bash

set -euo pipefail

YUL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
YUL_FORGE="${YUL_FORGE:-forge}"
YUL_SOLC="${YUL_SOLC:-solc}"

if ! command -v "${YUL_FORGE}" >/dev/null 2>&1; then
  echo "error: forge was not found at ${YUL_FORGE}" >&2
  exit 1
fi

YUL_SOLC="${YUL_SOLC}" bash "${YUL_ROOT}/script/build-yul.sh"

YUL_SOLC_PATH="$(command -v "${YUL_SOLC}")"

if [[ "${YUL_SOLC_PATH}" != *.exe ]] &&
  command -v "${YUL_SOLC}.exe" >/dev/null 2>&1; then
  YUL_SOLC_PATH="$(command -v "${YUL_SOLC}.exe")"
fi

echo "testing with ${YUL_SOLC_PATH}"
"${YUL_FORGE}" test --root "${YUL_ROOT}" --use "${YUL_SOLC_PATH}" -vvv
