#!/usr/bin/env python3
# SPDX-License-Identifier: CC-BY-SA-4.0
# Copyright (C) 2026 Jesús A. Palencia S.
"""Pruebas unitarias para scripts/validate-editorial.py."""

from __future__ import annotations

import importlib.util
import pathlib
import struct
import tempfile
import unittest
import zipfile
import zlib

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULE_PATH = REPO_ROOT / "scripts" / "validate-editorial.py"

SPEC = importlib.util.spec_from_file_location("validate_editorial", MODULE_PATH)
assert SPEC is not None and SPEC.loader is not None
ve = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ve)


def make_png_bytes(width: int = 1900, height: int = 1200, with_phys: bool = True, extra_text: bool = False) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    parts = [ve.PNG_SIGNATURE, chunk(b"IHDR", ihdr)]
    if with_phys:
        parts.append(chunk(b"pHYs", struct.pack(">IIB", ve.DPI_300_PPM, ve.DPI_300_PPM, 1)))
    if extra_text:
        parts.append(chunk(b"tEXt", b"Software\x00gnome-screenshot"))
    parts.append(chunk(b"IDAT", zlib.compress(b"\x00" * 16)))
    parts.append(chunk(b"IEND", b""))
    return b"".join(parts)


def make_minimal_odt(
    dest: pathlib.Path,
    styles_xml: str | None = None,
    manifest_xml: str | None = None,
    content_xml: str | None = None,
    pictures: dict[str, bytes] | None = None,
    compress_mimetype: bool = False,
) -> None:
    if styles_xml is None:
        styles_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
            'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0">'
            '<office:styles>'
            '<style:style style:name="Heading_20_1"/>'
            '<style:style style:name="Heading_20_2"/>'
            '<style:style style:name="Heading_20_3"/>'
            '<style:style style:name="Heading_20_4"/>'
            '</office:styles></office:document-styles>'
        )
    if manifest_xml is None:
        pic_entries = "".join(
            f'<manifest:file-entry manifest:full-path="{p}" manifest:media-type="image/png"/>'
            for p in (pictures or {})
        )
        manifest_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">'
            '<manifest:file-entry manifest:full-path="/" manifest:media-type="application/vnd.oasis.opendocument.text"/>'
            f"{pic_entries}</manifest:manifest>"
        )
    if content_xml is None:
        content_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0">'
            '<office:body><office:text/></office:body></office:document-content>'
        )

    with zipfile.ZipFile(dest, "w") as zf:
        zf.writestr(
            "mimetype",
            "application/vnd.oasis.opendocument.text",
            compress_type=zipfile.ZIP_DEFLATED if compress_mimetype else zipfile.ZIP_STORED,
        )
        zf.writestr("styles.xml", styles_xml, compress_type=zipfile.ZIP_DEFLATED)
        zf.writestr("META-INF/manifest.xml", manifest_xml, compress_type=zipfile.ZIP_DEFLATED)
        zf.writestr("content.xml", content_xml, compress_type=zipfile.ZIP_DEFLATED)
        for name, data in (pictures or {}).items():
            zf.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)


class TestCheckYaml(unittest.TestCase):
    def test_commonmark_inline_backticks_do_not_hide_separator(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "01-cap.md"
            p.write_text("```cmd``` texto en linea\n---\n", encoding="utf-8")
            errs = ve.check_yaml_file(p)
            self.assertEqual(len(errs), 1)
            self.assertIn(":2:", errs[0])

    def test_nested_markdown_fence_does_not_false_positive(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "18-cap.md"
            p.write_text("````markdown\n```bash\n---\n```\n````\n", encoding="utf-8")
            self.assertEqual(ve.check_yaml_file(p), [])

            p2 = pathlib.Path(tmp) / "19-cap.md"
            p2.write_text("```markdown\n```bash\n---\n```\n", encoding="utf-8")
            self.assertEqual(ve.check_yaml_file(p2), [])

    def test_preliminares_rejects_separator_after_yaml_header(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "00-preliminares.md"
            p.write_text(
                "---\ntitle: X\nauthor: Y\ndate: 2026\nlang: es\nrights: CC\n---\n\nTexto\n---\n",
                encoding="utf-8",
            )
            errs = ve.check_yaml_file(p)
            self.assertEqual(len(errs), 1)
            self.assertIn(":10:", errs[0])


class TestValidateOdt(unittest.TestCase):
    def test_real_reference_odt_passes_strict_validation(self) -> None:
        errs = ve.validate_odt_file(REPO_ROOT / "plantillas" / "referencia.odt", check_styles=True)
        self.assertEqual(errs, [])

    def test_rejects_xxe_in_styles_xml_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            odt = pathlib.Path(tmp) / "bad.odt"
            bad_xml = '<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><a/>'
            make_minimal_odt(odt, styles_xml=bad_xml)
            errs = ve.validate_odt_file(odt, require_content=True)
            self.assertTrue(any("XXE/DTD" in e for e in errs))

    def test_rejects_missing_pictures_and_png_metadata_leak(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tpath = pathlib.Path(tmp)
            mdir = tpath / "manuscrito"
            mdir.mkdir()
            (mdir / "01-test.md").write_text("![Img](../diagramas/a.png)\n![Img2](../diagramas/b.png)\n", encoding="utf-8")

            odt_missing = tpath / "missing.odt"
            make_minimal_odt(odt_missing, pictures={"Pictures/0.png": make_png_bytes()})
            errs = ve.validate_odt_file(odt_missing, require_content=True, expect_images_dir=mdir)
            self.assertTrue(any("Imagenes faltantes" in e for e in errs))

            odt_meta = tpath / "meta.odt"
            make_minimal_odt(
                odt_meta,
                pictures={
                    "Pictures/0.png": make_png_bytes(extra_text=True),
                    "Pictures/1.png": make_png_bytes(),
                },
            )
            errs_meta = ve.validate_odt_file(odt_meta, require_content=True, expect_images_dir=mdir)
            self.assertTrue(any("metadatos PNG prohibidos" in e for e in errs_meta))


class TestLintManuscrito(unittest.TestCase):
    def test_real_manuscrito_passes_all_skill_rules(self) -> None:
        errs = ve.lint_manuscrito_dir(REPO_ROOT / "manuscrito", REPO_ROOT)
        self.assertEqual(errs, [], msg="\n".join(errs))

    def test_detects_raw_html_heading_skip_and_bad_png(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            mdir = root / "manuscrito"
            ddir = root / "diagramas"
            mdir.mkdir()
            ddir.mkdir()
            (ddir / "small.png").write_bytes(make_png_bytes(width=900, with_phys=False))
            (mdir / "01-test.md").write_text(
                "# Parte I\n## Cap 1\n#### Salto ilegal\n| a | b |\n| - | - |\n| x<br/>y | TODO |\n![d](../diagramas/small.png)\n",
                encoding="utf-8",
            )
            errs = ve.lint_manuscrito_dir(mdir, root)
            joined = "\n".join(errs)
            self.assertIn("HTML cruda", joined)
            self.assertIn("residuo editorial", joined)
            self.assertIn("salto de jerarquia", joined)
            self.assertIn("carece de chunk pHYs 300 DPI", joined)
            self.assertIn("ancho 900px", joined)
            self.assertIn("falta bloque estructural obligatorio", joined)


class TestSanitizeCoverage(unittest.TestCase):
    def test_rejects_xxe_entity_fail_closed_without_writing_output(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tpath = pathlib.Path(tmp)
            kcov_dir = tpath / "kcov-out" / "kcov-merged"
            kcov_dir.mkdir(parents=True)
            (kcov_dir / "cobertura.xml").write_text(
                '<?xml version="1.0"?><!DOCTYPE coverage [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><coverage/>',
                encoding="utf-8",
            )
            out_xml = tpath / "out" / "bash.xml"
            ok, _, msg = ve.sanitize_kcov_coverage(tpath / "kcov-out", out_xml)
            self.assertFalse(ok)
            self.assertIn("<!ENTITY", msg)
            self.assertFalse(out_xml.exists())

    def test_sanitizes_valid_cobertura_and_enforces_threshold(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tpath = pathlib.Path(tmp)
            kcov_dir = tpath / "kcov-out" / "kcov-merged"
            kcov_dir.mkdir(parents=True)
            (kcov_dir / "cobertura.xml").write_text(
                '<?xml version="1.0"?>\n'
                "<!DOCTYPE coverage SYSTEM 'http://cobertura.sourceforge.net/xml/coverage-04.dtd'>\n"
                '<coverage line-rate="0.96" lines-valid="50" lines-covered="48"><packages/></coverage>\n',
                encoding="utf-8",
            )
            (kcov_dir / "coverage.json").write_text('{"total_lines": 50, "covered_lines": 48}', encoding="utf-8")
            out_xml = tpath / "out" / "bash.xml"
            ok, pct, _ = ve.sanitize_kcov_coverage(tpath / "kcov-out", out_xml, min_pct=95.0)
            self.assertTrue(ok)
            self.assertAlmostEqual(pct, 96.0)
            self.assertTrue(out_xml.exists())
            self.assertNotIn("<!DOCTYPE", out_xml.read_text(encoding="utf-8"))

            ok_high, _, _ = ve.sanitize_kcov_coverage(tpath / "kcov-out", out_xml, min_pct=99.0)
            self.assertFalse(ok_high)


class TestValidatePdf(unittest.TestCase):
    def _make_pdf_bytes(self, pages: int = 2, with_eof: bool = True, signature: bytes = b"%PDF-1.7\n") -> bytes:
        page_objs = b"\n".join(
            f"{idx + 3} 0 obj << /Type /Page /Parent 2 0 R >> endobj".encode("ascii") for idx in range(pages)
        )
        body = (
            signature
            + f"2 0 obj << /Type /Pages /Count {pages} >> endobj\n".encode("ascii")
            + page_objs
            + b"\n"
            + (b"% padding\n" * 120)
        )
        if with_eof:
            body += b"%%EOF\n"
        return body

    def test_valid_pdf_passes_validation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            pdf = pathlib.Path(tmp) / "ok.pdf"
            pdf.write_bytes(self._make_pdf_bytes(pages=4))
            self.assertEqual(ve.validate_pdf_file(pdf, min_pages=2), [])

    def test_rejects_missing_tiny_bad_sig_no_eof_and_low_pages(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            missing = root / "missing.pdf"
            self.assertTrue(ve.validate_pdf_file(missing))

            tiny = root / "tiny.pdf"
            tiny.write_bytes(b"%PDF-1.7\n%%EOF\n")
            self.assertTrue(any("pequeno" in e for e in ve.validate_pdf_file(tiny)))

            bad_sig = root / "badsig.pdf"
            bad_sig.write_bytes(self._make_pdf_bytes(pages=2, signature=b"NOTPDF\n"))
            self.assertTrue(any("cabecera PDF" in e for e in ve.validate_pdf_file(bad_sig)))

            no_eof = root / "noeof.pdf"
            no_eof.write_bytes(self._make_pdf_bytes(pages=2, with_eof=False))
            self.assertTrue(any("%%EOF" in e for e in ve.validate_pdf_file(no_eof)))

            few_pages = root / "onepage.pdf"
            few_pages.write_bytes(self._make_pdf_bytes(pages=1))
            self.assertTrue(any("minimo requerido: 5" in e for e in ve.validate_pdf_file(few_pages, min_pages=5)))


class TestValidateEpub(unittest.TestCase):
    def _make_epub(
        self,
        dest: pathlib.Path,
        nav_xhtml: str | None = None,
        with_media: bool = True,
        compress_mimetype: bool = False,
    ) -> None:
        container_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="EPUB/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
            "</container>"
        )
        content_opf = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata/></package>'
        )
        if nav_xhtml is None:
            nav_xhtml = (
                '<?xml version="1.0" encoding="UTF-8"?>'
                "<!DOCTYPE html>"
                '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Nav</title></head><body/></html>'
            )
        with zipfile.ZipFile(dest, "w") as zf:
            zf.writestr(
                "mimetype",
                "application/epub+zip",
                compress_type=zipfile.ZIP_DEFLATED if compress_mimetype else zipfile.ZIP_STORED,
            )
            zf.writestr("META-INF/container.xml", container_xml, compress_type=zipfile.ZIP_DEFLATED)
            zf.writestr("EPUB/content.opf", content_opf, compress_type=zipfile.ZIP_DEFLATED)
            zf.writestr("EPUB/nav.xhtml", nav_xhtml, compress_type=zipfile.ZIP_DEFLATED)
            if with_media:
                zf.writestr("EPUB/media/cover.png", make_png_bytes(), compress_type=zipfile.ZIP_DEFLATED)

    def test_valid_epub3_passes_validation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            epub = pathlib.Path(tmp) / "ok.epub"
            self._make_epub(epub)
            self.assertEqual(ve.validate_epub_file(epub, require_media=True), [])

    def test_rejects_compressed_mimetype_missing_media_and_xxe_in_nav(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            comp = root / "comp.epub"
            self._make_epub(comp, compress_mimetype=True)
            self.assertTrue(any("ZIP_STORED" in e for e in ve.validate_epub_file(comp)))

            nomedia = root / "nomedia.epub"
            self._make_epub(nomedia, with_media=False)
            self.assertTrue(any("No se encontraron imagenes PNG" in e for e in ve.validate_epub_file(nomedia, require_media=True)))

            xxe = root / "xxe.epub"
            self._make_epub(
                xxe,
                nav_xhtml='<?xml version="1.0"?><!DOCTYPE html [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><html/>',
            )
            self.assertTrue(any("XXE/DTD" in e for e in ve.validate_epub_file(xxe)))


if __name__ == "__main__":
    unittest.main()
