# Política de Seguridad (`SECURITY.md`)

## Versiones Soportadas

| Edición / Rama | Soporte de Seguridad |
| :--- | :---: |
| Segunda Edición (2026, rama `main`) | Sí |
| Primera Edición histórica (`fuente-2022/`, `v1.0`) | No (archivo histórico inmutable) |

## Modelo de Seguridad del Pipeline (*Books as Code*)

Todo el flujo de compilación, renderizado gráfico y aseguramiento de calidad se ejecuta bajo la **Regla Cero** en contenedores Docker efímeros sin privilegios:

- `network_mode: none` en tiempo de ejecución, `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges:true` y usuario no-root validado (`QA_UID`/`QA_GID >= 1`).
- Volúmenes montados al mínimo privilegio (`:ro` sobre código y manuscrito; `:rw` acotado estrictamente a `build/`, `diagramas/`, `plantillas/` solo bajo `./scripts/editorial.sh plantilla`, y `.agents/.cache/coverage/`).
- Rasterización de archivos `.svg` mediante `rsvg-convert` sin motor JavaScript, validación estricta anti-XSS/XXE (`scripts/render-mermaid.mjs`, `scripts/validate-editorial.py` con `pyexpat` *fail-closed*) y dependencias fijadas (`@sha256` en imágenes base, versiones exactas `apk`/`apt` y `package-lock.json`).
- Escaneo automatizado en `.github/workflows/ci.yml` con Trivy (`config` + `fs`), Hadolint y Gitleaks.

## Reporte de Vulnerabilidades

Si detectas una vulnerabilidad en el pipeline de compilación, los scripts, los Dockerfiles o los flujos de CI/CD:

1. **No abras un issue público** con detalles explotables.
2. Utiliza la pestaña **Security → Advisories → Report a vulnerability** del repositorio en GitHub (`https://github.com/sinfallas/libro-ti/security/advisories`) o escribe directamente a `sinfallas@gmail.com` indicando archivo, líneas afectadas y pasos de reproducción.
3. El acuse de recibo se atenderá a la brevedad posible para validar, corregir y publicar un ajuste verificado con prueba de regresión en `test/integration.sh`.
