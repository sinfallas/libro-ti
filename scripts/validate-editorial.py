#!/usr/bin/env python3
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesús A. Palencia S.
"""Validador editorial, estructural ODF 1.2/1.3 y sanitizador de cobertura XML (QA-11X)."""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import struct
import sys
import uuid
import xml.parsers.expat as expat
import zipfile

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
DPI_300_PPM = 11811
MIN_DIAGRAM_WIDTH_PX = 1800
FORBIDDEN_PNG_META_CHUNKS = {b"tEXt", b"zTXt", b"iTXt"}

OPEN_FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
IMAGE_RE = re.compile(r"!\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
RAW_HTML_RE = re.compile(r"<(?:br|div|span|script|iframe|style|table|tr|td|th)\b[^>]*/?>", re.IGNORECASE)
TODO_RESIDUE_RE = re.compile(r"\b(?:TODO|TBD)\b|(?i:\[pendiente\])")
FORBIDDEN_FILLERS = (
    "en el vertiginoso panorama digital actual",
    "es crucial destacar",
    "sin lugar a dudas",
    "paradigma holístico",
    "sinergia transformadora",
)
REQUIRED_GLOSSARY_TERMS = (
    "GitOps",
    "IDP",
    "Repatriación Cloud",
    "Zero Trust",
    "DevSecOps",
    "FinOps",
    "LLMOps",
    "RAG",
    "OpenTelemetry",
)
PDF_SIGNATURE = b"%PDF-"
PDF_PAGE_RE = re.compile(rb"/Type\s*/Page(?![A-Za-z])")
PDF_PAGES_COUNT_RE = re.compile(rb"/Type\s*/Pages\b[^>]{0,200}/Count\s+(\d+)|/Count\s+(\d+)[^>]{0,200}/Type\s*/Pages\b")
MIN_PDF_BYTES = 1024
ODT_REQUIRED_STYLES = {"Heading_20_1", "Heading_20_2", "Heading_20_3", "Heading_20_4"}


def iter_markdown_lines(lines: list[str]):
    """Itera (lineno, line, in_fence, fence_event) siguiendo reglas CommonMark para cercas."""
    in_fence = False
    fence_char = ""
    fence_len = 0

    for idx, line in enumerate(lines, 1):
        if not in_fence:
            match = OPEN_FENCE_RE.match(line)
            if match:
                marker, info = match.group(1), match.group(2)
                # CommonMark: backtick info strings cannot contain backticks (prevents ```cmd``` inline FN)
                if marker[0] == "`" and "`" in info:
                    yield idx, line, False, None
                    continue
                in_fence = True
                fence_char = marker[0]
                fence_len = len(marker)
                yield idx, line, True, ("open", info.strip())
                continue
            yield idx, line, False, None
        else:
            # CommonMark closing fence: 0-3 leading spaces, >= fence_len of same char, only trailing spaces/tabs
            close_re = re.compile(rf"^ {{0,3}}{re.escape(fence_char)}{{{fence_len},}}[ \t]*$")
            if close_re.match(line):
                in_fence = False
                fence_char = ""
                fence_len = 0
                yield idx, line, True, ("close", "")
                continue
            yield idx, line, True, None


def find_yaml_frontmatter_end(lines: list[str]) -> int:
    """Devuelve el numero de linea (1-based) donde cierra el bloque YAML inicial, o 0 si no existe."""
    if not lines or lines[0].strip() != "---":
        return 0
    for idx in range(2, len(lines) + 1):
        if lines[idx - 1].strip() in ("---", "..."):
            return idx
    return -1


def check_yaml_file(path: pathlib.Path) -> list[str]:
    """Valida reglas de metadatos YAML y prohibicion de separadores '---' fuera de bloques de codigo."""
    errors: list[str] = []
    lines = path.read_text(encoding="utf-8").splitlines()
    is_prelim = path.name.startswith("00-")

    start_line = 1
    if is_prelim:
        end_yaml = find_yaml_frontmatter_end(lines)
        if end_yaml <= 0:
            errors.append(f"{path}:1: falta bloque YAML inicial valido ('--- ... ---') en preliminares")
        else:
            yaml_block = "\n".join(lines[1 : end_yaml - 1])
            for key in ("title:", "author:", "date:", "lang:", "rights:"):
                if key not in yaml_block:
                    errors.append(f"{path}:1: falta clave obligatoria '{key}' en bloque YAML inicial")
            start_line = end_yaml + 1

    tail_lines = lines[start_line - 1 :]
    for rel_idx, line, in_fence, _ in iter_markdown_lines(tail_lines):
        if not in_fence and line.strip() == "---":
            abs_line = start_line + rel_idx - 1
            errors.append(f"{path}:{abs_line}: separador '---' prohibido (usa '* * *')")

    return errors


def inspect_png(png_path: pathlib.Path) -> dict:
    """Inspecciona cabecera IHDR, chunk pHYs y metadatos textuales de un archivo PNG."""
    raw = png_path.read_bytes()
    if len(raw) < 33 or not raw.startswith(PNG_SIGNATURE):
        raise ValueError(f"'{png_path}' no tiene firma PNG valida")

    offset = 8
    width = 0
    height = 0
    phys = None
    meta_chunks: list[str] = []
    saw_iend = False

    while offset + 12 <= len(raw):
        length = struct.unpack(">I", raw[offset : offset + 4])[0]
        ctype = raw[offset + 4 : offset + 8]
        chunk_end = offset + 12 + length
        if chunk_end > len(raw):
            raise ValueError(f"'{png_path}' tiene un chunk PNG truncado")
        data = raw[offset + 8 : offset + 8 + length]
        if ctype == b"IHDR" and length == 13:
            width, height = struct.unpack(">II", data[:8])
        elif ctype == b"pHYs" and length == 9:
            phys = struct.unpack(">IIB", data)
        elif ctype in FORBIDDEN_PNG_META_CHUNKS:
            meta_chunks.append(ctype.decode("ascii"))
        elif ctype == b"IEND":
            saw_iend = True
            break
        offset = chunk_end

    if not saw_iend or width <= 0 or height <= 0:
        raise ValueError(f"'{png_path}' tiene estructura PNG incompleta")
    return {"width": width, "height": height, "phys": phys, "meta_chunks": meta_chunks}


def parse_xml_strict(raw_bytes: bytes, label: str, allow_html5_doctype: bool = False) -> dict:
    """Parsea XML con Expat rechazando fail-closed cualquier declaracion DOCTYPE/ENTITY (XXE)."""
    text = raw_bytes.decode("utf-8", errors="strict")
    upper = text.upper()
    if "<!ENTITY" in upper:
        raise ValueError(f"XML '{label}' rechazado por politica XXE/DTD (contiene DOCTYPE/ENTITY)")
    if allow_html5_doctype:
        # En XHTML5 (EPUB 3 nav.xhtml) solo se permite el bare '<!DOCTYPE html>' sin subconjunto DTD ni entidades
        text = re.sub(r"<!DOCTYPE\s+html\s*>", "", text, count=1, flags=re.IGNORECASE)
        upper = text.upper()
    if "<!DOCTYPE" in upper:
        raise ValueError(f"XML '{label}' rechazado por politica XXE/DTD (contiene DOCTYPE/ENTITY)")

    result: dict = {"root_attrs": {}, "style_names": set(), "manifest_paths": set(), "char_chunks": []}
    seen_root = False

    def reject_dtd(*_args):
        raise ValueError(f"XML '{label}' rechazado por politica XXE/DTD (Expat)")

    def on_start(_name: str, attrs: dict[str, str]) -> None:
        nonlocal seen_root
        if not seen_root:
            result["root_attrs"] = dict(attrs)
            seen_root = True
        style_name = attrs.get("urn:oasis:names:tc:opendocument:xmlns:style:1.0 name")
        if style_name:
            result["style_names"].add(style_name)
        manifest_path = attrs.get("urn:oasis:names:tc:opendocument:xmlns:manifest:1.0 full-path")
        if manifest_path:
            result["manifest_paths"].add(manifest_path)

    def on_char(data: str) -> None:
        result["char_chunks"].append(data)

    parser = expat.ParserCreate(namespace_separator=" ")
    parser.StartDoctypeDeclHandler = reject_dtd
    parser.EntityDeclHandler = reject_dtd
    parser.UnparsedEntityDeclHandler = reject_dtd
    parser.ExternalEntityRefHandler = lambda *_a: 0
    parser.StartElementHandler = on_start
    parser.CharacterDataHandler = on_char

    try:
        parser.Parse(text, True)
    except expat.ExpatError as exc:
        raise ValueError(f"XML mal formado en '{label}': {exc}") from exc

    return result


def validate_odt_file(
    odt_path: pathlib.Path,
    require_content: bool = False,
    check_styles: bool = False,
    expect_images_dir: pathlib.Path | None = None,
) -> list[str]:
    """Valida estructura ODF 1.2/1.3, CRC-32, XML bien formado, estilos e imagenes embebidas."""
    errors: list[str] = []
    if not odt_path.is_file() or odt_path.stat().st_size == 0:
        return [f"El archivo ODT '{odt_path}' no existe o esta vacio."]
    if not zipfile.is_zipfile(odt_path):
        return [f"'{odt_path}' no es un archivo ZIP/ODT valido."]

    with zipfile.ZipFile(odt_path, "r") as zf:
        bad_entry = zf.testzip()
        if bad_entry is not None:
            errors.append(f"Error CRC-32 en entrada '{bad_entry}' de '{odt_path}'.")
            return errors

        infos = zf.infolist()
        if not infos or infos[0].filename != "mimetype":
            errors.append("'mimetype' debe ser la primera entrada del paquete ODF.")
        elif infos[0].compress_type != zipfile.ZIP_STORED:
            errors.append("'mimetype' debe almacenarse sin compresion (ZIP_STORED).")

        names = {i.filename for i in infos}
        if "mimetype" in names:
            mime = zf.read("mimetype").decode("ascii", "ignore").strip()
            if mime != "application/vnd.oasis.opendocument.text":
                errors.append(f"Mimetype ODF inesperado: '{mime}'.")

        required = ["styles.xml", "META-INF/manifest.xml"]
        if require_content:
            required.append("content.xml")
        for req in required:
            if req not in names:
                errors.append(f"Falta archivo obligatorio '{req}' en '{odt_path}'.")

        if errors:
            return errors

        try:
            styles_root = parse_xml_strict(zf.read("styles.xml"), "styles.xml")
            manifest_root = parse_xml_strict(zf.read("META-INF/manifest.xml"), "META-INF/manifest.xml")
            content_root = parse_xml_strict(zf.read("content.xml"), "content.xml") if "content.xml" in names else None
        except ValueError as exc:
            return [str(exc)]

        if check_styles:
            missing_styles = sorted(ODT_REQUIRED_STYLES - styles_root["style_names"])
            if missing_styles:
                errors.append(f"Faltan estilos ODT esperados en styles.xml: {', '.join(missing_styles)}")

        if expect_images_dir is not None:
            expected_imgs: list[str] = []
            for md_file in sorted(expect_images_dir.glob("*.md")):
                lines = md_file.read_text(encoding="utf-8").splitlines()
                for _, line, in_fence, _ in iter_markdown_lines(lines):
                    if not in_fence:
                        expected_imgs.extend(IMAGE_RE.findall(line))

            pictures = sorted(n for n in names if n.startswith("Pictures/") and not n.endswith("/"))
            manifest_paths = manifest_root["manifest_paths"]
            if len(pictures) < len(expected_imgs):
                errors.append(
                    f"Imagenes faltantes en ODT: se esperaban {len(expected_imgs)} y solo hay {len(pictures)} en Pictures/."
                )
            for pic in pictures:
                if pic not in manifest_paths:
                    errors.append(f"Imagen '{pic}' presente en ZIP pero ausente en META-INF/manifest.xml.")
                if pic.lower().endswith(".png"):
                    raw_pic = zf.read(pic)
                    if not raw_pic.startswith(PNG_SIGNATURE):
                        errors.append(f"Imagen embebida '{pic}' no es un PNG valido.")
                        continue
                    off = 8
                    while off + 12 <= len(raw_pic):
                        ln = struct.unpack(">I", raw_pic[off : off + 4])[0]
                        ct = raw_pic[off + 4 : off + 8]
                        if ct in FORBIDDEN_PNG_META_CHUNKS:
                            errors.append(
                                f"Imagen embebida '{pic}' filtra metadatos PNG prohibidos ({ct.decode('ascii')})."
                            )
                            break
                        off += 12 + ln
                        if ct == b"IEND":
                            break

        if content_root is not None:
            content_text = "".join(content_root["char_chunks"])
            if "<br/>" in content_text or "<br>" in content_text:
                errors.append("Se detecto etiqueta HTML <br> literal en content.xml.")

    return errors


def validate_pdf_file(pdf_path: pathlib.Path, min_pages: int = 1) -> list[str]:
    """Valida firma %PDF-, cierre %%EOF, integridad basica y numero minimo de paginas de un PDF."""
    errors: list[str] = []
    if not pdf_path.is_file() or pdf_path.stat().st_size < MIN_PDF_BYTES:
        return [f"El archivo PDF '{pdf_path}' no existe o es demasiado pequeno (< {MIN_PDF_BYTES} bytes)."]

    raw = pdf_path.read_bytes()
    if not raw.startswith(PDF_SIGNATURE):
        errors.append(f"'{pdf_path}' no comienza con cabecera PDF valida ('%PDF-').")
    tail = raw[-1024:]
    if b"%%EOF" not in tail:
        errors.append(f"'{pdf_path}' carece de marcador de cierre '%%EOF' en el bloque final.")

    page_objs = len(PDF_PAGE_RE.findall(raw))
    count_matches = [int(m.group(1) or m.group(2)) for m in PDF_PAGES_COUNT_RE.finditer(raw)]
    detected_pages = max(page_objs, max(count_matches, default=0))
    if detected_pages < min_pages:
        errors.append(
            f"'{pdf_path}' reporta {detected_pages} paginas (minimo requerido: {min_pages})."
        )

    return errors


def validate_epub_file(epub_path: pathlib.Path, require_media: bool = False) -> list[str]:
    """Valida estructura OCF/EPUB 3, mimetype ZIP_STORED, XML estricto (anti-XXE) y recursos."""
    errors: list[str] = []
    if not epub_path.is_file() or epub_path.stat().st_size == 0:
        return [f"El archivo EPUB '{epub_path}' no existe o esta vacio."]
    if not zipfile.is_zipfile(epub_path):
        return [f"'{epub_path}' no es un archivo ZIP/EPUB valido."]

    with zipfile.ZipFile(epub_path, "r") as zf:
        bad_entry = zf.testzip()
        if bad_entry is not None:
            return [f"Error CRC-32 en entrada '{bad_entry}' de '{epub_path}'."]

        infos = zf.infolist()
        if not infos or infos[0].filename != "mimetype":
            errors.append("'mimetype' debe ser la primera entrada del paquete EPUB.")
        elif infos[0].compress_type != zipfile.ZIP_STORED:
            errors.append("'mimetype' debe almacenarse sin compresion (ZIP_STORED).")

        names = {i.filename for i in infos}
        if "mimetype" in names:
            mime = zf.read("mimetype").decode("ascii", "ignore").strip()
            if mime != "application/epub+zip":
                errors.append(f"Mimetype EPUB inesperado: '{mime}'.")

        if "META-INF/container.xml" not in names:
            errors.append(f"Falta 'META-INF/container.xml' en '{epub_path}'.")
        opf_files = sorted(n for n in names if n.endswith(".opf"))
        if not opf_files:
            errors.append(f"Falta manifiesto de paquete '.opf' en '{epub_path}'.")
        nav_files = sorted(n for n in names if n.endswith("nav.xhtml"))
        if not nav_files:
            errors.append(f"Falta documento de navegacion EPUB 3 'nav.xhtml' en '{epub_path}'.")

        if errors:
            return errors

        try:
            parse_xml_strict(zf.read("META-INF/container.xml"), "META-INF/container.xml")
            parse_xml_strict(zf.read(opf_files[0]), opf_files[0])
            parse_xml_strict(zf.read(nav_files[0]), nav_files[0], allow_html5_doctype=True)
        except ValueError as exc:
            return [str(exc)]

        if require_media:
            media_pngs = sorted(n for n in names if n.lower().endswith(".png"))
            if not media_pngs:
                errors.append(f"No se encontraron imagenes PNG embebidas en '{epub_path}'.")
            for pic in media_pngs:
                raw_pic = zf.read(pic)
                if not raw_pic.startswith(PNG_SIGNATURE):
                    errors.append(f"Imagen embebida '{pic}' no es un PNG valido.")

    return errors


def lint_manuscrito_dir(manuscrito_dir: pathlib.Path, repo_root: pathlib.Path) -> list[str]:
    """Audita todos los archivos Markdown del manuscrito frente a reglas contractuales de SKILL.md."""
    errors: list[str] = []
    md_files = sorted(manuscrito_dir.glob("*.md"))
    if not md_files:
        return [f"No se encontraron archivos .md en '{manuscrito_dir}'."]

    real_repo = repo_root.resolve()
    fuente_dir = (real_repo / "fuente-2022").resolve()

    for md_path in md_files:
        errors.extend(check_yaml_file(md_path))
        lines = md_path.read_text(encoding="utf-8").splitlines()
        start_line = 1
        if md_path.name.startswith("00-"):
            end_yaml = find_yaml_frontmatter_end(lines)
            if end_yaml > 0:
                start_line = end_yaml + 1

        prev_heading_level = 0
        h3_titles: list[str] = []
        in_table = False

        for rel_idx, line, in_fence, fence_event in iter_markdown_lines(lines[start_line - 1 :]):
            abs_line = start_line + rel_idx - 1
            if fence_event is not None:
                event_type, info = fence_event
                if event_type == "open" and not info:
                    errors.append(f"{md_path}:{abs_line}: bloque de codigo sin identificador de lenguaje")
                continue
            if in_fence:
                continue

            # Raw HTML check
            html_match = RAW_HTML_RE.search(line)
            if html_match:
                errors.append(
                    f"{md_path}:{abs_line}: etiqueta HTML cruda '{html_match.group(0)}' prohibida (Pandoc ODT la descarta)"
                )

            # Editorial residues
            todo_match = TODO_RESIDUE_RE.search(line)
            if todo_match:
                errors.append(f"{md_path}:{abs_line}: residuo editorial prohibido '{todo_match.group(0)}'")

            # AI synthetic fillers
            lower_line = line.lower()
            for filler in FORBIDDEN_FILLERS:
                if filler in lower_line:
                    errors.append(f"{md_path}:{abs_line}: muletilla sintetica prohibida '{filler}'")

            # Heading hierarchy (H1..H4, no level skips)
            h_match = HEADING_RE.match(line)
            if h_match:
                level = len(h_match.group(1))
                title = h_match.group(2)
                if level > 4:
                    errors.append(f"{md_path}:{abs_line}: encabezado H{level} excede el maximo permitido (H4)")
                if prev_heading_level > 0 and level > prev_heading_level + 1:
                    errors.append(
                        f"{md_path}:{abs_line}: salto de jerarquia de encabezado H{prev_heading_level} -> H{level}"
                    )
                prev_heading_level = level
                if level == 3:
                    h3_titles.append(title)

            # Pipe tables <= 5 columns
            stripped = line.strip()
            if stripped.startswith("|") and stripped.endswith("|"):
                cols = len([c for c in stripped.strip("|").split("|")])
                if cols > 5:
                    errors.append(f"{md_path}:{abs_line}: tabla Pipe con {cols} columnas (maximo permitido: 5)")
                in_table = True
            elif in_table and not stripped:
                in_table = False

            # Image links: must resolve relative to manuscrito/, outside fuente-2022/, clean PNG + 300 DPI
            for img_ref in IMAGE_RE.findall(line):
                if img_ref.startswith(("http://", "https://")):
                    errors.append(f"{md_path}:{abs_line}: imagen externa no determinista '{img_ref}'")
                    continue
                resolved = (md_path.parent / img_ref).resolve()
                if not str(resolved).startswith(str(real_repo) + os.sep):
                    errors.append(f"{md_path}:{abs_line}: imagen '{img_ref}' escapa fuera del repositorio")
                    continue
                if str(resolved).startswith(str(fuente_dir) + os.sep):
                    errors.append(f"{md_path}:{abs_line}: imagen '{img_ref}' acoplada al archivo historico fuente-2022/")
                    continue
                if not resolved.is_file():
                    errors.append(f"{md_path}:{abs_line}: imagen inexistente '{img_ref}' (esperada en {resolved})")
                    continue
                if resolved.suffix.lower() == ".png":
                    try:
                        info_png = inspect_png(resolved)
                    except ValueError as exc:
                        errors.append(f"{md_path}:{abs_line}: {exc}")
                        continue
                    if info_png["meta_chunks"]:
                        errors.append(
                            f"{md_path}:{abs_line}: '{img_ref}' contiene metadatos PNG prohibidos {info_png['meta_chunks']}"
                        )
                    if info_png["phys"] != (DPI_300_PPM, DPI_300_PPM, 1):
                        errors.append(
                            f"{md_path}:{abs_line}: '{img_ref}' carece de chunk pHYs 300 DPI ({DPI_300_PPM} px/m)"
                        )
                    if resolved.name != "licencia.png" and info_png["width"] < MIN_DIAGRAM_WIDTH_PX:
                        errors.append(
                            f"{md_path}:{abs_line}: '{img_ref}' tiene ancho {info_png['width']}px (< {MIN_DIAGRAM_WIDTH_PX}px)"
                        )

        # 4-block structure for chapters 01..20
        chap_match = re.match(r"^(\d{2})-", md_path.name)
        if chap_match:
            chap_num = int(chap_match.group(1))
            if 1 <= chap_num <= 20:
                for block_idx in range(1, 5):
                    prefix = f"{chap_num}.{block_idx}."
                    if not any(t.startswith(prefix) for t in h3_titles):
                        errors.append(
                            f"{md_path}: falta bloque estructural obligatorio '### {prefix} ...' (SKILL.md)"
                        )
            elif chap_num == 21:
                full_text = "\n".join(lines)
                for term in REQUIRED_GLOSSARY_TERMS:
                    if not re.search(rf"^- \*\*[^\n]*\b{re.escape(term)}\b[^\n]*:\*\*", full_text, re.MULTILINE):
                        errors.append(f"{md_path}: falta entrada obligatoria de glosario '**{term}**'")

    return errors


def sanitize_kcov_coverage(kcov_out_dir: pathlib.Path, out_xml_path: pathlib.Path, min_pct: float = 95.0) -> tuple[bool, float, str]:
    """Sanitiza cobertura.xml de forma fail-closed (bloquea <!ENTITY), escribe atomicamente y valida umbral."""
    if not kcov_out_dir.is_dir():
        return False, 0.0, f"Directorio kcov '{kcov_out_dir}' no existe."

    json_files = [p for p in sorted(kcov_out_dir.rglob("coverage.json")) if not p.parent.is_symlink()]
    xml_files = [p for p in sorted(kcov_out_dir.rglob("cobertura.xml")) if not p.parent.is_symlink()]
    merged_xml = [p for p in xml_files if p.parent.name == "kcov-merged"]
    src_xml = (merged_xml[0] if merged_xml else xml_files[0]) if xml_files else None
    if src_xml is None:
        return False, 0.0, f"No se encontro cobertura.xml bajo '{kcov_out_dir}'."

    raw_xml = src_xml.read_text(encoding="utf-8")
    if "<!ENTITY" in raw_xml.upper():
        return False, 0.0, "BLOQUEO DE SEGURIDAD (XXE): cobertura.xml contiene declaracion <!ENTITY prohibida."

    san = re.sub(r"<!DOCTYPE\s+coverage\s+[^\s[\]<>][^[\]<>]*>\r?\n?", "", raw_xml, flags=re.IGNORECASE)
    if "<!DOCTYPE" in san.upper() or "<!ENTITY" in san.upper():
        return False, 0.0, "BLOQUEO DE SEGURIDAD (XXE): declaracion DTD/ENTITY residual tras sanitizar cobertura.xml."

    try:
        parsed_cov = parse_xml_strict(san.encode("utf-8"), "cobertura.xml")
    except ValueError as exc:
        return False, 0.0, f"cobertura.xml sanitizado es XML invalido: {exc}"

    out_xml_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = out_xml_path.parent / f".{out_xml_path.name}.{uuid.uuid4().hex}.tmp"
    try:
        fd = os.open(tmp_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(san)
        os.replace(tmp_path, out_xml_path)
    finally:
        if tmp_path.exists():
            tmp_path.unlink()

    merged_json = [json.loads(p.read_text(encoding="utf-8")) for p in json_files if p.parent.name == "kcov-merged"]
    datasets = merged_json or [json.loads(p.read_text(encoding="utf-8")) for p in json_files]
    tot = sum(int(d.get("total_lines", 0)) for d in datasets)
    cov = sum(int(d.get("covered_lines", 0)) for d in datasets)

    if datasets:
        pct = (cov * 100.0 / tot) if tot > 0 else 0.0
    else:
        root_attrs = parsed_cov["root_attrs"]
        lines_valid = int(root_attrs.get("lines-valid", "0"))
        line_rate = float(root_attrs.get("line-rate", "0.0"))
        pct = (line_rate * 100.0) if lines_valid > 0 else 0.0

    msg = f"Cobertura kcov: {pct:.2f}% (umbral >= {min_pct:.1f}%)"
    return pct >= min_pct, pct, msg


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Validador editorial y QA-11X para libro-ti.")
    sub = parser.add_subparsers(dest="command", required=True)

    p_yaml = sub.add_parser("check-yaml", help="Verifica YAML inicial y prohibicion de '---' en Markdown.")
    p_yaml.add_argument("files", nargs="+", type=pathlib.Path)

    p_odt = sub.add_parser("validate-odt", help="Valida estructura ODF 1.2/1.3, XML e imagenes de un ODT.")
    p_odt.add_argument("odt_path", type=pathlib.Path)
    p_odt.add_argument("--require-content", action="store_true")
    p_odt.add_argument("--check-styles", action="store_true")
    p_odt.add_argument("--expect-images", type=pathlib.Path, default=None)

    p_pdf = sub.add_parser("validate-pdf", help="Valida firma, cierre %%EOF y paginacion minima de un PDF.")
    p_pdf.add_argument("pdf_path", type=pathlib.Path)
    p_pdf.add_argument("--min-pages", type=int, default=1)

    p_epub = sub.add_parser("validate-epub", help="Valida estructura OCF/EPUB 3, XML estricto y recursos.")
    p_epub.add_argument("epub_path", type=pathlib.Path)
    p_epub.add_argument("--require-media", action="store_true")

    p_lint = sub.add_parser("lint-manuscrito", help="Audita manuscrito/*.md contra reglas de SKILL.md.")
    p_lint.add_argument("manuscrito_dir", nargs="?", type=pathlib.Path, default=pathlib.Path("manuscrito"))
    p_lint.add_argument("--repo-root", type=pathlib.Path, default=pathlib.Path("."))

    p_cov = sub.add_parser("sanitize-coverage", help="Sanitiza cobertura.xml fail-closed y verifica umbral.")
    p_cov.add_argument("kcov_out_dir", type=pathlib.Path)
    p_cov.add_argument("out_xml_path", type=pathlib.Path)
    p_cov.add_argument("--min-pct", type=float, default=95.0)

    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)

    if args.command == "check-yaml":
        all_errors: list[str] = []
        for file_path in args.files:
            if not file_path.is_file():
                all_errors.append(f"{file_path}: archivo no encontrado")
            else:
                all_errors.extend(check_yaml_file(file_path))
        if all_errors:
            for err in all_errors:
                print(f"ERROR: {err}", file=sys.stderr)
            return 3
        return 0

    if args.command == "validate-odt":
        errs = validate_odt_file(
            args.odt_path,
            require_content=args.require_content,
            check_styles=args.check_styles,
            expect_images_dir=args.expect_images,
        )
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        return 0

    if args.command == "validate-pdf":
        errs = validate_pdf_file(args.pdf_path, min_pages=args.min_pages)
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        return 0

    if args.command == "validate-epub":
        errs = validate_epub_file(args.epub_path, require_media=args.require_media)
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        return 0

    if args.command == "lint-manuscrito":
        errs = lint_manuscrito_dir(args.manuscrito_dir, args.repo_root)
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print(f"OK: manuscrito verificado sin errores ({args.manuscrito_dir}).")
        return 0

    if args.command == "sanitize-coverage":
        ok, _, msg = sanitize_kcov_coverage(args.kcov_out_dir, args.out_xml_path, args.min_pct)
        stream = sys.stdout if ok else sys.stderr
        print(msg, file=stream)
        return 0 if ok else 1

    return 2


if __name__ == "__main__":
    sys.exit(main())
