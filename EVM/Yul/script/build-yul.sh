#!/usr/bin/env bash

set -euo pipefail

YUL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
YUL_SOURCE="${YUL_ROOT}/smart-contracts/escrow/contract/Escrow.yul"
YUL_OUTPUT="${YUL_ROOT}/out"
REQUIRED_SOLC="0.8.36"
YUL_SOLC="${YUL_SOLC:-solc}"

if ! command -v "${YUL_SOLC}" >/dev/null 2>&1; then
  echo "error: solc ${REQUIRED_SOLC} was not found at ${YUL_SOLC}" >&2
  exit 1
fi

INSTALLED_SOLC="$(
  "${YUL_SOLC}" --version |
    awk '/^Version:/ { split($2, version, "+"); print version[1]; exit }'
)"

if [[ "${INSTALLED_SOLC}" != "${REQUIRED_SOLC}" ]]; then
  echo "error: expected solc ${REQUIRED_SOLC}, found ${INSTALLED_SOLC:-unknown}" >&2
  exit 1
fi

mkdir -p "${YUL_OUTPUT}"

COMPILER_OUTPUT="$("${YUL_SOLC}" \
  --strict-assembly \
  --optimize \
  --optimize-runs 200 \
  --evm-version cancun \
  --bin \
  "${YUL_SOURCE}")"

BYTECODE="$(
  printf '%s\n' "${COMPILER_OUTPUT}" |
    awk '/^Binary representation:$/ { getline; sub(/\r$/, ""); print; exit }'
)"

if [[ ! "${BYTECODE}" =~ ^[[:xdigit:]]+$ ]] || (( ${#BYTECODE} % 2 != 0 )); then
  echo "error: solc did not return valid creation bytecode" >&2
  printf '%s\n' "${COMPILER_OUTPUT}" >&2
  exit 1
fi

printf '0x%s' "${BYTECODE}" > "${YUL_OUTPUT}/Escrow.bin"

echo "built ${YUL_OUTPUT}/Escrow.bin"
