#!/usr/bin/env bats
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesus A. Palencia S.

setup() {
  export _USER="${_USER:-$(id -un 2>/dev/null || id -u)}"
  load '/opt/bats-libs/bats-support/load.bash'
  load '/opt/bats-libs/bats-assert/load.bash'
  load '/opt/bats-libs/bats-mock/load.bash'

  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT_PATH="${REPO_ROOT}/scripts/editorial.sh"

  SANDBOX="${BATS_TEST_TMPDIR}/sandbox"
  mkdir -p "${SANDBOX}"
  printf "services:\n  editorial:\n    image: libro-ti/editorial:3.6.4\n" >"${SANDBOX}/docker-compose.qa.yml"

  MOCK_DOCKER="$(mock_create)"
  ln -sf "${MOCK_DOCKER}" "${BATS_TEST_TMPDIR}/docker"
  export PATH="${BATS_TEST_TMPDIR}:${PATH}"
  export EDITORIAL_PROJECT_DIR="${SANDBOX}"
  export EDITORIAL_COMPOSE_FILE="${SANDBOX}/docker-compose.qa.yml"
  export EDITORIAL_IMAGE="libro-ti/editorial:3.6.4"
  export DIAGRAMAS_IMAGE="libro-ti/diagramas:1.52.0"
  export QA_UID="1000"
  export QA_GID="1000"
}

@test "editorial.sh sin argumentos muestra ayuda y retorna 0" {
  unset EDITORIAL_PROJECT_DIR EDITORIAL_COMPOSE_FILE QA_UID QA_GID
  run bash "${SCRIPT_PATH}"
  assert_success
  assert_output --partial "Uso: ./scripts/editorial.sh <comando>"
  assert_output --partial "build-images"
  assert_output --partial "qa-integration"
}

@test "editorial.sh --help y -h muestran ayuda sin invocar docker" {
  run bash "${SCRIPT_PATH}" --help
  assert_success
  assert_output --partial "Comandos disponibles"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"

  run bash "${SCRIPT_PATH}" -h
  assert_success
  assert_output --partial "build-diagramas"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"
}

@test "editorial.sh rechaza cadena vacia y subcomandos desconocidos con codigo 2" {
  run bash "${SCRIPT_PATH}" ""
  assert_failure 2
  assert_output --partial "ERROR: Comando vacio no permitido"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"

  run bash "${SCRIPT_PATH}" comando-invalido
  assert_failure 2
  assert_output --partial "ERROR: Comando desconocido 'comando-invalido'"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"
}

@test "editorial.sh rechaza QA_UID/QA_GID iguales a 0 o no numericos (SEG-03)" {
  QA_UID=0 run bash "${SCRIPT_PATH}" check-tools
  assert_failure 2
  assert_output --partial "ERROR: QA_UID invalido ('0')"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"

  QA_UID=root run bash "${SCRIPT_PATH}" check-tools
  assert_failure 2
  assert_output --partial "ERROR: QA_UID invalido ('root')"

  QA_GID=0 run bash "${SCRIPT_PATH}" check-tools
  assert_failure 2
  assert_output --partial "ERROR: QA_GID invalido ('0')"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"
}

@test "editorial.sh falla con codigo 1 cuando falta docker-compose.qa.yml" {
  export EDITORIAL_COMPOSE_FILE="${SANDBOX}/inexistente.yml"
  run bash "${SCRIPT_PATH}" plantilla
  assert_failure 1
  assert_output --partial "ERROR: No se encontro el manifiesto Docker"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"
}

@test "editorial.sh calcula tags con hash determinista cuando no se fijan overrides" {
  unset EDITORIAL_IMAGE DIAGRAMAS_IMAGE
  printf "FROM alpine:3.21\n" >"${SANDBOX}/Dockerfile.editorial"
  mock_set_status "${MOCK_DOCKER}" 0 1
  mock_set_status "${MOCK_DOCKER}" 0 2

  run bash "${SCRIPT_PATH}" help
  assert_success
  local first_call
  first_call="$(mock_get_call_args "${MOCK_DOCKER}" 1)"
  [[ "${first_call}" =~ ^image\ inspect\ libro-ti/editorial:3\.6\.4-[0-9a-f]{8}$ ]]
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make help"
}

@test "editorial.sh build-image, build-diagramas y build-images invocan compose build serializado" {
  for i in 1 2 3 4; do
    mock_set_status "${MOCK_DOCKER}" 0 "${i}"
  done

  run bash "${SCRIPT_PATH}" build-image
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml build editorial"

  run bash "${SCRIPT_PATH}" build-diagramas
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml build diagramas"

  run bash "${SCRIPT_PATH}" build-images
  assert_success
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 3)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml build editorial"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 4)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml build diagramas"
}

@test "editorial.sh plantilla usa editorial-plantilla y rechaza argumentos extra" {
  mock_set_status "${MOCK_DOCKER}" 0 1
  mock_set_status "${MOCK_DOCKER}" 0 2
  export QA_UID="1001"
  export QA_GID="1002"

  run bash "${SCRIPT_PATH}" plantilla
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1001:1002 editorial-plantilla make plantilla-generate"

  run bash "${SCRIPT_PATH}" plantilla extra
  assert_failure 2
  assert_output --partial "ERROR: El subcomando 'plantilla' no acepta argumentos extra"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "2"
}

@test "editorial.sh odt valida lista blanca MANUSCRITO_DIR y bloquea overrides peligrosos (SEG-03)" {
  mock_set_status "${MOCK_DOCKER}" 0 1
  mock_set_status "${MOCK_DOCKER}" 0 2
  export QA_UID="1001"
  export QA_GID="1002"

  run bash "${SCRIPT_PATH}" odt MANUSCRITO_DIR=custom
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1001:1002 editorial make odt MANUSCRITO_DIR=custom"

  for bad_arg in "BUILD_DIR=fuente-2022" "SHELL=/bin/sh" "--eval=x" "MANUSCRITO_DIR=../etc" "MANUSCRITO_DIR=fuente-2022" "MANUSCRITO_DIR=.git"; do
    run bash "${SCRIPT_PATH}" odt "${bad_arg}"
    assert_failure 2
  done
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "2"
}

@test "editorial.sh pdf, pdf-digital, pdf-imprenta, pdf-muestra y epub compilan en contenedor aislado" {
  for i in 1 2 3 4 5 6 7 8 9 10; do
    mock_set_status "${MOCK_DOCKER}" 0 "${i}"
  done

  run bash "${SCRIPT_PATH}" pdf
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make pdf"

  run bash "${SCRIPT_PATH}" pdf-digital MANUSCRITO_DIR=custom
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 4)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make pdf-digital MANUSCRITO_DIR=custom"

  run bash "${SCRIPT_PATH}" pdf-imprenta
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 6)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make pdf-imprenta"

  run bash "${SCRIPT_PATH}" pdf-muestra
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 8)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make pdf-muestra"

  run bash "${SCRIPT_PATH}" epub
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 10)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make epub"

  run bash "${SCRIPT_PATH}" pdf SHELL=/bin/sh
  assert_failure 2
  assert_output --partial "ERROR: Override de Make no permitido: 'SHELL'"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "10"
}

@test "editorial.sh diagramas soporta --force, rechaza args extra y aborta odt si diagramas falla" {
  mkdir -p "${SANDBOX}/diagramas"
  printf "flowchart LR\n  A --> B\n" >"${SANDBOX}/diagramas/01-test.mmd"

  mock_set_status "${MOCK_DOCKER}" 1 1
  for i in 2 3 4 5 6 7 8 9 10 11; do
    mock_set_status "${MOCK_DOCKER}" 0 "${i}"
  done

  run bash "${SCRIPT_PATH}" diagramas
  assert_success
  assert_output --partial "AVISO: Imagen local 'libro-ti/diagramas:1.52.0' no encontrada"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "image inspect libro-ti/diagramas:1.52.0"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml build diagramas"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 3)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 diagramas diagramas"

  run bash "${SCRIPT_PATH}" diagramas --force
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 5)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 diagramas --force diagramas"

  run bash "${SCRIPT_PATH}" diagramas otro-dir
  assert_failure 2
  assert_output --partial "ERROR: Argumento no permitido para 'diagramas'"

  run bash "${SCRIPT_PATH}" odt
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 7)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 diagramas diagramas"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 9)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make odt"

  # Si diagramas falla en odt, debe abortar antes de invocar editorial
  mock_set_status "${MOCK_DOCKER}" 0 10
  mock_set_status "${MOCK_DOCKER}" 1 11
  run bash "${SCRIPT_PATH}" odt
  assert_failure 1
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "11"
}

@test "editorial.sh distingue daemon Docker caido de imagen ausente (SEG-09)" {
  mock_set_status "${MOCK_DOCKER}" 1 1
  mock_set_output "${MOCK_DOCKER}" "Cannot connect to the Docker daemon at unix:///var/run/docker.sock" 1

  run bash "${SCRIPT_PATH}" check-tools
  assert_failure 1
  assert_output --partial "ERROR: El daemon Docker no esta disponible o sin permisos"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "1"
}

@test "editorial.sh clean, check-tools, help y all validan argumentos exactos y bloquean overrides" {
  for i in 1 2 3 4 5 6 7 8; do
    mock_set_status "${MOCK_DOCKER}" 0 "${i}"
  done

  run bash "${SCRIPT_PATH}" clean
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make clean"

  run bash "${SCRIPT_PATH}" check-tools
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 3)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 4)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make check-tools"

  run bash "${SCRIPT_PATH}" help
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 5)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 6)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make help"

  run bash "${SCRIPT_PATH}" all
  assert_success
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 7)" "image inspect libro-ti/editorial:3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 8)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 editorial make all"

  run bash "${SCRIPT_PATH}" clean BUILD_DIR=fuente-2022
  assert_failure 2
  assert_output --partial "ERROR: El subcomando 'clean' no acepta argumentos ni overrides"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "8"
}

@test "editorial.sh pandoc confina salidas -o a build/ y bloquea filtros externos" {
  run bash "${SCRIPT_PATH}" pandoc
  assert_failure 2
  assert_output --partial "ERROR: El subcomando 'pandoc' requiere argumentos"

  run bash "${SCRIPT_PATH}" pandoc --from=markdown --to=odt -o salida.odt entrada.md
  assert_failure 2
  assert_output --partial "debe escribir dentro de build/"

  run bash "${SCRIPT_PATH}" pandoc --output=../escape.odt entrada.md
  assert_failure 2
  assert_output --partial "ruta relativa segura bajo build/"

  run bash "${SCRIPT_PATH}" pandoc --lua-filter=evil.lua entrada.md
  assert_failure 2
  assert_output --partial "Flag de filtro externo no permitido"

  run bash "${SCRIPT_PATH}" pandoc -o
  assert_failure 2
  assert_output --partial "Falta la ruta de salida"
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "0"

  mock_set_status "${MOCK_DOCKER}" 0 1
  mock_set_output "${MOCK_DOCKER}" "pandoc 3.6.4" 1
  run bash "${SCRIPT_PATH}" pandoc --from=markdown --to=odt -o build/salida.odt manuscrito/00-preliminares.md
  assert_success
  assert_output --partial "pandoc 3.6.4"
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 1)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 pandoc --from=markdown --to=odt -o build/salida.odt manuscrito/00-preliminares.md"
}

@test "editorial.sh qa-lint, qa-unit, qa-all y qa-clean validan argumentos exactos y propagan fallos" {
  for i in 1 2 3 4 5 6 7; do
    mock_set_status "${MOCK_DOCKER}" 0 "${i}"
  done
  mock_set_status "${MOCK_DOCKER}" 1 8

  mkdir -p "${SANDBOX}/coverage_report"

  run bash "${SCRIPT_PATH}" qa-lint
  assert_success
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "2"
  [[ "$(mock_get_call_args "${MOCK_DOCKER}" 1)" == *"qa-lint bash -c set -euo pipefail;"* ]]
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 2)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml run --rm -T -u 1000:1000 qa-js-lint --check /workspace/render-mermaid.mjs"

  run bash "${SCRIPT_PATH}" qa-unit
  assert_success
  [ -d "${SANDBOX}/.agents/.cache/coverage" ]
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "3"
  [[ "$(mock_get_call_args "${MOCK_DOCKER}" 3)" == *"qa-bash bash scripts/qa-unit-runner.sh" ]]

  run bash "${SCRIPT_PATH}" qa-all
  assert_success
  assert_equal "$(mock_get_call_num "${MOCK_DOCKER}")" "6"

  run bash "${SCRIPT_PATH}" qa-clean
  assert_success
  [ ! -d "${SANDBOX}/coverage_report" ]
  assert_equal "$(mock_get_call_args "${MOCK_DOCKER}" 7)" "compose --project-directory ${SANDBOX} -f ${SANDBOX}/docker-compose.qa.yml down -v"

  # qa-clean ahora propaga el fallo de docker compose down -v (SEG-09)
  run bash "${SCRIPT_PATH}" qa-clean
  assert_failure 1
  assert_output --partial "ERROR: 'docker compose down -v' fallo con codigo 1"
}

@test "editorial.sh qa-integration invoca test/integration.sh y soporta rutas con espacios" {
  local spaced="${BATS_TEST_TMPDIR}/dir con espacios"
  mkdir -p "${spaced}/test"
  printf "services: {}\n" >"${spaced}/docker-compose.qa.yml"
  export EDITORIAL_PROJECT_DIR="${spaced}"
  export EDITORIAL_COMPOSE_FILE="${spaced}/docker-compose.qa.yml"

  run bash "${SCRIPT_PATH}" qa-integration
  assert_failure 1
  assert_output --partial "ERROR: No se encontro la suite de integracion"

  printf '#!/usr/bin/env bash\necho "INTEG_OK"\n' >"${spaced}/test/integration.sh"
  run bash "${SCRIPT_PATH}" qa-integration
  assert_success
  assert_output "INTEG_OK"
}

@test "plantillas editoriales (ODT, Typst 6x9 y EPUB 3) existen y son validas" {
  ref_doc="${REPO_ROOT}/plantillas/referencia.odt"
  [ -s "${ref_doc}" ]
  [ -s "${REPO_ROOT}/plantillas/libro-6x9.typ" ]
  [ -s "${REPO_ROOT}/plantillas/editorial-typst.lua" ]
  [ -s "${REPO_ROOT}/plantillas/epub.css" ]
  [ -s "${REPO_ROOT}/plantillas/editorial-epub.lua" ]
  run /usr/bin/python3 "${REPO_ROOT}/scripts/validate-editorial.py" validate-odt "${ref_doc}" --check-styles
  assert_success
}
