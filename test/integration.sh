#!/usr/bin/env bash
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesus A. Palencia S.
# Suite real de integracion E2E y aserciones negativas de seguridad (contenedores hermanos serializados, sin DinD).

set -euo pipefail

export COMPOSE_PARALLEL_LIMIT=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${REPO_ROOT}/docker-compose.qa.yml"
EDITORIAL_SH="${REPO_ROOT}/scripts/editorial.sh"
QA_UID="${QA_UID:-$(id -u)}"
QA_GID="${QA_GID:-$(id -g)}"

export QA_UID QA_GID

SANDBOX="$(mktemp -d /tmp/libro-ti-e2e-XXXXXX)"
cleanup() {
  rm -rf "${SANDBOX}"
}
trap cleanup EXIT

pass() {
  printf "  [PASS] %s\n" "$1"
}

fail() {
  printf "  [FAIL] %s\n" "$1" >&2
  exit 1
}

assert_fails() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "${desc} (se esperaba fallo pero retorno 0)"
  fi
  pass "${desc}"
}

echo "=== [E2E 1/6] Validacion de manifiesto Compose y construccion determinista ==="
docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" config -q
pass "docker compose config valido"

"${EDITORIAL_SH}" build-images >/dev/null
pass "build-images (editorial + diagramas) construido"

"${EDITORIAL_SH}" check-tools >/dev/null
pass "check-tools dentro del contenedor editorial retorna 0"

echo "=== [E2E 2/6] Aserciones negativas de seguridad sobre editorial.sh (SEG-03) ==="
assert_fails "Rechaza QA_UID=0" env QA_UID=0 "${EDITORIAL_SH}" check-tools
assert_fails "Rechaza clean BUILD_DIR=fuente-2022" "${EDITORIAL_SH}" clean BUILD_DIR=fuente-2022
assert_fails "Rechaza odt SHELL=/bin/sh" "${EDITORIAL_SH}" odt SHELL=/bin/sh
assert_fails "Rechaza pdf SHELL=/bin/sh" "${EDITORIAL_SH}" pdf SHELL=/bin/sh
assert_fails "Rechaza pandoc -o fuera de build/" "${EDITORIAL_SH}" pandoc -o escape.odt manuscrito/00-preliminares.md
assert_fails "Rechaza comando vacio ''" "${EDITORIAL_SH}" ""

echo "=== [E2E 3/6] Renderizador real .mmd/.svg (300 DPI + pHYs + cache SHA-256) ==="
DIAG_SANDBOX="${SANDBOX}/diagramas"
mkdir -p "${DIAG_SANDBOX}"
cat >"${DIAG_SANDBOX}/ok-test.mmd" <<'EOF'
flowchart LR
  A["Entrada Real"] --> B["Salida 300 DPI"]
EOF
cat >"${DIAG_SANDBOX}/cover-test.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 600" width="900" height="600">
  <rect width="900" height="600" fill="#0b2e2c"/>
  <text x="450" y="300" text-anchor="middle" fill="#ffffff" font-size="48">TEST</text>
</svg>
EOF

DIAGRAMAS_IMAGE_TAG="libro-ti/diagramas:1.52.0-$(cat "${REPO_ROOT}/Dockerfile.diagramas" "${REPO_ROOT}/scripts/render-mermaid.mjs" "${REPO_ROOT}/scripts/renderer/package-lock.json" | sha256sum | cut -c1-8)"
EDITORIAL_IMAGE_TAG="libro-ti/editorial:3.6.4-$(sha256sum "${REPO_ROOT}/Dockerfile.editorial" | cut -c1-8)"
export DIAGRAMAS_IMAGE="${DIAGRAMAS_IMAGE_TAG}"
export EDITORIAL_IMAGE="${EDITORIAL_IMAGE_TAG}"

DIAGRAMAS_HOST_DIR="${DIAG_SANDBOX}" docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas >/dev/null

docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" \
  -v "${DIAG_SANDBOX}:/tmp/diag:ro" qa-lint \
  python3 -c '
import pathlib, sys
sys.path.insert(0, "/app/scripts")
import importlib.util
spec = importlib.util.spec_from_file_location("ve", "/app/scripts/validate-editorial.py")
ve = importlib.util.module_from_spec(spec); spec.loader.exec_module(ve)
for name in ("ok-test.png", "cover-test.png"):
    info = ve.inspect_png(pathlib.Path("/tmp/diag") / name)
    assert info["width"] >= 1800, f"{name} ancho insuficiente: {info}"
    assert info["phys"] == (11811, 11811, 1), f"{name} sin pHYs 300 DPI: {info}"
    assert not info["meta_chunks"], f"{name} con metadatos: {info}"
print("PNG_OK")
' >/dev/null
pass "Render real .mmd (Chromium) y .svg (rsvg-convert): >= 1800 px, pHYs 300 DPI, 0 metadatos"

# Segunda ejecucion debe acertar cache SHA-256
cache_out="$(DIAGRAMAS_HOST_DIR="${DIAG_SANDBOX}" docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas)"
[[ "${cache_out}" == *"SHA-256 verificado"* ]] || fail "No se activo la cache SHA-256 en segunda ejecucion"
pass "Cache incremental verificada por SHA-256"

# Corromper PNG con mtime mas reciente debe forzar regeneracion
printf "corrupto" >"${DIAG_SANDBOX}/ok-test.png"
DIAGRAMAS_HOST_DIR="${DIAG_SANDBOX}" docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas >/dev/null
head -c 8 "${DIAG_SANDBOX}/ok-test.png" | od -An -tx1 | grep -q "89 50 4e 47" || fail "No regenero PNG corrupto"
pass "Deteccion de manipulacion de PNG por SHA-256 (inmune a mtime)"

echo "=== [E2E 4/6] Aserciones negativas sobre diagramas (SEG-01, SEG-08, QA-03) ==="
BAD_SVG_DIR="${SANDBOX}/bad-svg"
mkdir -p "${BAD_SVG_DIR}"
printf '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>\n' >"${BAD_SVG_DIR}/evil.svg"
assert_fails "Bloquea <script> en SVG" env DIAGRAMAS_HOST_DIR="${BAD_SVG_DIR}" \
  docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas
[ ! -f "${BAD_SVG_DIR}/evil.png" ] || fail "Se genero PNG para SVG con <script>"

rm -f "${BAD_SVG_DIR}/evil.svg"
printf '<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"><rect width="10" height="10"/></svg>\n' >"${BAD_SVG_DIR}/onload.svg"
assert_fails "Bloquea atributo onload en SVG" env DIAGRAMAS_HOST_DIR="${BAD_SVG_DIR}" \
  docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas

SYM_DIR="${SANDBOX}/sym-dir"
mkdir -p "${SYM_DIR}"
ln -s "${DIAG_SANDBOX}/ok-test.mmd" "${SYM_DIR}/enlace.mmd"
assert_fails "Bloquea symlinks en diagramas/" env DIAGRAMAS_HOST_DIR="${SYM_DIR}" \
  docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas

BAD_MMD_DIR="${SANDBOX}/bad-mmd"
mkdir -p "${BAD_MMD_DIR}"
printf 'flowchart LR\n  A -->>\n' >"${BAD_MMD_DIR}/roto.mmd"
assert_fails "Rechaza sintaxis Mermaid invalida" env DIAGRAMAS_HOST_DIR="${BAD_MMD_DIR}" \
  docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" run --rm -T -u "${QA_UID}:${QA_GID}" diagramas diagramas
! compgen -G "${BAD_MMD_DIR}/*.tmp" >/dev/null || fail "Quedaron archivos .tmp huerfanos tras fallo"
pass "Cero residuos .tmp tras fallo de renderizado"

echo "=== [E2E 5/6] Compilacion negativa ODT (imagen inexistente falla duro por --fail-if-warnings) ==="
BAD_MAN="${SANDBOX}/bad-manuscrito"
BAD_BUILD="${SANDBOX}/bad-build"
mkdir -p "${BAD_MAN}" "${BAD_BUILD}"
cat >"${BAD_MAN}/00-preliminares.md" <<'EOF'
---
title: "Prueba"
author: "QA"
date: "2026"
lang: "es"
rights: "CC BY-SA 4.0"
---

# Preliminares

![Faltante](../diagramas/inexistente.png)
EOF

assert_fails "Falla duro ante imagen inexistente en Pandoc (--fail-if-warnings)" \
  env EDITORIAL_MANUSCRITO_HOST="${BAD_MAN}" EDITORIAL_BUILD_HOST="${BAD_BUILD}" \
  docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" editorial make odt

echo "=== [E2E 6/6] Compilacion real completa de los 22 capitulos (ODT + PDF Digital + Imprenta + EPUB 3 + Muestra) ==="
FULL_BUILD="${SANDBOX}/full-build"
mkdir -p "${FULL_BUILD}"
EDITORIAL_BUILD_HOST="${FULL_BUILD}" docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" editorial make all pdf-muestra >/dev/null

[ -s "${FULL_BUILD}/Fundamentos_de_TI_2ed.odt" ] || fail "No se genero el ODT completo"
[ -s "${FULL_BUILD}/Fundamentos_de_TI_2ed.pdf" ] || fail "No se genero el PDF Digital completo"
[ -s "${FULL_BUILD}/Fundamentos_de_TI_2ed_imprenta.pdf" ] || fail "No se genero el PDF Imprenta completo"
[ -s "${FULL_BUILD}/Fundamentos_de_TI_2ed_muestra.pdf" ] || fail "No se genero el PDF de muestra"
[ -s "${FULL_BUILD}/Fundamentos_de_TI_2ed.epub" ] || fail "No se genero el EPUB 3 completo"
! compgen -G "${FULL_BUILD}/.*.tmp.*" >/dev/null || fail "Quedaron archivos temporales huerfanos en build/"

docker compose --project-directory "${REPO_ROOT}" -f "${COMPOSE_FILE}" \
  run --rm -T -u "${QA_UID}:${QA_GID}" \
  -v "${FULL_BUILD}:/tmp/full-build:ro" qa-lint \
  python3 -c '
import importlib.util, pathlib, re, zipfile
spec = importlib.util.spec_from_file_location("ve", "/app/scripts/validate-editorial.py")
ve = importlib.util.module_from_spec(spec); spec.loader.exec_module(ve)

odt = pathlib.Path("/tmp/full-build/Fundamentos_de_TI_2ed.odt")
with zipfile.ZipFile(odt) as z:
    pics = [n for n in z.namelist() if n.startswith("Pictures/") and not n.endswith("/")]
    assert len(pics) == 18, f"Se esperaban 18 imagenes, hay {len(pics)}"
    content = z.read("content.xml").decode("utf-8")
    assert "outline-level=\"3\"" in content, "Falta TOC nivel 3"
    assert "Proyectos.Perfil B:" not in content, "Texto pegado por <br/> aun presente"
    assert "focalizadas:1)" not in content, "Texto pegado por <br/> aun presente"

pdf_dig = pathlib.Path("/tmp/full-build/Fundamentos_de_TI_2ed.pdf")
pdf_prt = pathlib.Path("/tmp/full-build/Fundamentos_de_TI_2ed_imprenta.pdf")
pdf_smp = pathlib.Path("/tmp/full-build/Fundamentos_de_TI_2ed_muestra.pdf")
epub = pathlib.Path("/tmp/full-build/Fundamentos_de_TI_2ed.epub")
assert ve.validate_pdf_file(pdf_dig, min_pages=150) == [], "PDF digital invalido"
assert ve.validate_pdf_file(pdf_prt, min_pages=150) == [], "PDF imprenta invalido"
assert ve.validate_pdf_file(pdf_smp, min_pages=10) == [], "PDF muestra invalido"
assert ve.validate_epub_file(epub, require_media=True) == [], "EPUB 3 invalido"
dig_pages = len(ve.PDF_PAGE_RE.findall(pdf_dig.read_bytes()))
prt_pages = len(ve.PDF_PAGE_RE.findall(pdf_prt.read_bytes()))
assert prt_pages > dig_pages, f"Imprenta ({prt_pages}) deberia superar a Digital ({dig_pages}) por imposicion recto/verso"
print(f"FULL_ALL_OK (digital={dig_pages}p, imprenta={prt_pages}p)")
' >/dev/null
pass "Compilacion E2E completa validada (ODT + PDF Digital/Imprenta/Muestra + EPUB 3, 0 warnings, 0 temporales)"

echo "=== TODAS LAS PRUEBAS E2E DE INTEGRACION PASARON ==="
