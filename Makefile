# SPDX-License-Identifier: CC-BY-SA-4.0
# Makefile — Fundamentos de TI (2.ª Edición, 2026) — Books as Code + QA-11X
# Autor: Jesús A. Palencia S. | Licencia: CC BY-SA 4.0

SHELL := /bin/sh
.DELETE_ON_ERROR:

PANDOC ?= pandoc
TYPST ?= typst
PYTHON ?= python3
VALIDATOR ?= scripts/validate-editorial.py
COMPOSE_FILE ?= docker-compose.qa.yml
QA_UID ?= $(shell id -u)
QA_GID ?= $(shell id -g)
BATS_TARGETS ?=
KCOV_PARSE_DIR ?= scripts
KCOV_INCLUDE_PATH ?= scripts
KCOV_EXCLUDE_EXTRA ?=
export COMPOSE_PARALLEL_LIMIT := 1
export QA_UID QA_GID

MANUSCRITO_DIR ?= manuscrito
BUILD_DIR ?= build
PLANTILLAS_DIR ?= plantillas

REF_DOC ?= $(PLANTILLAS_DIR)/referencia.odt
TYPST_TEMPLATE ?= $(PLANTILLAS_DIR)/libro-6x9.typ
TYPST_FILTER ?= $(PLANTILLAS_DIR)/editorial-typst.lua
EPUB_CSS ?= $(PLANTILLAS_DIR)/epub.css
EPUB_FILTER ?= $(PLANTILLAS_DIR)/editorial-epub.lua
EPUB_COVER ?= diagramas/00-portada-2026.png
OUT_ODT ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed.odt
OUT_PDF_DIGITAL ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed.pdf
OUT_PDF_PRINT ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed_imprenta.pdf
OUT_PDF_SAMPLE ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed_muestra.pdf
OUT_EPUB ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed.epub
SAMPLE_CHAPTERS ?= $(MANUSCRITO_DIR)/00-preliminares.md $(MANUSCRITO_DIR)/01-choque-idiomas-negocio-ti.md
RESOURCE_PATH ?= $(MANUSCRITO_DIR)

PANDOC_FLAGS := \
	--from=markdown \
	--to=odt \
	--standalone \
	--fail-if-warnings \
	--metadata=lang:es \
	--toc \
	--toc-depth=3 \
	--reference-doc="$(REF_DOC)" \
	--resource-path="$(RESOURCE_PATH)"

PANDOC_TYPST_FLAGS := \
	--from=markdown+autolink_bare_uris+task_lists \
	--to=typst \
	--standalone \
	--fail-if-warnings \
	--metadata=lang:es \
	--lua-filter="$(TYPST_FILTER)" \
	--template="$(TYPST_TEMPLATE)" \
	--resource-path="$(RESOURCE_PATH)"

PANDOC_EPUB_FLAGS := \
	--from=markdown+autolink_bare_uris+task_lists \
	--to=epub3 \
	--standalone \
	--fail-if-warnings \
	--metadata=lang:es \
	--toc \
	--toc-depth=3 \
	--split-level=2 \
	--epub-cover-image="$(EPUB_COVER)" \
	--css="$(EPUB_CSS)" \
	--lua-filter="$(EPUB_FILTER)" \
	--resource-path="$(RESOURCE_PATH)"

.PHONY: all odt pdf pdf-digital pdf-imprenta pdf-muestra epub plantilla plantilla-generate clean check-tools help \
	qa-lint qa-unit qa-integration qa-all qa-clean

all: odt pdf epub

help:
	@echo "Comandos disponibles (Books as Code — Fundamentos de TI 2.ª Ed.):"
	@echo "  ./scripts/editorial.sh build-images     Construye imagenes Docker no-root (editorial + diagramas)"
	@echo "  ./scripts/editorial.sh diagramas        Renderiza diagramas/*.mmd y *.svg a PNG 300 DPI"
	@echo "  ./scripts/editorial.sh plantilla        Verifica o regenera explicitamente $(REF_DOC)"
	@echo "  ./scripts/editorial.sh odt              Renderiza diagramas y compila $(MANUSCRITO_DIR)/*.md -> $(OUT_ODT)"
	@echo "  ./scripts/editorial.sh pdf              Compila PDF Digital y PDF Imprenta 6x9 (Typst)"
	@echo "  ./scripts/editorial.sh pdf-digital      Compila PDF Digital 6x9 -> $(OUT_PDF_DIGITAL)"
	@echo "  ./scripts/editorial.sh pdf-imprenta     Compila PDF Imprenta 6x9 KDP/Lulu -> $(OUT_PDF_PRINT)"
	@echo "  ./scripts/editorial.sh pdf-muestra      Compila PDF muestra gratuita (Preliminares + Cap. 1)"
	@echo "  ./scripts/editorial.sh epub             Compila eBook EPUB 3 -> $(OUT_EPUB)"
	@echo "  ./scripts/editorial.sh all              Compila ODT + PDF Digital + PDF Imprenta + EPUB 3"
	@echo "  ./scripts/editorial.sh clean            Limpia artefactos compilados en $(BUILD_DIR)/"
	@echo "  ./scripts/editorial.sh check-tools      Verifica herramientas obligatorias en el contenedor"
	@echo "  ./scripts/editorial.sh qa-all           Ejecuta qa-lint + qa-unit (kcov >= 95% + unittest)"
	@echo "  ./scripts/editorial.sh qa-integration   Ejecuta suite real E2E en Docker serializado"
	@echo "  Targets delegados: make qa-lint | qa-unit | qa-integration | qa-all | qa-clean"

# Valida plantillas/referencia.odt en modo solo lectura sin borrar ni sobrescribir el activo versionado.
plantilla:
	@set -eu; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio para validar $(REF_DOC)." >&2; exit 127; }; \
	if [ ! -s "$(REF_DOC)" ]; then \
		echo "ERROR: Falta la plantilla versionada '$(REF_DOC)'. Ejecuta './scripts/editorial.sh plantilla' para regenerarla explicitamente." >&2; \
		exit 1; \
	fi; \
	"$(PYTHON)" "$(VALIDATOR)" validate-odt "$(REF_DOC)" --check-styles || { \
		echo "ERROR: '$(REF_DOC)' fallo validacion ODF/XML. No se sobrescribe automaticamente; revisa o regenera con './scripts/editorial.sh plantilla'." >&2; \
		exit 1; \
	}; \
	echo "Plantilla ODT verificada: $(REF_DOC)"

# Regeneracion explicita invocada unicamente por './scripts/editorial.sh plantilla' (con plantillas/:rw).
plantilla-generate:
	@set -eu; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio." >&2; exit 127; }; \
	command -v "$(PANDOC)" >/dev/null 2>&1 || { echo "ERROR: '$(PANDOC)' es obligatorio." >&2; exit 127; }; \
	if [ -s "$(REF_DOC)" ] && "$(PYTHON)" "$(VALIDATOR)" validate-odt "$(REF_DOC)" --check-styles; then \
		echo "Plantilla ODT vigente y valida: $(REF_DOC)"; \
		exit 0; \
	fi; \
	mkdir -p "$(PLANTILLAS_DIR)"; \
	tmp_ref="$$(mktemp "$(PLANTILLAS_DIR)/.referencia.tmp.XXXXXX")"; \
	trap 'rm -f "$$tmp_ref"' EXIT; \
	echo "Generando plantilla base ODT en $(REF_DOC)..."; \
	"$(PANDOC)" --print-default-data-file reference.odt > "$$tmp_ref"; \
	"$(PYTHON)" "$(VALIDATOR)" validate-odt "$$tmp_ref" --check-styles; \
	mv "$$tmp_ref" "$(REF_DOC)"; \
	trap - EXIT; \
	echo "Plantilla ODT generada y validada: $(REF_DOC)"

odt:
	@set -eu; LC_ALL=C; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio para las guardas editoriales." >&2; exit 127; }; \
	command -v "$(PANDOC)" >/dev/null 2>&1 || { echo "ERROR: '$(PANDOC)' no esta disponible. Ejecuta via ./scripts/editorial.sh." >&2; exit 127; }; \
	set -- "$(MANUSCRITO_DIR)"/*.md; \
	if [ ! -e "$$1" ]; then \
		echo "ERROR: No se encontraron capitulos (*.md) en '$(MANUSCRITO_DIR)/' para compilar." >&2; \
		exit 2; \
	fi; \
	"$(PYTHON)" "$(VALIDATOR)" check-yaml "$$@"; \
	"$(MAKE)" --no-print-directory PLANTILLAS_DIR="$(PLANTILLAS_DIR)" REF_DOC="$(REF_DOC)" plantilla; \
	mkdir -p "$(BUILD_DIR)"; \
	tmp_odt="$$(mktemp "$(BUILD_DIR)/.odt.tmp.XXXXXX")"; \
	trap 'rm -f "$$tmp_odt"' EXIT; \
	echo "Compilando capitulos: $$* -> $(OUT_ODT)"; \
	"$(PANDOC)" $(PANDOC_FLAGS) -o "$$tmp_odt" "$$@"; \
	"$(PYTHON)" "$(VALIDATOR)" validate-odt "$$tmp_odt" --require-content --check-styles --expect-images "$(MANUSCRITO_DIR)"; \
	mv "$$tmp_odt" "$(OUT_ODT)"; \
	trap - EXIT; \
	echo "Compilacion completada: $(OUT_ODT)"

define build_pdf_variant
	@set -eu; LC_ALL=C; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio para las guardas editoriales." >&2; exit 127; }; \
	command -v "$(PANDOC)" >/dev/null 2>&1 || { echo "ERROR: '$(PANDOC)' no esta disponible. Ejecuta via ./scripts/editorial.sh." >&2; exit 127; }; \
	command -v "$(TYPST)" >/dev/null 2>&1 || { echo "ERROR: '$(TYPST)' no esta disponible. Reconstruye la imagen con './scripts/editorial.sh build-image'." >&2; exit 127; }; \
	[ -s "$(TYPST_TEMPLATE)" ] || { echo "ERROR: Falta la plantilla Typst '$(TYPST_TEMPLATE)'." >&2; exit 1; }; \
	[ -s "$(TYPST_FILTER)" ] || { echo "ERROR: Falta el filtro Lua '$(TYPST_FILTER)'." >&2; exit 1; }; \
	set -- "$(MANUSCRITO_DIR)"/*.md; \
	if [ ! -e "$$1" ]; then \
		echo "ERROR: No se encontraron capitulos (*.md) en '$(MANUSCRITO_DIR)/' para compilar." >&2; \
		exit 2; \
	fi; \
	"$(PYTHON)" "$(VALIDATOR)" check-yaml "$$@"; \
	mkdir -p "$(BUILD_DIR)"; \
	tmp_typ="$$(mktemp "$(BUILD_DIR)/.typ.tmp.XXXXXX")"; \
	tmp_pdf="$$(mktemp "$(BUILD_DIR)/.pdf.tmp.XXXXXX")"; \
	trap 'rm -f "$$tmp_typ" "$$tmp_pdf"' EXIT; \
	echo "Maquetando PDF ($(1)): $$* -> $(2)"; \
	"$(PANDOC)" $(PANDOC_TYPST_FLAGS) --metadata=edition-mode:$(1) -o "$$tmp_typ" "$$@"; \
	"$(TYPST)" compile --format pdf --root . "$$tmp_typ" "$$tmp_pdf"; \
	"$(PYTHON)" "$(VALIDATOR)" validate-pdf "$$tmp_pdf" --min-pages 2; \
	mv "$$tmp_pdf" "$(2)"; \
	rm -f "$$tmp_typ"; \
	trap - EXIT; \
	echo "PDF ($(1)) completado y validado: $(2)"
endef

pdf-digital:
	$(call build_pdf_variant,digital,$(OUT_PDF_DIGITAL))

pdf-imprenta:
	$(call build_pdf_variant,print,$(OUT_PDF_PRINT))

pdf: pdf-digital pdf-imprenta

pdf-muestra:
	@set -eu; LC_ALL=C; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio." >&2; exit 127; }; \
	command -v "$(PANDOC)" >/dev/null 2>&1 || { echo "ERROR: '$(PANDOC)' no esta disponible." >&2; exit 127; }; \
	command -v "$(TYPST)" >/dev/null 2>&1 || { echo "ERROR: '$(TYPST)' no esta disponible." >&2; exit 127; }; \
	[ -s "$(TYPST_TEMPLATE)" ] || { echo "ERROR: Falta la plantilla Typst '$(TYPST_TEMPLATE)'." >&2; exit 1; }; \
	[ -s "$(TYPST_FILTER)" ] || { echo "ERROR: Falta el filtro Lua '$(TYPST_FILTER)'." >&2; exit 1; }; \
	set -- $(SAMPLE_CHAPTERS); \
	for f in "$$@"; do \
		[ -s "$$f" ] || { echo "ERROR: Falta capitulo de muestra '$$f'." >&2; exit 2; }; \
	done; \
	"$(PYTHON)" "$(VALIDATOR)" check-yaml "$$@"; \
	mkdir -p "$(BUILD_DIR)"; \
	tmp_typ="$$(mktemp "$(BUILD_DIR)/.typ.tmp.XXXXXX")"; \
	tmp_pdf="$$(mktemp "$(BUILD_DIR)/.pdf.tmp.XXXXXX")"; \
	trap 'rm -f "$$tmp_typ" "$$tmp_pdf"' EXIT; \
	echo "Maquetando PDF de muestra (digital): $$* -> $(OUT_PDF_SAMPLE)"; \
	"$(PANDOC)" $(PANDOC_TYPST_FLAGS) --metadata=edition-mode:digital --metadata=sample-edition:true -o "$$tmp_typ" "$$@"; \
	"$(TYPST)" compile --format pdf --root . "$$tmp_typ" "$$tmp_pdf"; \
	"$(PYTHON)" "$(VALIDATOR)" validate-pdf "$$tmp_pdf" --min-pages 10; \
	mv "$$tmp_pdf" "$(OUT_PDF_SAMPLE)"; \
	rm -f "$$tmp_typ"; \
	trap - EXIT; \
	echo "PDF de muestra completado y validado: $(OUT_PDF_SAMPLE)"

epub:
	@set -eu; LC_ALL=C; \
	command -v "$(PYTHON)" >/dev/null 2>&1 || { echo "ERROR: '$(PYTHON)' es obligatorio." >&2; exit 127; }; \
	command -v "$(PANDOC)" >/dev/null 2>&1 || { echo "ERROR: '$(PANDOC)' no esta disponible." >&2; exit 127; }; \
	[ -s "$(EPUB_CSS)" ] || { echo "ERROR: Falta la hoja de estilos '$(EPUB_CSS)'." >&2; exit 1; }; \
	[ -s "$(EPUB_FILTER)" ] || { echo "ERROR: Falta el filtro Lua '$(EPUB_FILTER)'." >&2; exit 1; }; \
	[ -s "$(EPUB_COVER)" ] || { echo "ERROR: Falta la portada EPUB '$(EPUB_COVER)'." >&2; exit 1; }; \
	set -- "$(MANUSCRITO_DIR)"/*.md; \
	if [ ! -e "$$1" ]; then \
		echo "ERROR: No se encontraron capitulos (*.md) en '$(MANUSCRITO_DIR)/' para compilar." >&2; exit 2; \
	fi; \
	"$(PYTHON)" "$(VALIDATOR)" check-yaml "$$@"; \
	mkdir -p "$(BUILD_DIR)"; \
	tmp_epub="$$(mktemp "$(BUILD_DIR)/.epub.tmp.XXXXXX")"; \
	trap 'rm -f "$$tmp_epub"' EXIT; \
	echo "Compilando eBook EPUB 3: $$* -> $(OUT_EPUB)"; \
	"$(PANDOC)" $(PANDOC_EPUB_FLAGS) -o "$$tmp_epub" "$$@"; \
	"$(PYTHON)" "$(VALIDATOR)" validate-epub "$$tmp_epub" --require-media; \
	mv "$$tmp_epub" "$(OUT_EPUB)"; \
	trap - EXIT; \
	echo "EPUB 3 completado y validado: $(OUT_EPUB)"

clean:
	@mkdir -p "$(BUILD_DIR)"
	rm -f "$(BUILD_DIR)"/*.odt "$(BUILD_DIR)"/*.pdf "$(BUILD_DIR)"/*.epub "$(BUILD_DIR)"/*.tmp \
		"$(BUILD_DIR)"/.odt.tmp.* "$(BUILD_DIR)"/.typ.tmp.* "$(BUILD_DIR)"/.pdf.tmp.* "$(BUILD_DIR)"/.epub.tmp.*
	@echo "Artefactos limpiados en $(BUILD_DIR)/."

check-tools:
	@set -eu; missing=0; \
	for tool in pandoc typst make python3 sh; do \
		if command -v "$$tool" >/dev/null 2>&1; then \
			printf "  [OK]      %-12s -> %s\n" "$$tool" "$$(command -v "$$tool")"; \
		else \
			printf "  [FALTA]   %-12s\n" "$$tool" >&2; \
			missing=1; \
		fi; \
	done; \
	exit "$$missing"

# Targets QA-11X compatibles con run_ephemeral_qa (Regla Cero sin make en host) y sin logica duplicada
qa-lint:
	@docker compose --project-directory "$(CURDIR)" -f "$(COMPOSE_FILE)" run --rm -T -u "$(QA_UID):$(QA_GID)" qa-lint bash -c 'set -euo pipefail; mapfile -d "" files < <(find scripts test -type f -name "*.sh" -print0); if [ "$${#files[@]}" -gt 0 ]; then shellcheck -x "$${files[@]}" && shfmt -i 2 -ci -d "$${files[@]}"; fi; python3 -m py_compile scripts/validate-editorial.py test/test_validate_editorial.py; python3 scripts/validate-editorial.py lint-manuscrito manuscrito --repo-root .'
	@docker compose --project-directory "$(CURDIR)" -f "$(COMPOSE_FILE)" run --rm -T -u "$(QA_UID):$(QA_GID)" qa-js-lint --check /workspace/render-mermaid.mjs

qa-unit:
	@docker compose --project-directory "$(CURDIR)" -f "$(COMPOSE_FILE)" run --rm -T -u "$(QA_UID):$(QA_GID)" -e _USER=qa -e QA_BATS_TARGETS="$(BATS_TARGETS)" -e QA_KCOV_PARSE_DIR="$(KCOV_PARSE_DIR)" -e QA_KCOV_INCLUDE_PATH="$(KCOV_INCLUDE_PATH)" -e QA_KCOV_EXCLUDE_EXTRA="$(KCOV_EXCLUDE_EXTRA)" qa-bash bash scripts/qa-unit-runner.sh

qa-integration:
	@./scripts/editorial.sh qa-integration

qa-all: qa-lint qa-unit

qa-clean:
	@docker compose --project-directory "$(CURDIR)" -f "$(COMPOSE_FILE)" down -v
