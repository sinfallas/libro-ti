#!/usr/bin/env bats
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesus A. Palencia S.

setup() {
  export _USER="${_USER:-$(id -un 2>/dev/null || id -u)}"
  load '/opt/bats-libs/bats-support/load.bash'
  load '/opt/bats-libs/bats-assert/load.bash'
  load '/opt/bats-libs/bats-mock/load.bash'

  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  RUNNER_PATH="${REPO_ROOT}/scripts/qa-unit-runner.sh"

  SANDBOX="${BATS_TEST_TMPDIR}/runner-sandbox"
  mkdir -p "${SANDBOX}/scripts" "${SANDBOX}/test" "${SANDBOX}/.agents/.cache/coverage"
  cp "${REPO_ROOT}/scripts/validate-editorial.py" "${SANDBOX}/scripts/validate-editorial.py"

  BIN_DIR="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "${BIN_DIR}"
  export PATH="${BIN_DIR}:${PATH}"
  export QA_SKIP_PYTHON_TESTS="1"
  export QA_KCOV_PARSE_DIR="scripts"
  export QA_KCOV_INCLUDE_PATH="scripts"
  export QA_COVERAGE_XML="${SANDBOX}/.agents/.cache/coverage/bash.xml"
}

@test "qa-unit-runner.sh rechaza QA_KCOV_TMP fuera de /tmp, con .. o inexistente" {
  QA_KCOV_TMP="/etc" run bash "${RUNNER_PATH}"
  assert_failure 2
  assert_output --partial "ERROR: QA_KCOV_TMP debe permanecer bajo /tmp"

  QA_KCOV_TMP="/tmp/../var" run bash "${RUNNER_PATH}"
  assert_failure 2
  assert_output --partial "ERROR: QA_KCOV_TMP debe permanecer bajo /tmp"

  QA_KCOV_TMP="/tmp/no-existe-qa-runner-$$" run bash "${RUNNER_PATH}"
  assert_failure 1
  assert_output --partial "ERROR: Directorio temporal base inexistente"
}

@test "qa-unit-runner.sh construye exclusiones relativas a raiz incluyendo QA_KCOV_EXCLUDE_EXTRA" {
  # shellcheck disable=SC1090
  source "${RUNNER_PATH}"
  run build_exclude_pattern "/app" "scripts/legacy.sh"
  assert_success
  assert_output "/app/test,/app/tests,/app/.agents/,/app/.git/,/app/coverage_report/,scripts/legacy.sh"
}

@test "qa-unit-runner.sh ejecuta kcov, sanitiza XML atomicamente y aplica umbral >= 95%" {
  cat >"${BIN_DIR}/kcov" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out_dir=""
for arg in "$@"; do
  if [[ "${arg}" == */kcov-out ]]; then
    out_dir="${arg}"
    break
  fi
done
mkdir -p "${out_dir}/kcov-merged"
cat >"${out_dir}/kcov-merged/cobertura.xml" <<'XML'
<?xml version="1.0" ?>
<!DOCTYPE coverage SYSTEM 'http://cobertura.sourceforge.net/xml/coverage-04.dtd'>
<coverage line-rate="0.980" lines-covered="49" lines-valid="50"><packages/></coverage>
XML
printf '{"total_lines": 50, "covered_lines": 49}\n' >"${out_dir}/kcov-merged/coverage.json"
printf "1..1\nok 1 - mock pass\n"
EOF
  chmod +x "${BIN_DIR}/kcov"

  cd "${SANDBOX}"
  QA_BATS_TARGETS="test/editorial.bats" QA_KCOV_EXCLUDE_EXTRA="scripts/extra.sh" run bash "${RUNNER_PATH}"
  assert_success
  assert_output --partial "ok 1 - mock pass"
  assert_output --partial "Cobertura kcov: 98.00% (umbral >= 95.0%)"
  [ -f "${QA_COVERAGE_XML}" ]
  ! grep -q "<!DOCTYPE" "${QA_COVERAGE_XML}"
}

@test "qa-unit-runner.sh propaga error de kcov mostrando stderr cuando no hay fallo TAP" {
  cat >"${BIN_DIR}/kcov" <<'EOF'
#!/usr/bin/env bash
echo "kcov fatal error" >&2
exit 1
EOF
  chmod +x "${BIN_DIR}/kcov"

  cd "${SANDBOX}"
  run bash "${RUNNER_PATH}"
  assert_failure 1
  assert_output --partial "kcov fatal error"
}
