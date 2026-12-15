#!/usr/bin/env bash
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesus A. Palencia S.
# Orquestador host-side unico en Docker no-root aislado para Make, Pandoc, Mermaid y QA-11X (Regla Cero).

set -euo pipefail

export COMPOSE_PARALLEL_LIMIT=1

usage() {
  cat <<'EOF'
Uso: ./scripts/editorial.sh <comando> [argumentos...]

Comandos disponibles (ejecutados en contenedores Docker no-root aislados):
  build-image          Construye la imagen local libro-ti/editorial (Make + Pandoc + Typst + Python)
  build-diagramas      Construye la imagen local libro-ti/diagramas (Playwright + Mermaid + rsvg-convert)
  build-images         Construye ambas imagenes locales (editorial y diagramas)
  diagramas [--force]  Renderiza diagramas/*.mmd y *.svg a PNG 300 DPI en contenedor offline
  plantilla            Verifica o regenera explicitamente plantillas/referencia.odt con Pandoc real
  odt [MANUSCRITO_DIR=dir]           Renderiza diagramas y compila manuscrito/*.md a .odt
  pdf [MANUSCRITO_DIR=dir]           Compila PDF Digital y PDF Imprenta 6x9 (Typst)
  pdf-digital [MANUSCRITO_DIR=dir]   Compila solo PDF Digital 6x9 (con portada a sangre)
  pdf-imprenta [MANUSCRITO_DIR=dir]  Compila solo PDF Imprenta 6x9 KDP/Lulu (recto/verso)
  pdf-muestra [MANUSCRITO_DIR=dir]   Compila PDF de muestra gratuita (Preliminares + Cap. 1)
  epub [MANUSCRITO_DIR=dir]          Compila eBook EPUB 3 estilizado (Kindle/Kobo/Leanpub)
  clean                Limpia artefactos compilados en build/
  check-tools          Verifica herramientas disponibles dentro del contenedor editorial
  help                 Muestra la ayuda del Makefile desde el contenedor editorial
  all [MANUSCRITO_DIR=dir]           Compila ODT + PDF Digital + PDF Imprenta + EPUB 3
  pandoc <args...>     Ejecuta 'pandoc' en contenedor aislado (salidas -o confinadas a build/)
  qa-lint              Ejecuta ShellCheck, shfmt, py_compile, node --check y linter editorial SKILL.md
  qa-unit              Ejecuta pruebas BATS (kcov >= 95%) y pruebas unitarias Python en qa-bash
  qa-integration       Ejecuta pruebas reales E2E en Docker serializado (render + ODT + seguridad)
  qa-all               Ejecuta qa-lint seguido de qa-unit en contenedores aislados
  qa-clean             Detiene contenedores efimeros y limpia caches temporales QA
  -h, --help           Muestra esta ayuda y termina
EOF
}

validate_uid_gid() {
  local label="$1"
  local value="$2"
  if [[ ! "${value}" =~ ^[1-9][0-9]*$ ]]; then
    printf "ERROR: %s invalido ('%s'). Debe ser un entero positivo no-root (>= 1).\n" "${label}" "${value}" >&2
    return 2
  fi
}

compute_files_hash() {
  local existing=()
  local f
  for f in "$@"; do
    if [[ -f "${f}" ]]; then
      existing+=("${f}")
    fi
  done
  if [[ "${#existing[@]}" -eq 0 ]]; then
    printf ""
    return 0
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    cat "${existing[@]}" | sha256sum | cut -c1-8
  else
    printf ""
  fi
}

resolve_image_tag() {
  local env_val="$1"
  local base_tag="$2"
  shift 2
  if [[ -n "${env_val}" ]]; then
    printf "%s\n" "${env_val}"
    return 0
  fi
  local suffix
  suffix="$(compute_files_hash "$@")"
  if [[ -n "${suffix}" ]]; then
    printf "%s-%s\n" "${base_tag}" "${suffix}"
  else
    printf "%s\n" "${base_tag}"
  fi
}

ensure_service_image() {
  local project_dir="$1"
  local compose_file="$2"
  local service_name="$3"
  local image_tag="$4"
  local inspect_err=""

  if ! inspect_err="$(docker image inspect "${image_tag}" 2>&1)"; then
    if [[ "${inspect_err}" == *"Cannot connect"* || "${inspect_err}" == *"permission denied"* || "${inspect_err}" == *"Is the docker daemon running"* ]]; then
      printf "ERROR: El daemon Docker no esta disponible o sin permisos: %s\n" "${inspect_err}" >&2
      return 1
    fi
    printf "AVISO: Imagen local '%s' no encontrada; construyendo servicio '%s'...\n" "${image_tag}" "${service_name}" >&2
    docker compose --project-directory "${project_dir}" -f "${compose_file}" build "${service_name}"
  fi
}

validate_safe_rel_dir() {
  local val="$1"
  if [[ -z "${val}" || "${val}" == /* || "${val}" == *".."* || ! "${val}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    printf "ERROR: Directorio relativo invalido o inseguro: '%s'.\n" "${val}" >&2
    return 2
  fi
  case "${val}" in
    .git | .git/* | fuente-2022 | fuente-2022/* | . | ./*)
      printf "ERROR: Directorio '%s' no permitido como MANUSCRITO_DIR.\n" "${val}" >&2
      return 2
      ;;
  esac
}

validate_build_args() {
  local subcmd="$1"
  shift
  local arg key val
  for arg in "$@"; do
    if [[ "${arg}" != *=* ]]; then
      printf "ERROR: Argumento no permitido para '%s': '%s'. Solo se admite MANUSCRITO_DIR=<dir>.\n" "${subcmd}" "${arg}" >&2
      return 2
    fi
    key="${arg%%=*}"
    val="${arg#*=}"
    if [[ "${key}" != "MANUSCRITO_DIR" ]]; then
      printf "ERROR: Override de Make no permitido: '%s'. Solo se admite MANUSCRITO_DIR.\n" "${key}" >&2
      return 2
    fi
    validate_safe_rel_dir "${val}"
  done
}

validate_build_output_path() {
  local out_path="$1"
  if [[ -z "${out_path}" || "${out_path}" == /* || "${out_path}" == *".."* ]]; then
    printf "ERROR: La salida de pandoc ('%s') debe ser una ruta relativa segura bajo build/.\n" "${out_path}" >&2
    return 2
  fi
  if [[ "${out_path}" != build/* ]]; then
    printf "ERROR: La salida de pandoc ('%s') debe escribir dentro de build/ (contenedor :ro).\n" "${out_path}" >&2
    return 2
  fi
}

validate_pandoc_args() {
  local expect_out=0
  local arg
  for arg in "$@"; do
    if [[ "${expect_out}" -eq 1 ]]; then
      validate_build_output_path "${arg}"
      expect_out=0
      continue
    fi
    case "${arg}" in
      -o | --output)
        expect_out=1
        ;;
      --output=*)
        validate_build_output_path "${arg#--output=}"
        ;;
      --lua-filter | --lua-filter=* | -L | --filter | --filter=* | -F)
        printf "ERROR: Flag de filtro externo no permitido en pandoc aislado: '%s'.\n" "${arg}" >&2
        return 2
        ;;
    esac
  done
  if [[ "${expect_out}" -eq 1 ]]; then
    printf "ERROR: Falta la ruta de salida despues de -o/--output.\n" >&2
    return 2
  fi
}

run_diagramas() {
  local project_dir="$1"
  local compose_file="$2"
  local qa_uid="$3"
  local qa_gid="$4"
  local diagramas_image="$5"
  shift 5

  local -a render_args=()
  local arg
  for arg in "$@"; do
    if [[ "${arg}" == "--force" ]]; then
      render_args+=("--force")
    else
      printf "ERROR: Argumento no permitido para 'diagramas': '%s'. Solo se admite --force.\n" "${arg}" >&2
      return 2
    fi
  done

  ensure_service_image "${project_dir}" "${compose_file}" "diagramas" "${diagramas_image}"
  docker compose --project-directory "${project_dir}" -f "${compose_file}" \
    run --rm -T -u "${qa_uid}:${qa_gid}" diagramas "${render_args[@]}" diagramas
}

run_qa_lint() {
  local project_dir="$1"
  local compose_file="$2"
  local qa_uid="$3"
  local qa_gid="$4"

  docker compose --project-directory "${project_dir}" -f "${compose_file}" \
    run --rm -T -u "${qa_uid}:${qa_gid}" qa-lint \
    bash -c 'set -euo pipefail; mapfile -d "" files < <(find scripts test -type f -name "*.sh" -print0); if [ "${#files[@]}" -gt 0 ]; then shellcheck -x "${files[@]}" && shfmt -i 2 -ci -d "${files[@]}"; fi; python3 -m py_compile scripts/validate-editorial.py test/test_validate_editorial.py; python3 scripts/validate-editorial.py lint-manuscrito manuscrito --repo-root .'

  docker compose --project-directory "${project_dir}" -f "${compose_file}" \
    run --rm -T -u "${qa_uid}:${qa_gid}" qa-js-lint \
    --check /workspace/render-mermaid.mjs
}

run_qa_unit() {
  local project_dir="$1"
  local compose_file="$2"
  local qa_uid="$3"
  local qa_gid="$4"

  mkdir -p "${project_dir}/.agents/.cache/coverage"
  chmod 0700 "${project_dir}/.agents/.cache" "${project_dir}/.agents/.cache/coverage" 2>/dev/null || true
  docker compose --project-directory "${project_dir}" -f "${compose_file}" \
    run --rm -T -u "${qa_uid}:${qa_gid}" \
    -e _USER=qa \
    -e QA_BATS_TARGETS="${BATS_TARGETS:-}" \
    -e QA_KCOV_PARSE_DIR="${KCOV_PARSE_DIR:-scripts}" \
    -e QA_KCOV_INCLUDE_PATH="${KCOV_INCLUDE_PATH:-scripts}" \
    -e QA_KCOV_EXCLUDE_EXTRA="${KCOV_EXCLUDE_EXTRA:-}" \
    qa-bash \
    bash scripts/qa-unit-runner.sh
}

run_qa_integration() {
  local project_dir="$1"
  local integ_script="${project_dir}/test/integration.sh"
  if [[ ! -f "${integ_script}" ]]; then
    printf "ERROR: No se encontro la suite de integracion '%s'.\n" "${integ_script}" >&2
    return 1
  fi
  bash "${integ_script}"
}

run_qa_clean() {
  local project_dir="$1"
  local compose_file="$2"
  local rc=0

  docker compose --project-directory "${project_dir}" -f "${compose_file}" down -v || rc=$?
  rm -rf "${project_dir}/coverage_report"
  if [[ "${rc}" -ne 0 ]]; then
    printf "ERROR: 'docker compose down -v' fallo con codigo %d durante qa-clean.\n" "${rc}" >&2
    return "${rc}"
  fi
}

main() {
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  local project_dir="${EDITORIAL_PROJECT_DIR:-$(cd "${script_dir}/.." && pwd)}"
  local compose_file="${EDITORIAL_COMPOSE_FILE:-${project_dir}/docker-compose.qa.yml}"

  if [[ "$#" -eq 0 ]]; then
    usage
    return 0
  fi

  local subcmd="$1"
  if [[ -z "${subcmd}" ]]; then
    printf "ERROR: Comando vacio no permitido. Usa --help para ver opciones validas.\n" >&2
    return 2
  fi

  if [[ "${subcmd}" == "-h" || "${subcmd}" == "--help" ]]; then
    usage
    return 0
  fi

  local qa_uid="${QA_UID:-$(id -u)}"
  local qa_gid="${QA_GID:-$(id -g)}"
  validate_uid_gid "QA_UID" "${qa_uid}"
  validate_uid_gid "QA_GID" "${qa_gid}"

  if [[ ! -f "${compose_file}" ]]; then
    printf "ERROR: No se encontro el manifiesto Docker '%s'.\n" "${compose_file}" >&2
    return 1
  fi

  local editorial_image
  editorial_image="$(resolve_image_tag "${EDITORIAL_IMAGE:-}" "libro-ti/editorial:3.6.4" \
    "${project_dir}/Dockerfile.editorial")"
  local diagramas_image
  diagramas_image="$(resolve_image_tag "${DIAGRAMAS_IMAGE:-}" "libro-ti/diagramas:1.52.0" \
    "${project_dir}/Dockerfile.diagramas" \
    "${project_dir}/scripts/render-mermaid.mjs" \
    "${project_dir}/scripts/renderer/package-lock.json")"

  export QA_UID="${qa_uid}"
  export QA_GID="${qa_gid}"
  export EDITORIAL_IMAGE="${editorial_image}"
  export DIAGRAMAS_IMAGE="${diagramas_image}"

  case "${subcmd}" in
    build-image)
      docker compose --project-directory "${project_dir}" -f "${compose_file}" build editorial
      ;;
    build-diagramas)
      docker compose --project-directory "${project_dir}" -f "${compose_file}" build diagramas
      ;;
    build-images)
      docker compose --project-directory "${project_dir}" -f "${compose_file}" build editorial
      docker compose --project-directory "${project_dir}" -f "${compose_file}" build diagramas
      ;;
    diagramas)
      shift
      run_diagramas "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}" "${diagramas_image}" "$@"
      ;;
    pandoc)
      shift
      if [[ "$#" -eq 0 ]]; then
        printf "ERROR: El subcomando 'pandoc' requiere argumentos (ej. --version o archivos de entrada).\n" >&2
        return 2
      fi
      validate_pandoc_args "$@"
      mkdir -p "${project_dir}/build"
      docker compose --project-directory "${project_dir}" -f "${compose_file}" \
        run --rm -T -u "${qa_uid}:${qa_gid}" pandoc "$@"
      ;;
    all | odt | pdf | pdf-digital | pdf-imprenta | pdf-muestra | epub)
      shift
      validate_build_args "${subcmd}" "$@"
      local custom_dir=""
      local arg
      for arg in "$@"; do
        custom_dir="${arg#MANUSCRITO_DIR=}"
      done
      if [[ -n "${custom_dir}" ]]; then
        export EDITORIAL_MANUSCRITO_HOST="./${custom_dir}"
        export EDITORIAL_MANUSCRITO_TARGET="${custom_dir}"
      fi
      if compgen -G "${project_dir}/diagramas/*.mmd" >/dev/null || compgen -G "${project_dir}/diagramas/*.svg" >/dev/null; then
        run_diagramas "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}" "${diagramas_image}"
      fi
      ensure_service_image "${project_dir}" "${compose_file}" "editorial" "${editorial_image}"
      mkdir -p "${project_dir}/build"
      docker compose --project-directory "${project_dir}" -f "${compose_file}" \
        run --rm -T -u "${qa_uid}:${qa_gid}" editorial make "${subcmd}" "$@"
      ;;
    plantilla)
      shift
      if [[ "$#" -gt 0 ]]; then
        printf "ERROR: El subcomando 'plantilla' no acepta argumentos extra.\n" >&2
        return 2
      fi
      ensure_service_image "${project_dir}" "${compose_file}" "editorial" "${editorial_image}"
      mkdir -p "${project_dir}/plantillas"
      docker compose --project-directory "${project_dir}" -f "${compose_file}" \
        run --rm -T -u "${qa_uid}:${qa_gid}" editorial-plantilla make plantilla-generate
      ;;
    clean | check-tools | help)
      shift
      if [[ "$#" -gt 0 ]]; then
        printf "ERROR: El subcomando '%s' no acepta argumentos ni overrides.\n" "${subcmd}" >&2
        return 2
      fi
      ensure_service_image "${project_dir}" "${compose_file}" "editorial" "${editorial_image}"
      if [[ "${subcmd}" == "clean" ]]; then
        mkdir -p "${project_dir}/build"
      fi
      docker compose --project-directory "${project_dir}" -f "${compose_file}" \
        run --rm -T -u "${qa_uid}:${qa_gid}" editorial make "${subcmd}"
      ;;
    qa-lint)
      run_qa_lint "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}"
      ;;
    qa-unit)
      run_qa_unit "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}"
      ;;
    qa-integration)
      run_qa_integration "${project_dir}"
      ;;
    qa-all)
      run_qa_lint "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}"
      run_qa_unit "${project_dir}" "${compose_file}" "${qa_uid}" "${qa_gid}"
      ;;
    qa-clean)
      run_qa_clean "${project_dir}" "${compose_file}"
      ;;
    *)
      printf "ERROR: Comando desconocido '%s'. Usa --help para ver opciones validas.\n" "${subcmd}" >&2
      return 2
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" ]]; then
  main "$@"
fi
