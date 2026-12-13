#!/usr/bin/env node
// SPDX-License-Identifier: CC-BY-SA-4.0
// Copyright (C) 2026 Jesús A. Palencia S.
// Renderizador determinista offline de diagramas Mermaid (.mmd) y SVG (.svg) a PNG 300 DPI.

import crypto from "node:crypto";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire("/opt/mermaid-renderer/package.json");
const { chromium } = require("playwright-core");
const mermaidBundlePath = require.resolve("mermaid/dist/mermaid.min.js");

const RENDERER_VERSION = "2.0.0";
const DPI_300_PPM = 11811; // 300 DPI = 11811.0236 pixels per meter
const MIN_DIAGRAM_WIDTH_PX = 1800;
const OP_TIMEOUT_MS = 30000;
const PNG_SIGNATURE = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const STRIP_PNG_CHUNKS = new Set(["tEXt", "zTXt", "iTXt", "tIME"]);

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) {
      c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makePngChunk(type, data) {
  const typeBuf = Buffer.from(type, "ascii");
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.length, 0);
  const crcInput = Buffer.concat([typeBuf, data]);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(crcInput), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

function buildPhys300Chunk() {
  const data = Buffer.alloc(9);
  data.writeUInt32BE(DPI_300_PPM, 0);
  data.writeUInt32BE(DPI_300_PPM, 4);
  data.writeUInt8(1, 8); // unit = meter
  return makePngChunk("pHYs", data);
}

function normalizePngWith300Dpi(rawBuf) {
  if (!Buffer.isBuffer(rawBuf) || rawBuf.length < 33 || !rawBuf.subarray(0, 8).equals(PNG_SIGNATURE)) {
    throw new Error("Archivo PNG generado invalido (firma PNG ausente o truncada).");
  }

  let offset = 8;
  let width = 0;
  let height = 0;
  let sawIend = false;
  const outChunks = [PNG_SIGNATURE];
  const physChunk = buildPhys300Chunk();
  let insertedPhys = false;

  while (offset + 12 <= rawBuf.length) {
    const length = rawBuf.readUInt32BE(offset);
    const type = rawBuf.subarray(offset + 4, offset + 8).toString("ascii");
    const chunkEnd = offset + 12 + length;
    if (chunkEnd > rawBuf.length) {
      throw new Error(`Chunk PNG '${type}' truncado.`);
    }
    const data = rawBuf.subarray(offset + 8, offset + 8 + length);

    if (type === "IHDR") {
      if (length !== 13) {
        throw new Error("Chunk IHDR invalido.");
      }
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      if (width <= 0 || height <= 0) {
        throw new Error(`Dimensiones PNG invalidas: ${width}x${height}.`);
      }
      outChunks.push(rawBuf.subarray(offset, chunkEnd));
      outChunks.push(physChunk);
      insertedPhys = true;
    } else if (type === "pHYs" || STRIP_PNG_CHUNKS.has(type)) {
      // Omit old pHYs and textual metadata chunks (tEXt/zTXt/iTXt/tIME)
    } else {
      outChunks.push(rawBuf.subarray(offset, chunkEnd));
      if (type === "IEND") {
        sawIend = true;
        break;
      }
    }
    offset = chunkEnd;
  }

  if (!insertedPhys || !sawIend || width <= 0 || height <= 0) {
    throw new Error("Estructura PNG incompleta (falta IHDR o IEND).");
  }

  return { buffer: Buffer.concat(outChunks), width, height };
}

function verifyExistingPng300Dpi(pngPath) {
  const st = fs.lstatSync(pngPath);
  if (st.isSymbolicLink() || !st.isFile() || st.size < 33) {
    return false;
  }
  const buf = fs.readFileSync(pngPath);
  if (!buf.subarray(0, 8).equals(PNG_SIGNATURE)) {
    return false;
  }
  let offset = 8;
  let width = 0;
  let hasPhys300 = false;
  while (offset + 12 <= buf.length) {
    const length = buf.readUInt32BE(offset);
    const type = buf.subarray(offset + 4, offset + 8).toString("ascii");
    const chunkEnd = offset + 12 + length;
    if (chunkEnd > buf.length) {
      return false;
    }
    const data = buf.subarray(offset + 8, offset + 8 + length);
    if (type === "IHDR" && length === 13) {
      width = data.readUInt32BE(0);
    } else if (type === "pHYs" && length === 9) {
      const x = data.readUInt32BE(0);
      const y = data.readUInt32BE(4);
      const u = data.readUInt8(8);
      if (x === DPI_300_PPM && y === DPI_300_PPM && u === 1) {
        hasPhys300 = true;
      }
    } else if (type === "IEND") {
      break;
    }
    offset = chunkEnd;
  }
  return width >= MIN_DIAGRAM_WIDTH_PX && hasPhys300;
}

function sha256File(filePath) {
  return crypto.createHash("sha256").update(fs.readFileSync(filePath)).digest("hex");
}

function withTimeout(promise, ms, label) {
  let timer;
  const timeoutPromise = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`Timeout (${ms}ms) en ${label}.`)), ms);
  });
  return Promise.race([promise, timeoutPromise]).finally(() => clearTimeout(timer));
}

function parseCliArgs(argv) {
  let force = false;
  let targetDir = null;

  for (const arg of argv) {
    if (arg === "--force") {
      force = true;
    } else if (arg.startsWith("-")) {
      throw new Error(`Flag no soportado: '${arg}'. Uso: render-mermaid.mjs [--force] [directorio]`);
    } else if (targetDir === null) {
      targetDir = arg;
    } else {
      throw new Error(`Argumento posicional inesperado: '${arg}'.`);
    }
  }

  return { force, targetDir: targetDir || "diagramas" };
}

function resolveConfinedDirectory(dirArg) {
  const workspaceRoot = fs.realpathSync(process.cwd());
  const rawTarget = path.resolve(workspaceRoot, dirArg);

  if (!fs.existsSync(rawTarget)) {
    throw new Error(`Directorio '${dirArg}' no existe.`);
  }
  const lstat = fs.lstatSync(rawTarget);
  if (lstat.isSymbolicLink()) {
    throw new Error(`Directorio '${dirArg}' es un enlace simbolico no permitido.`);
  }
  if (!lstat.isDirectory()) {
    throw new Error(`Ruta '${dirArg}' no es un directorio.`);
  }

  const realTarget = fs.realpathSync(rawTarget);
  if (realTarget !== workspaceRoot && !realTarget.startsWith(`${workspaceRoot}${path.sep}`)) {
    throw new Error(`Directorio '${dirArg}' escapa fuera del workspace '${workspaceRoot}'.`);
  }
  return realTarget;
}

function validateSvgMarkup(svgMarkup, fileName) {
  if (!/<svg[\s>]/i.test(svgMarkup)) {
    throw new Error(`Archivo SVG '${fileName}' no contiene un elemento raiz <svg>.`);
  }
  const forbiddenPatterns = [
    { re: /<script[\s>]/i, label: "etiqueta <script>" },
    { re: /<foreignObject[\s>]/i, label: "etiqueta <foreignObject>" },
    { re: /<!ENTITY\b/i, label: "declaracion <!ENTITY>" },
    { re: /\bon[a-z]+\s*=/i, label: "manejador de evento inline on*=" },
    { re: /javascript\s*:/i, label: "esquema javascript:" },
  ];
  for (const check of forbiddenPatterns) {
    if (check.re.test(svgMarkup)) {
      throw new Error(`SVG '${fileName}' rechazado por politica de seguridad: contiene ${check.label}.`);
    }
  }

  let vbWidth = 0;
  const vbMatch = svgMarkup.match(/\bviewBox\s*=\s*["']\s*[\d.-]+\s+[\d.-]+\s+([\d.]+)\s+([\d.]+)\s*["']/i);
  if (vbMatch) {
    vbWidth = Number.parseFloat(vbMatch[1]);
  } else {
    const wMatch = svgMarkup.match(/\bwidth\s*=\s*["']\s*([\d.]+)/i);
    if (wMatch) {
      vbWidth = Number.parseFloat(wMatch[1]);
    }
  }
  return Number.isFinite(vbWidth) && vbWidth > 0 ? vbWidth : 900;
}

function findChromiumExecutable() {
  const baseDir = "/ms-playwright";
  if (!fs.existsSync(baseDir)) {
    throw new Error(`No existe ${baseDir} en el contenedor.`);
  }
  for (const entry of fs.readdirSync(baseDir).sort()) {
    if (entry.startsWith("chromium-")) {
      const candidate = path.join(baseDir, entry, "chrome-linux", "chrome");
      if (fs.existsSync(candidate)) {
        return candidate;
      }
    }
    if (entry.startsWith("chromium_headless_shell-")) {
      const candidate = path.join(baseDir, entry, "chrome-linux", "headless_shell");
      if (fs.existsSync(candidate)) {
        return candidate;
      }
    }
  }
  throw new Error("No se encontro ejecutable Chromium preinstalado en /ms-playwright.");
}

function loadHashCache(cachePath) {
  if (!fs.existsSync(cachePath)) {
    return {};
  }
  try {
    const st = fs.lstatSync(cachePath);
    if (st.isSymbolicLink() || !st.isFile()) {
      return {};
    }
    const parsed = JSON.parse(fs.readFileSync(cachePath, "utf8"));
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

function saveHashCache(cachePath, cacheObj) {
  if (fs.existsSync(cachePath) && fs.lstatSync(cachePath).isSymbolicLink()) {
    throw new Error(`Archivo de cache '${cachePath}' es un symlink no permitido.`);
  }
  const tmpPath = `${cachePath}.${crypto.randomUUID()}.tmp`;
  try {
    fs.writeFileSync(tmpPath, `${JSON.stringify(cacheObj, null, 2)}\n`, { encoding: "utf8", mode: 0o600 });
    fs.renameSync(tmpPath, cachePath);
  } finally {
    if (fs.existsSync(tmpPath)) {
      fs.unlinkSync(tmpPath);
    }
  }
}

function assertSafeOutputTarget(outPath) {
  if (fs.existsSync(outPath)) {
    const st = fs.lstatSync(outPath);
    if (st.isSymbolicLink() || !st.isFile()) {
      throw new Error(`Destino '${outPath}' no es un archivo regular seguro.`);
    }
  }
}

function writeNormalizedPngAtomic(rawBuf, outPath) {
  assertSafeOutputTarget(outPath);
  const { buffer, width, height } = normalizePngWith300Dpi(rawBuf);
  const tmpPath = `${outPath}.${crypto.randomUUID()}.tmp`;
  try {
    fs.writeFileSync(tmpPath, buffer);
    fs.renameSync(tmpPath, outPath);
    return { width, height, sha256: crypto.createHash("sha256").update(buffer).digest("hex") };
  } finally {
    if (fs.existsSync(tmpPath)) {
      fs.unlinkSync(tmpPath);
    }
  }
}

function renderSvgWithRsvg(srcPath, outPath, fileName) {
  const svgMarkup = fs.readFileSync(srcPath, "utf8");
  const vbWidth = validateSvgMarkup(svgMarkup, fileName);
  const zoom = Math.max(2, Math.ceil(MIN_DIAGRAM_WIDTH_PX / vbWidth));
  const rawTmp = `${outPath}.${crypto.randomUUID()}.rsvg.tmp`;

  try {
    execFileSync(
      "rsvg-convert",
      ["--dpi-x=300", "--dpi-y=300", `--zoom=${zoom}`, "--output", rawTmp, srcPath],
      { timeout: OP_TIMEOUT_MS, stdio: ["ignore", "pipe", "pipe"] }
    );
    const rawBuf = fs.readFileSync(rawTmp);
    return writeNormalizedPngAtomic(rawBuf, outPath);
  } finally {
    if (fs.existsSync(rawTmp)) {
      fs.unlinkSync(rawTmp);
    }
  }
}

function discoverSources(diagramDir) {
  const entries = fs.readdirSync(diagramDir).sort();
  const mmdFiles = [];
  const svgFiles = [];
  const seenBasenames = new Map();

  for (const name of entries) {
    if (!name.endsWith(".mmd") && !name.endsWith(".svg")) {
      continue;
    }
    const fullPath = path.join(diagramDir, name);
    const st = fs.lstatSync(fullPath);
    if (st.isSymbolicLink()) {
      throw new Error(`Archivo fuente '${name}' es un enlace simbolico no permitido.`);
    }
    if (!st.isFile()) {
      throw new Error(`Entrada '${name}' no es un archivo regular.`);
    }
    const base = name.replace(/\.(mmd|svg)$/, "");
    if (seenBasenames.has(base)) {
      throw new Error(`Colision de salida PNG entre '${seenBasenames.get(base)}' y '${name}'.`);
    }
    seenBasenames.set(base, name);

    if (name.endsWith(".mmd")) {
      mmdFiles.push(name);
    } else {
      svgFiles.push(name);
    }
  }

  return { mmdFiles, svgFiles };
}

function isCacheHit(fileName, srcHash, outPath, cache) {
  const entry = cache[fileName];
  if (!entry || entry.renderer_version !== RENDERER_VERSION || entry.src_sha256 !== srcHash) {
    return false;
  }
  if (!fs.existsSync(outPath) || !verifyExistingPng300Dpi(outPath)) {
    return false;
  }
  return sha256File(outPath) === entry.png_sha256;
}

async function renderMermaidBatch(diagramDir, jobs, cache) {
  if (jobs.length === 0) {
    return;
  }

  const mermaidJs = fs.readFileSync(mermaidBundlePath, "utf8");
  const executablePath = findChromiumExecutable();

  const browser = await chromium.launch({
    executablePath,
    headless: true,
    timeout: OP_TIMEOUT_MS,
    args: [
      "--no-sandbox",
      "--disable-setuid-sandbox",
      "--disable-dev-shm-usage",
      "--disable-gpu",
      "--font-render-hinting=none",
    ],
  });

  try {
    const context = await browser.newContext({
      viewport: { width: 1600, height: 1200 },
      deviceScaleFactor: 3,
    });
    const page = await context.newPage();
    page.setDefaultTimeout(OP_TIMEOUT_MS);
    await page.route("**/*", (route) => route.abort());

    const pageErrors = [];
    page.on("pageerror", (err) => pageErrors.push(err.message || String(err)));
    page.on("console", (msg) => {
      if (msg.type() === "error") {
        pageErrors.push(msg.text());
      }
    });

    const html = `<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="utf-8">
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:;">
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      background: #ffffff;
      padding: 24px;
      display: inline-block;
      font-family: "Liberation Sans", "DejaVu Sans", Arial, sans-serif;
    }
    #container {
      display: inline-flex;
      justify-content: center;
      align-items: center;
      min-width: 600px;
      padding: 16px;
      background: #ffffff;
    }
    #container svg {
      max-width: none !important;
      height: auto;
    }
  </style>
</head>
<body>
  <div id="container"></div>
  <script>${mermaidJs}</script>
  <script>
    mermaid.initialize({
      startOnLoad: false,
      securityLevel: "strict",
      theme: "neutral",
      flowchart: {
        useMaxWidth: false,
        htmlLabels: true,
        curve: "basis",
        padding: 16,
        subGraphTitleMargin: { top: 10, bottom: 16 }
      },
      themeVariables: {
        fontFamily: '"Liberation Sans", "DejaVu Sans", Arial, sans-serif',
        fontSize: "15px",
        primaryColor: "#f1f5f9",
        primaryTextColor: "#0f172a",
        primaryBorderColor: "#334155",
        lineColor: "#334155",
        secondaryColor: "#e2e8f0",
        tertiaryColor: "#f8fafc"
      }
    });
    window.__renderDiagram = async (code, idx) => {
      const container = document.getElementById("container");
      container.replaceChildren();
      const { svg } = await mermaid.render("mmd-svg-" + idx, code);
      const errTokens = ["Unsupported markdown", "Syntax error in text", "Parse error", "Lexical error"];
      for (const tok of errTokens) {
        if (svg.includes(tok)) {
          throw new Error("Mermaid detecto error de sintaxis: " + tok);
        }
      }
      const parsed = new DOMParser().parseFromString(svg, "image/svg+xml");
      if (parsed.querySelector("parsererror") || parsed.querySelector("script")) {
        throw new Error("Mermaid produjo un SVG invalido o con etiquetas prohibidas.");
      }
      const svgNode = document.importNode(parsed.documentElement, true);
      container.appendChild(svgNode);
      const svgEl = container.querySelector("svg");
      if (!svgEl) {
        throw new Error("Mermaid no produjo un elemento <svg> valido.");
      }
      if (
        svgEl.getAttribute("aria-roledescription") === "error" ||
        svgEl.querySelector(".error-icon, .error-text")
      ) {
        throw new Error("Mermaid renderizo un nodo de error.");
      }
      const rect = svgEl.getBoundingClientRect();
      if (!rect || rect.width <= 0 || rect.height <= 0) {
        throw new Error("Dimensiones del SVG renderizado nulas o invalidas.");
      }
      return { width: Math.ceil(rect.width), height: Math.ceil(rect.height) };
    };
  </script>
</body>
</html>`;

    await page.setContent(html, { waitUntil: "load" });

    for (let i = 0; i < jobs.length; i += 1) {
      const { file, srcPath, outPath, srcHash } = jobs[i];
      pageErrors.length = 0;

      const definition = fs.readFileSync(srcPath, "utf8");
      if (!definition.trim()) {
        throw new Error(`El archivo Mermaid '${file}' esta vacio.`);
      }

      const dims = await withTimeout(
        page.evaluate(({ code, idx }) => window.__renderDiagram(code, idx), { code: definition, idx: i }),
        OP_TIMEOUT_MS,
        `mermaid.render(${file})`
      );

      if (pageErrors.length > 0) {
        throw new Error(`Errores de ejecucion en navegador al renderizar '${file}': ${pageErrors.join("; ")}`);
      }

      const vpWidth = Math.max(1600, dims.width + 128);
      const vpHeight = Math.max(1200, dims.height + 128);
      await page.setViewportSize({ width: vpWidth, height: vpHeight });

      const locator = page.locator("#container");
      const rawBuf = await withTimeout(
        locator.screenshot({ type: "png" }),
        OP_TIMEOUT_MS,
        `screenshot(${file})`
      );

      const meta = writeNormalizedPngAtomic(rawBuf, outPath);
      if (meta.width < MIN_DIAGRAM_WIDTH_PX) {
        throw new Error(`Diagrama '${file}' genero ancho insuficiente (${meta.width}px < ${MIN_DIAGRAM_WIDTH_PX}px).`);
      }

      cache[file] = {
        renderer_version: RENDERER_VERSION,
        src_sha256: srcHash,
        png_sha256: meta.sha256,
        width: meta.width,
        height: meta.height,
        dpi: 300,
      };
      console.log(`Diagrama renderizado: ${path.relative(process.cwd(), outPath)} (${meta.width}x${meta.height}, 300 DPI)`);
    }

    await context.close();
  } finally {
    await browser.close();
  }
}

async function main() {
  const { force, targetDir } = parseCliArgs(process.argv.slice(2));
  const diagramDir = resolveConfinedDirectory(targetDir);
  const { mmdFiles, svgFiles } = discoverSources(diagramDir);

  if (mmdFiles.length === 0 && svgFiles.length === 0) {
    throw new Error(`Sin archivos .mmd ni .svg en '${diagramDir}'.`);
  }

  const cachePath = path.join(diagramDir, ".render-cache.json");
  const cache = loadHashCache(cachePath);
  let cacheDirty = false;

  const mmdJobs = [];
  for (const file of mmdFiles) {
    const srcPath = path.join(diagramDir, file);
    const outPath = path.join(diagramDir, file.replace(/\.mmd$/, ".png"));
    const srcHash = sha256File(srcPath);
    if (!force && isCacheHit(file, srcHash, outPath, cache)) {
      console.log(`Diagrama sin cambios (SHA-256 verificado): ${path.relative(process.cwd(), outPath)}`);
      continue;
    }
    mmdJobs.push({ file, srcPath, outPath, srcHash });
  }

  if (mmdJobs.length > 0) {
    await renderMermaidBatch(diagramDir, mmdJobs, cache);
    cacheDirty = true;
  }

  for (const file of svgFiles) {
    const srcPath = path.join(diagramDir, file);
    const outPath = path.join(diagramDir, file.replace(/\.svg$/, ".png"));
    const srcHash = sha256File(srcPath);
    if (!force && isCacheHit(file, srcHash, outPath, cache)) {
      console.log(`Artefacto SVG sin cambios (SHA-256 verificado): ${path.relative(process.cwd(), outPath)}`);
      continue;
    }
    const meta = renderSvgWithRsvg(srcPath, outPath, file);
    cache[file] = {
      renderer_version: RENDERER_VERSION,
      src_sha256: srcHash,
      png_sha256: meta.sha256,
      width: meta.width,
      height: meta.height,
      dpi: 300,
    };
    cacheDirty = true;
    console.log(`Artefacto SVG renderizado (rsvg-convert): ${path.relative(process.cwd(), outPath)} (${meta.width}x${meta.height}, 300 DPI)`);
  }

  if (cacheDirty) {
    saveHashCache(cachePath, cache);
  }
}

main().catch((err) => {
  console.error("ERROR renderizando diagramas:", err.message || err);
  process.exit(1);
});
