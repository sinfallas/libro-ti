-- SPDX-License-Identifier: CC-BY-SA-4.0
-- Copyright (C) 2026 Jesús A. Palencia S.
-- Filtro Pandoc -> EPUB 3 para "Fundamentos de TI" (2.ª Ed., 2026)
-- Evita portada duplicada (ya incrustada con --epub-cover-image), conserva limpieza en Créditos
-- y estiliza la etiqueta "En la trinchera" en el Glosario.

local stringify = pandoc.utils.stringify

local function is_cover_block(block)
  if block.t == "Figure" then
    local found = false
    pandoc.walk_block(block, {
      Image = function(img)
        if img.src:match("00%-portada%-2026%.png$") then
          found = true
        end
      end,
    })
    return found
  end
  if block.t == "Para" or block.t == "Plain" then
    for _, inl in ipairs(block.content) do
      if inl.t == "Image" and inl.src:match("00%-portada%-2026%.png$") then
        return true
      end
    end
  end
  return false
end

local function style_glossary_inlines(inlines)
  local out = pandoc.List()
  for _, el in ipairs(inlines) do
    if el.t == "Emph" and stringify(el):match("^En la trinchera:?$") then
      out:insert(pandoc.LineBreak())
      out:insert(pandoc.RawInline("html", '<span class="trench-tag">En la trinchera</span>'))
    else
      out:insert(el)
    end
  end
  return out
end

function Pandoc(doc)
  local result = {}
  local in_glossary = false

  for _, b in ipairs(doc.blocks) do
    if b.t == "Header" and b.level == 1 and stringify(b) == "Preliminares" then
      -- Omitir divisor redundante '# Preliminares' en el spine EPUB (abre en Portada -> Créditos)
    elseif is_cover_block(b) then
      -- Omitir portada inline duplicada (Pandoc ya la inserta via --epub-cover-image)
    elseif b.t == "Header" and b.level == 2 then
      in_glossary = stringify(b):match("^Glosario") ~= nil
      table.insert(result, b)
    elseif in_glossary and b.t == "BulletList" then
      local styled_items = {}
      for _, item_blocks in ipairs(b.content) do
        local new_item = {}
        for _, ib in ipairs(item_blocks) do
          if ib.t == "Para" then
            table.insert(new_item, pandoc.Para(style_glossary_inlines(ib.content)))
          elseif ib.t == "Plain" then
            table.insert(new_item, pandoc.Plain(style_glossary_inlines(ib.content)))
          else
            table.insert(new_item, ib)
          end
        end
        table.insert(styled_items, new_item)
      end
      table.insert(result, pandoc.BulletList(styled_items))
    else
      table.insert(result, b)
    end
  end

  return pandoc.Pandoc(result, doc.meta)
end
