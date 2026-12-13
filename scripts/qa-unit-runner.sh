#!/usr/bin/env bash
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesus A. Palencia S.
# Ejecutor unificado de pruebas unitarias BATS + cobertura kcov rootless + unittest Python.

set -euo pipefail

validate_tmp_base() {
  local tmp_base="$1"
  if [[ "${tmp_base}" != "/tmp" && "${tmp_base}" != /tmp/* ]] || [[ "${tmp_base}" == *".."* ]]; then
    printf "ERROR: QA_KCOV_TMP debe permanecer bajo /tmp sin '..': '%s'\n" "${tmp_base}" >&2
    return 2
  fi
  if [[ ! -d "${tmp_base}" ]]; then
    printf "ERROR: Directorio temporal base inexistente: '%s'\n" "${tmp_base}" >&2
    return 1
  fi
}

build_exclude_pattern() {
  local repo_root="$1"
  local extra="${2:-}"
  local excl="${repo_root}/test,${repo_root}/tests,${repo_root}/.agents/,${repo_root}/.git/,${repo_root}/coverage_report/"
  if [[ -n "${extra}" ]]; then
    excl="${excl},${extra}"
  fi
  printf "%s\n" "${excl}"
}

QA_WORK_DIR=""

cleanup_work_dir() {
  if [[ -n "${QA_WORK_DIR:-}" ]]; then
    rm -rf "${QA_WORK_DIR}"
  fi
}

main() {
  local tmp_base="${QA_KCOV_TMP:-/tmp}"
  validate_tmp_base "${tmp_base}"

  QA_WORK_DIR="$(mktemp -d "${tmp_base}/qa-kcov-XXXXXX")"
  trap cleanup_work_dir EXIT

  local work_dir="${QA_WORK_DIR}"

  local kcov_out="${work_dir}/kcov-out"
  local tap_log="${work_dir}/bats-tap.log"
  local kcov_err="${work_dir}/kcov-stderr.log"

  local repo_root
  repo_root="$(pwd)"
  local parse_dir
  parse_dir="$(cd "${QA_KCOV_PARSE_DIR:-scripts}" && pwd)"
  local include_dir
  include_dir="$(cd "${QA_KCOV_INCLUDE_PATH:-scripts}" && pwd)"
  local excl
  excl="$(build_exclude_pattern "${repo_root}" "${QA_KCOV_EXCLUDE_EXTRA:-}")"

  local -a bats_targets
  if [[ -n "${QA_BATS_TARGETS:-}" ]]; then
    read -r -a bats_targets <<<"${QA_BATS_TARGETS}"
  else
    bats_targets=(test)
  fi

  cat >"${work_dir}/kcov-env.sh" <<'EOF'
if [[ "${KCOV_BASH_XTRACEFD:-}" =~ ^[0-9]+$ ]] && [ -p "/proc/${BASHPID}/fd/${KCOV_BASH_XTRACEFD}" ]; then
  PS4='kcov@${BASH_SOURCE}@${LINENO}@'
  BASH_XTRACEFD="${KCOV_BASH_XTRACEFD}"
  set -x
fi
EOF

  printf '#!/usr/bin/env bash\nexport -n BASH_XTRACEFD 2>/dev/null || unset BASH_XTRACEFD\nexport BASH_ENV=%q\nexec bats "$@"\n' \
    "${work_dir}/kcov-env.sh" >"${work_dir}/run-bats.sh"
  chmod +x "${work_dir}/run-bats.sh"

  local rc=0
  env -u KCOV_BASH_XTRACEFD -u BASH_XTRACEFD -u BASH_ENV \
    kcov --bash-dont-parse-binary-dir \
    --bash-parse-files-in-dir="${parse_dir}" \
    --include-path="${include_dir}" \
    --exclude-pattern="${excl}" \
    -l 80,95 \
    "${kcov_out}" "${work_dir}/run-bats.sh" "${bats_targets[@]}" \
    >"${tap_log}" 2>"${kcov_err}" || rc=$?

  cat "${tap_log}"
  if [[ "${rc}" -ne 0 ]]; then
    if ! grep -q "^not ok " "${tap_log}" 2>/dev/null; then
      tail -n 40 "${kcov_err}" >&2 || true
    fi
    return "${rc}"
  fi

  local out_xml="${QA_COVERAGE_XML:-.agents/.cache/coverage/bash.xml}"
  local py_bin="${QA_PYTHON_BIN:-/usr/bin/python3}"
  "${py_bin}" scripts/validate-editorial.py sanitize-coverage "${kcov_out}" "${out_xml}" --min-pct 95.0

  if [[ "${QA_SKIP_PYTHON_TESTS:-0}" != "1" ]]; then
    "${py_bin}" -m unittest discover -s test -p 'test_*.py' -v
  fi
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" ]]; then
  main "$@"
fi
