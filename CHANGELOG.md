# Historial de Cambios (CHANGELOG)

Todos los cambios notables de **Fundamentos de TI: Un recorrido por las excentricidades de un entorno de TI** se documentan en este archivo.

## [Unreleased] — Endurecimiento Editorial, Seguridad y QA E2E (objetivo `v2.0.1`)

### Añadido
- **Pipeline editorial PDF 6"×9" en Typst (Digital + Imprenta KDP/Lulu):** Plantilla paramétrica `plantillas/libro-6x9.typ` y filtro Lua `plantillas/editorial-typst.lua` armonizados con la paleta esmeralda de la portada (`Libertinus Serif` 10,1 pt, `Inter`, `JetBrains Mono`), generando `build/Fundamentos_de_TI_2ed.pdf` (Digital, 178 págs., portada a sangre, enlaces clicables y flujo continuo sin páginas en blanco) y `build/Fundamentos_de_TI_2ed_imprenta.pdf` (Imprenta 6"×9", 195 págs., sin portada interior, márgenes en espejo e imposición recto/verso estricta).
- Sello vectorial CC BY-SA 4.0 armonizado en la página de Créditos de los PDFs, casillas vectoriales marcables `☐` en las 4 checklists del Capítulo 20, fichas operativas íntegras en los Capítulos 18–19, Glosario a 1 columna con sangría francesa y etiqueta *EN LA TRINCHERA* (60 entradas), y tablas con anchos de columna proporcionales automáticos.
- Subcomandos `./scripts/editorial.sh pdf`, `pdf-digital`, `pdf-imprenta`, `pdf-muestra` (muestra gratuita de 18 págs. para Leanpub: Preliminares + Parte I + Cap. 1) y `epub` (eBook **EPUB 3** estilizado con `plantillas/epub.css`, `plantillas/editorial-epub.lua`, soporte modo claro/oscuro, portada embebida sin duplicación y 60 insignias *En la trinchera* en Glosario), con `all` compilando ODT + ambos PDFs + EPUB 3, validación `validate-pdf` / `validate-epub` en `scripts/validate-editorial.py`, pruebas unitarias Python/BATS y verificación E2E completa en `test/integration.sh`.
- Suite real de integración E2E (`./scripts/editorial.sh qa-integration` / `test/integration.sh`) ejecutada con contenedores hermanos serializados sin DinD, validando render `.mmd`/`.svg`, compilación ODT y PDF real y aserciones negativas de seguridad.
- Validador editorial y estructural centralizado `scripts/validate-editorial.py` (parser CommonMark para cercas, validación tras YAML en `00-*`, parseo XML estricto, estilos ODF, auditoría de `Pictures/`, linter contractual de `SKILL.md` y sanitización *fail-closed* de cobertura XML) junto a su suite unitaria `test/test_validate_editorial.py`.
- Runner unificado `scripts/qa-unit-runner.sh` y su suite `test/qa_unit_runner.bats`, eliminando la duplicación entre `Makefile` y `scripts/editorial.sh`.
- Dependencias fijadas con lockfile en `scripts/renderer/package.json` y `scripts/renderer/package-lock.json` (`mermaid@11.17.2`, `playwright-core@1.52.0`, 0 vulnerabilidades en `npm audit`) y rasterización segura de `.svg` sin JavaScript mediante `rsvg-convert` (`librsvg2-bin`).
- Workflow CI completo en `.github/workflows/ci.yml` con acciones fijadas por SHA (`qa-lint`, Trivy, Hadolint, Gitleaks, `qa-unit` y `qa-integration`).
- Entradas de glosario para **GitOps**, **IDP** y **Repatriación Cloud** en `manuscrito/21-anexo-glosario-comentado.md` (elevando la cobertura a **60 términos**).
- Sello de licencia saneado sin metadatos `tEXt` en `diagramas/licencia.png`, desacoplando completamente la 2.ª edición de `fuente-2022/`.

### Cambiado
- **Calidad visual de diagramas (300 DPI reales):** `scripts/render-mermaid.mjs` activa `flowchart.useMaxWidth: false` con viewport dinámico, inyecta chunk PNG `pHYs` de 300 DPI (`11811 px/m`), valida cabecera/dimensiones/symlinks/timeouts y aplica caché incremental verificada por SHA-256 (`--force` opcional); los 16 diagramas pasan de `900 px` (~150 DPI) a `~2700–2900 px` reales.
- Corregida la inversión visual de `diagramas/01-bucle-desconfianza-negocio-ti.mmd`, desdoblados *Redes* y *Sistemas* en `diagramas/05-organigrama-8-dominios-y-pyme.mmd`, y renombrado `diagramas/14-flujo-gitops-idp.mmd` a `diagramas/14-flujo-entrega-gobernada.mmd`.
- Migradas las 18 referencias gráficas de `manuscrito/*.md` a rutas relativas portables (`../diagramas/<archivo>.png`) compatibles con GitHub y Pandoc (`RESOURCE_PATH ?= $(MANUSCRITO_DIR)` + `--fail-if-warnings`).
- Corregidas las 5 etiquetas HTML `<br/>` en `manuscrito/05-anatomia-departamento-ti-y-equipos.md:98-99` y los desajustes numéricos en los capítulos 8, 13, 14, 16 y 19.
- Actualizada `Dockerfile.editorial` sobre `pandoc/typst:3.6.4` fijado por digest SHA-256 con fuentes editoriales fijadas (`font-inter=4.1-r0`, `font-jetbrains-mono=2.304-r2`, `font-liberation=2.1.5-r2`) y `HEALTHCHECK` extendido a `typst`, manteniendo `plantillas/referencia.odt` intacta.
- Endurecidos `docker-compose.qa.yml` (volúmenes de mínimo privilegio `:ro`/`:rw`, desdoble de `qa-lint`/`qa-js-lint`/`qa-bash` con `read_only: true` y `tmpfs`, y digest vigente de `sinfallas/base-bash-qa`), `Dockerfile.editorial` (versiones `apk` fijadas), `Dockerfile.diagramas` (`npm ci --ignore-scripts` bajo `USER pwuser`, script empaquetado y `HEALTHCHECK` completo) y `.dockerignore`.
- Consolidado `scripts/editorial.sh` como único orquestador host-side (validación estricta de `QA_UID`/`QA_GID != 0`, lista blanca de overrides/argumentos, invalidación de imágenes por hash y `build-diagramas`/`build-images`), delegando `qa-*` desde `Makefile` y protegiendo `plantillas/referencia.odt` contra borrado automático.
- Reubicada la propuesta alternativa `portada-alternativa-trinchera-2026.{svg,png}` bajo `specs/propuestas/` y eliminados huérfanos (`DOCKER_PANDOC_IMAGE`, `unzip`, targets `docker-*`/`clean-cache`, `manuscrito/.gitkeep` y `diagramas/.gitkeep`).
- Sincronizados `README.md`, `TESTING.md`, `.agents/skills/estilo-autor/SKILL.md`, `specs/indice-maestro.md`, `specs/entrevistas-autor.md` y `.gitignore`.

## [2.0.0] — 2026-11-25 (Segunda Edición Base)

### Añadido
- Portada gráfica oficial de la 2.ª Edición (2026) como código vectorial editable en `diagramas/00-portada-2026.svg`, exportada a `diagramas/00-portada-2026.png` (`1800x2700 px`) e incrustada en `manuscrito/00-preliminares.md`, `README.md` y `build/Fundamentos_de_TI_2ed.odt`.
- Documentación principal en `README.md` y texto legal íntegro en `LICENSE` (`CC-BY-SA-4.0` reconocido automáticamente por GitHub).
- Manuscrito íntegro de la Segunda Edición (2026) en `manuscrito/00-preliminares.md` a `manuscrito/21-anexo-glosario-comentado.md` (22 archivos modulares: Preliminares, 20 Capítulos en 4 Partes y Glosario comentado inicial de 57 términos; ~52.200 palabras / **134 páginas reales en LibreOffice Writer**), co-escrito mediante entrevistas autorales registradas en `specs/entrevistas-autor.md`.
- Dieciséis diagramas técnicos en `diagramas/*.mmd` renderizados en contenedor offline (`Dockerfile.diagramas` + `scripts/render-mermaid.mjs`) e incrustados en `build/Fundamentos_de_TI_2ed.odt`.
- Arquitectura modular *Books as Code* (`manuscrito/`, `diagramas/`, `plantillas/`, `build/`, `specs/`, `fuente-2022/`).
- Skill editorial `.agents/skills/estilo-autor/SKILL.md` con reglas de voz autoral, estructura de 4 bloques, protocolo de micro-entrevistas e higiene Pandoc/ODT.
- Especificaciones editoriales en `specs/mapa-migracion-2022-2026.md`, `specs/indice-maestro.md` y `specs/entrevistas-autor.md`.
- Extracción íntegra de referencia en `fuente-2022/edicion-2022-base.md` y plantilla base `plantillas/referencia.odt` generada con Pandoc en contenedor.
- Entorno inicial efímero Docker sin root y aislado de red (`Dockerfile.editorial`, `docker-compose.qa.yml`, `scripts/editorial.sh`, `Makefile`, `TESTING.md` y suite BATS `test/editorial.bats`).

### Cambiado
- Limpieza del directorio raíz reubicando los artefactos históricos de la 1.ª edición (`Fundamentos de TI.pdf`, `perfiles.odt`, `perfiles.txt`, `kanban.txt`, `licencia.png`, `My project-1.png` y `changelog`) bajo `fuente-2022/` con verificación SHA-256.
- Ejecución determinista de `make` y `pandoc` (`pandoc/core:3.6.4` fijado por digest SHA-256) íntegramente dentro de contenedores Docker efímeros no-root.

## [1.0] — 2024-06-29 (1.ª Edición 2022)

### Añadido
- Publicación inicial en repositorio de la primera edición (2022) de *Fundamentos de TI: Un recorrido por las excentricidades de un entorno de TI* (PDF final, borradores ODT/TXT y recursos gráficos bajo licencia CC BY-SA 4.0).
