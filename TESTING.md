# Aseguramiento de Calidad y Compilación en Contenedores (QA-11X)

Este proyecto editorial (*Books as Code*) cumple la **Regla Cero del estándar QA-11X**: ni `make`, ni `pandoc`, ni `node`, ni los linters o suites de prueba requieren instalación en la máquina anfitriona; toda ejecución ocurre dentro de contenedores Docker efímeros, sin privilegios (`cap_drop: [ALL]`, `no-new-privileges:true`, usuario no-root validado `^[1-9][0-9]*$`, `read_only: true` y `network_mode: none`) con volúmenes acotados al mínimo privilegio.

## 1. Servicios en `docker-compose.qa.yml`

| Servicio | Imagen / Construcción | Aislamiento y Volúmenes | Propósito |
| :--- | :--- | :--- | :--- |
| `editorial` | `Dockerfile.editorial` (`pandoc/typst:3.6.4@sha256:3b488a...` + `font-inter`, `font-jetbrains-mono`, `font-liberation`, `make=4.4.1-r2`, `python3=3.12.16-r0`, `USER 10001`) | `read_only: true`, `/tmp` `noexec`, entradas `:ro` (sin `.git/` ni `fuente-2022/`), solo `build/:rw` | Compilación `make odt`, `make pdf` (`pdf-digital` + `pdf-imprenta` 6"×9" Typst) y `make all`, validación ODF/PDF, `clean` y `check-tools`. |
| `editorial-plantilla` | `Dockerfile.editorial` | `read_only: true`, `/tmp` `noexec`, `Makefile`/`scripts` `:ro`, solo `plantillas/:rw` | Regeneración explícita de `plantillas/referencia.odt` vía `./scripts/editorial.sh plantilla`. |
| `diagramas` | `Dockerfile.diagramas` (`playwright:v1.52.0-noble@sha256:a02150...` + `librsvg2-bin` + `npm ci --ignore-scripts` bajo `USER pwuser`) | `read_only: true`, `/tmp` `noexec`, script empaquetado en imagen, solo `diagramas/:rw` | Render offline de `.mmd` (Mermaid + Chromium) y `.svg` (`rsvg-convert` sin JS) a PNG 300 DPI (`pHYs`) con caché SHA-256. |
| `pandoc` | `pandoc/core:3.6.4@sha256:5b8a29...` | `read_only: true`, `/tmp` `noexec`, entradas `:ro`, solo `build/:rw` | Invocación directa y aislada de `pandoc` con salidas `-o` confinadas a `build/`. |
| `qa-lint` | `sinfallas/base-bash-qa:latest@sha256:9aa9af...` | `read_only: true`, `/tmp` `noexec`, `.:/app:ro` | `ShellCheck -x`, `shfmt -i 2 -ci -d`, `py_compile` y linter editorial `scripts/validate-editorial.py lint-manuscrito`. |
| `qa-js-lint` | `playwright:v1.52.0-noble@sha256:a02150...` | `read_only: true`, `/tmp` `noexec`, `render-mermaid.mjs:ro` | Verificación de sintaxis `node --check` sobre `scripts/render-mermaid.mjs`. |
| `qa-bash` | `sinfallas/base-bash-qa:latest@sha256:9aa9af...` | `read_only: true`, `/tmp` `nosuid,nodev` (sin `noexec` por `bats-mock`/`kcov`), `.:/app:ro` + `.agents/.cache/coverage:rw` | Pruebas unitarias BATS + `kcov >= 95.0%` (`scripts/qa-unit-runner.sh`) y `unittest` Python (`test/test_validate_editorial.py`). |

## 2. Orquestador Único (`./scripts/editorial.sh`)

`scripts/editorial.sh` es la única fuente de verdad host-side (`Makefile` conserva únicamente targets *container-side* y delega `qa-*` 1:1 a `./scripts/editorial.sh`):

```bash
# Construir imágenes locales deterministas (etiquetadas con hash de Dockerfile/lockfile)
./scripts/editorial.sh build-images
./scripts/editorial.sh build-image
./scripts/editorial.sh build-diagramas

# Renderizar diagramas (.mmd y .svg -> PNG 300 DPI con pHYs y caché SHA-256)
./scripts/editorial.sh diagramas
./scripts/editorial.sh diagramas --force

# Verificar o regenerar explícitamente plantillas/referencia.odt
./scripts/editorial.sh plantilla

# Compilar manuscrito completo: ODT, PDF Digital/Imprenta/Muestra 6"×9", EPUB 3 o todo a la vez
./scripts/editorial.sh odt
./scripts/editorial.sh pdf
./scripts/editorial.sh pdf-digital
./scripts/editorial.sh pdf-imprenta
./scripts/editorial.sh pdf-muestra
./scripts/editorial.sh epub
./scripts/editorial.sh all

# Verificar herramientas obligatorias y limpiar build/
./scripts/editorial.sh check-tools
./scripts/editorial.sh clean

# Invocar pandoc directamente (salidas -o confinadas a build/)
./scripts/editorial.sh pandoc --version

# Pirámide QA-11X completa
./scripts/editorial.sh qa-lint
./scripts/editorial.sh qa-unit
./scripts/editorial.sh qa-integration
./scripts/editorial.sh qa-all
./scripts/editorial.sh qa-clean
```

## 3. Pirámide de Verificación Real (Local y CI en `.github/workflows/ci.yml`)

- **L1 Análisis Estático (`qa-lint`):** `ShellCheck -x` + `shfmt -i 2 -ci -d` sobre `scripts/*.sh` y `test/*.sh`, `python3 -m py_compile`, `node --check` sobre `scripts/render-mermaid.mjs`, y validación editorial automatizada (`scripts/validate-editorial.py lint-manuscrito`) cubriendo todas las reglas de `.agents/skills/estilo-autor/SKILL.md` (YAML/`---` CommonMark, jerarquía `H1..H4`, 4 bloques, prohibición de HTML crudo `<br/>`, tablas `<= 5` cols, cero `TODO`/`TBD`/muletillas, rutas relativas de imágenes, PNG 300 DPI/`pHYs` sin metadatos y glosario).
- **L2 Seguridad SCA / IaC / Secretos (CI `.github/workflows/ci.yml`):** Escaneo automatizado con **Trivy** (`config` + `fs`), **Hadolint** sobre ambos Dockerfiles y **Gitleaks** sobre el repositorio.
- **L3 Pruebas Unitarias y Cobertura (`qa-unit`):** Suite BATS (`test/editorial.bats` + `test/qa_unit_runner.bats`) bajo `kcov` rootless exigiendo **`>= 95.0%`** con sanitización XML *fail-closed* contra `<!ENTITY` y escritura atómica en `.agents/.cache/coverage/bash.xml`, más suite unitaria Python (`test/test_validate_editorial.py`).
- **L4 Integración Real E2E (`qa-integration` — `test/integration.sh`):** Orquestada desde host/CI mediante contenedores hermanos serializados (`COMPOSE_PARALLEL_LIMIT=1`) sobre directorios temporales aislados (sin DinD ni `docker.sock` dentro de `qa-bash`). Verifica `docker compose config`, renderizado real `.mmd`/`.svg` (`>= 1800 px`, `pHYs` 300 DPI, caché SHA-256), compilación real completa (`make all`: ODT + PDF Digital + PDF Imprenta 6"×9", verificando XML, estilos, `Pictures/`, firmas `%PDF-`/`%%EOF`, conteo de páginas y cero warnings de Pandoc/Typst), y **aserciones negativas de seguridad** (bloqueo de `<script>`/`on*` en SVG, symlinks en `diagramas/`, `QA_UID=0`, `clean BUILD_DIR=fuente-2022`, `odt`/`pdf SHELL=/bin/sh`, `pandoc -o` fuera de `build/`, payload XXE `<!ENTITY` y falla dura ante imagen faltante).
