# SPDX-License-Identifier: CC-BY-SA-4.0
# Makefile — Fundamentos de TI (2.ª Edición, 2026) — Books as Code + QA-11X
# Autor: Jesús A. Palencia S. | Licencia: CC BY-SA 4.0

SHELL := /bin/sh
.DELETE_ON_ERROR:

PANDOC ?= pandoc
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
OUT_ODT ?= $(BUILD_DIR)/Fundamentos_de_TI_2ed.odt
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

.PHONY: all odt plantilla plantilla-generate clean check-tools help \
	qa-lint qa-unit qa-integration qa-all qa-clean

all: odt

help:
	@echo "Comandos disponibles (Books as Code — Fundamentos de TI 2.ª Ed.):"
	@echo "  ./scripts/editorial.sh build-images     Construye imagenes Docker no-root (editorial + diagramas)"
	@echo "  ./scripts/editorial.sh diagramas        Renderiza diagramas/*.mmd y *.svg a PNG 300 DPI"
	@echo "  ./scripts/editorial.sh plantilla        Verifica o regenera explicitamente $(REF_DOC)"
	@echo "  ./scripts/editorial.sh odt              Renderiza diagramas y compila $(MANUSCRITO_DIR)/*.md -> $(OUT_ODT)"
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

clean:
	@mkdir -p "$(BUILD_DIR)"
	rm -f "$(BUILD_DIR)"/*.odt "$(BUILD_DIR)"/*.pdf "$(BUILD_DIR)"/*.epub "$(BUILD_DIR)"/*.tmp "$(BUILD_DIR)"/.odt.tmp.*
	@echo "Artefactos limpiados en $(BUILD_DIR)/."

check-tools:
	@set -eu; missing=0; \
	for tool in pandoc make python3 sh; do \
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
