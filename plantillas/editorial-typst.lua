-- SPDX-License-Identifier: CC-BY-SA-4.0
-- Copyright (C) 2026 Jesús A. Palencia S.
-- Filtro Pandoc -> Typst para maquetación editorial 6"x9" (Digital e Imprenta) de "Fundamentos de TI" (2.ª Ed., 2026)

local stringify = pandoc.utils.stringify

local function is_image_src(block, suffix)
  if block.t == "Figure" then
    local found = false
    pandoc.walk_block(block, {
      Image = function(img)
        if img.src:sub(-#suffix) == suffix then
          found = true
        end
      end,
    })
    return found
  end
  if block.t == "Para" or block.t == "Plain" then
    for _, inl in ipairs(block.content) do
      if inl.t == "Image" and inl.src:sub(-#suffix) == suffix then
        return true
      end
    end
  end
  return false
end

local function compute_smart_colspecs(tbl)
  local ncols = #tbl.colspecs
  if ncols <= 1 then
    return tbl
  end

  local col_lengths = {}
  for i = 1, ncols do
    col_lengths[i] = {}
  end

  local function record_rows(rows, weight)
    for _, row in ipairs(rows) do
      for i, cell in ipairs(row.cells) do
        if i <= ncols then
          local txt = stringify(cell.contents)
          local len = math.max(utf8.len(txt) or #txt, 8)
          table.insert(col_lengths[i], len * weight)
        end
      end
    end
  end

  if tbl.head and tbl.head.rows then
    record_rows(tbl.head.rows, 0.85)
  end
  for _, body in ipairs(tbl.bodies) do
    if body.body then
      record_rows(body.body, 1.0)
    end
  end

  local scores = {}
  local total = 0
  for i = 1, ncols do
    local lens = col_lengths[i]
    if #lens == 0 then
      scores[i] = 1.0
    else
      table.sort(lens)
      local p75_idx = math.max(1, math.ceil(#lens * 0.75))
      local rep_len = lens[p75_idx]
      scores[i] = rep_len ^ 0.52
    end
    total = total + scores[i]
  end

  -- Límites proporcionales adaptados al número de columnas (3, 4 o 5 cols en caja de 4.5")
  local min_w = math.min(0.20, 0.82 / ncols)
  local max_w = ncols >= 4 and 0.42 or 0.52
  local widths = {}
  local sum_w = 0
  for i = 1, ncols do
    local w = scores[i] / total
    if w < min_w then w = min_w end
    if w > max_w then w = max_w end
    widths[i] = w
    sum_w = sum_w + w
  end

  for i = 1, ncols do
    local align = tbl.colspecs[i][1]
    tbl.colspecs[i] = { align, widths[i] / sum_w }
  end
  return tbl
end

local function trim_leading_spaces(inlines)
  local out = {}
  local skipping = true
  for _, el in ipairs(inlines) do
    if skipping and (el.t == "Space" or el.t == "SoftBreak") then
      -- omit leading whitespace
    else
      skipping = false
      table.insert(out, el)
    end
  end
  return out
end

local function extract_checklist_item_inlines(item_blocks)
  if #item_blocks ~= 1 then
    return nil
  end
  local first = item_blocks[1]
  if first.t ~= "Plain" and first.t ~= "Para" then
    return nil
  end
  local inls = first.content
  if #inls == 0 then
    return nil
  end
  -- Soporta tanto +task_lists (U+2610 '☐' / U+2612 '☒') como literal '[ ]'
  if inls[1].t == "Str" and (inls[1].text == "☐" or inls[1].text == "☒") then
    local rest = {}
    for k = 2, #inls do
      table.insert(rest, inls[k])
    end
    return trim_leading_spaces(rest), (inls[1].text == "☒")
  end
  if #inls >= 3 and inls[1].t == "Str" and inls[1].text == "[" and inls[2].t == "Space" and inls[3].t == "Str" and inls[3].text == "]" then
    local rest = {}
    for k = 4, #inls do
      table.insert(rest, inls[k])
    end
    return trim_leading_spaces(rest), false
  end
  return nil
end

local function transform_checklist_block(bl)
  local items = {}
  for _, item_blocks in ipairs(bl.content) do
    local rest, checked = extract_checklist_item_inlines(item_blocks)
    if not rest then
      return nil
    end
    table.insert(items, { inlines = rest, checked = checked })
  end
  if #items == 0 then
    return nil
  end

  local out = {}
  table.insert(out, pandoc.RawBlock("typst", "#checklist-group["))
  for _, it in ipairs(items) do
    local flag = it.checked and "true" or "false"
    table.insert(out, pandoc.RawBlock("typst", "#checklist-item(checked: " .. flag .. ")["))
    table.insert(out, pandoc.Plain(it.inlines))
    table.insert(out, pandoc.RawBlock("typst", "]"))
  end
  table.insert(out, pandoc.RawBlock("typst", "]"))
  return out
end

local function strip_trailing_colon(inlines)
  local copy = pandoc.List(inlines)
  if #copy > 0 and copy[#copy].t == "Str" then
    local txt = copy[#copy].text
    if txt:sub(-1) == ":" then
      local stripped = txt:sub(1, -2)
      if stripped == "" then
        copy:remove(#copy)
      else
        copy[#copy] = pandoc.Str(stripped)
      end
    end
  end
  return copy
end

local function transform_glossary_block(bl)
  local entries = {}
  for _, item_blocks in ipairs(bl.content) do
    if #item_blocks < 1 then
      return nil
    end
    local first = item_blocks[1]
    if (first.t ~= "Plain" and first.t ~= "Para") or #first.content == 0 or first.content[1].t ~= "Strong" then
      return nil
    end
    local term_inlines = strip_trailing_colon(first.content[1].content)
    local def_inlines = {}
    local trench_inlines = {}
    local found_trench = false

    for k = 2, #first.content do
      local el = first.content[k]
      if (not found_trench) and el.t == "Emph" and stringify(el):match("^En la trinchera:?$") then
        found_trench = true
      elseif found_trench then
        table.insert(trench_inlines, el)
      else
        table.insert(def_inlines, el)
      end
    end

    table.insert(entries, {
      term = term_inlines,
      def = trim_leading_spaces(def_inlines),
      trench = trim_leading_spaces(trench_inlines),
      has_trench = found_trench,
    })
  end

  if #entries == 0 then
    return nil
  end

  local out = {}
  for _, entry in ipairs(entries) do
    table.insert(out, pandoc.RawBlock("typst", "#glossary-entry(["))
    table.insert(out, pandoc.Plain(entry.term))
    table.insert(out, pandoc.RawBlock("typst", "], ["))
    table.insert(out, pandoc.Plain(entry.def))
    if entry.has_trench and #entry.trench > 0 then
      table.insert(out, pandoc.RawBlock("typst", "], trench: ["))
      table.insert(out, pandoc.Plain(entry.trench))
      table.insert(out, pandoc.RawBlock("typst", "])"))
    else
      table.insert(out, pandoc.RawBlock("typst", "])"))
    end
  end
  return out
end

local function enhance_blocks(blocks)
  local out = {}
  for _, b in ipairs(blocks) do
    if b.t == "Table" then
      table.insert(out, compute_smart_colspecs(b))
    elseif b.t == "Figure" then
      local updated = pandoc.walk_block(b, {
        Image = function(img)
          if not img.src:match("00%-portada%-2026%.png$") and not img.src:match("licencia%.png$") then
            img.attributes["width"] = "100%"
          end
          return img
        end,
      })
      table.insert(out, updated)
    else
      table.insert(out, b)
    end
  end
  return out
end

local function trim_trailing_hr(blocks)
  while #blocks > 0 and blocks[#blocks].t == "HorizontalRule" do
    table.remove(blocks)
  end
  return blocks
end

function Pandoc(doc)
  local blocks = enhance_blocks(doc.blocks)
  local result = {}
  local i = 1
  local n = #blocks
  local entered_mainmatter = false
  local inserted_toc = false
  local in_glossary = false

  while i <= n do
    local b = blocks[i]

    -- 1. Omitir '# Preliminares' y portada inline (la plantilla controla la portada según modo digital/imprenta)
    if b.t == "Header" and b.level == 1 and stringify(b) == "Preliminares" then
      i = i + 1

    elseif is_image_src(b, "00-portada-2026.png") then
      i = i + 1

    -- 2. 'Créditos y Licencia' -> página legal con sello vectorial CC BY-SA 4.0
    elseif b.t == "Header" and b.level == 2 and stringify(b):match("^Créditos") then
      local section_blocks = {}
      i = i + 1
      while i <= n do
        local cur = blocks[i]
        if cur.t == "Header" and cur.level <= 2 then
          break
        end
        if is_image_src(cur, "licencia.png") then
          table.insert(section_blocks, pandoc.RawBlock("typst", "#cc-badge-vector()"))
        else
          table.insert(section_blocks, cur)
        end
        i = i + 1
      end
      trim_trailing_hr(section_blocks)
      table.insert(result, pandoc.RawBlock("typst", "#colophon-page["))
      for _, sb in ipairs(section_blocks) do
        table.insert(result, sb)
      end
      table.insert(result, pandoc.RawBlock("typst", "]"))

    -- 3. 'Dedicatoria' -> página editorial minimalista + Tabla de Contenido viva
    elseif b.t == "Header" and b.level == 2 and stringify(b):match("^Dedicatoria") then
      local section_blocks = {}
      i = i + 1
      while i <= n do
        local cur = blocks[i]
        if cur.t == "Header" and cur.level <= 2 then
          break
        end
        table.insert(section_blocks, cur)
        i = i + 1
      end
      trim_trailing_hr(section_blocks)
      table.insert(result, pandoc.RawBlock("typst", "#dedication-page["))
      for _, sb in ipairs(section_blocks) do
        table.insert(result, sb)
      end
      table.insert(result, pandoc.RawBlock("typst", "]"))
      table.insert(result, pandoc.RawBlock("typst", "#book-toc()"))
      inserted_toc = true

    -- 4. Prefacio (H2 en preliminares -> abre sección con numeración romana)
    elseif (not entered_mainmatter) and b.t == "Header" and b.level == 2 and stringify(b):match("^Prefacio") then
      if not inserted_toc then
        table.insert(result, pandoc.RawBlock("typst", "#book-toc()"))
        inserted_toc = true
      end
      table.insert(result, pandoc.RawBlock("typst", "#section-break()\n#section-mode.update(\"preface\")"))
      table.insert(result, b)
      i = i + 1

    -- 5. Primera Parte ('# Parte I — ...') -> transición top-level a numeración arábiga desde 1
    elseif (not entered_mainmatter) and b.t == "Header" and b.level == 1 and stringify(b):match("^Parte ") then
      entered_mainmatter = true
      in_glossary = false
      table.insert(
        result,
        pandoc.RawBlock(
          "typst",
          "#section-break()\n#set page(numbering: \"1\")\n#counter(page).update(1)\n#section-mode.update(\"main\")"
        )
      )
      table.insert(result, b)
      i = i + 1

    -- 6. Partes subsiguientes o Anexo (H1)
    elseif b.t == "Header" and b.level == 1 then
      in_glossary = false
      table.insert(result, pandoc.RawBlock("typst", "#section-break()"))
      table.insert(result, b)
      i = i + 1

    -- 7. Capítulos o Glosario (H2 en cuerpo principal)
    elseif entered_mainmatter and b.t == "Header" and b.level == 2 then
      in_glossary = stringify(b):match("^Glosario") ~= nil
      table.insert(result, pandoc.RawBlock("typst", "#section-break()"))
      table.insert(result, b)
      i = i + 1

    -- 8. Glosario: convertir lista de 60 términos en fichas editoriales con etiqueta 'En la trinchera'
    elseif in_glossary and b.t == "BulletList" then
      local gloss = transform_glossary_block(b)
      if gloss then
        for _, gb in ipairs(gloss) do
          table.insert(result, gb)
        end
      else
        table.insert(result, b)
      end
      i = i + 1

    -- 9. Checklists interactivas/imprimibles (- [ ] en Cap. 20)
    elseif b.t == "BulletList" then
      local chk = transform_checklist_block(b)
      if chk then
        for _, cb in ipairs(chk) do
          table.insert(result, cb)
        end
      else
        table.insert(result, b)
      end
      i = i + 1

    else
      table.insert(result, b)
      i = i + 1
    end
  end

  return pandoc.Pandoc(result, doc.meta)
end
