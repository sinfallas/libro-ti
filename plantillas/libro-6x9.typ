// SPDX-License-Identifier: CC-BY-SA-4.0
// Copyright (C) 2026 Jesús A. Palencia S.
// Plantilla editorial Typst 6" x 9" (15,24 x 22,86 cm) — Digital e Imprenta (KDP/Lulu)
// "Fundamentos de TI: Un recorrido por las excentricidades de un entorno de TI" (2.ª Ed., 2026)

// --- 1. Modo de edición parametrizable ("digital" | "print") y aviso opcional de muestra ---
#let edition-mode = "$if(edition-mode)$$edition-mode$$else$digital$endif$"
#let is-print     = (edition-mode == "print")
#let is-sample    = "$if(sample-edition)$$sample-edition$$else$false$endif$" == "true"

// --- 2. Paleta editorial armonizada con la portada oficial (00-portada-2026.svg) ---
#let brand-deep     = rgb("#0b2e2c")
#let brand-primary  = rgb("#134e48")
#let brand-accent   = rgb("#0f766e")
#let brand-glow     = rgb("#5eead4")
#let surface-tint   = rgb("#f2faf9")
#let surface-badge  = rgb("#e3f4f1")
#let surface-code   = rgb("#edf6f5")
#let border-subtle  = rgb("#c9e1dd")
#let border-soft    = rgb("#e0eeec")
#let ink-body       = rgb("#1b2222")
#let ink-muted      = rgb("#526362")

// --- 3. Familias tipográficas editoriales ---
#let font-serif = ("Libertinus Serif", "Liberation Serif")
#let font-sans  = ("Inter", "Liberation Sans")
#let font-mono  = ("JetBrains Mono", "DejaVu Sans Mono")

// --- 4. Imposición recto/verso pura (imprenta) o flujo continuo sin blancos (digital) ---
#let section-mode = state("section-mode", "front") // "front" | "toc" | "preface" | "main"

#let section-break() = {
  if is-print {
    [#metadata("br") <recto-before>]
    pagebreak(to: "odd", weak: true)
    [#metadata("ar") <recto-after>]
  } else {
    pagebreak(weak: true)
  }
}

#let is-skipped-blank-page(pg) = {
  if not is-print { return false }
  let befores = query(<recto-before>)
  let afters  = query(<recto-after>)
  let count   = calc.min(befores.len(), afters.len())
  let blank   = false
  for idx in range(count) {
    let b-pg = befores.at(idx).location().page()
    let a-pg = afters.at(idx).location().page()
    if b-pg < pg and pg < a-pg {
      blank = true
      break
    }
  }
  blank
}

// Helper recursivo para extraer texto plano desde content en encabezados Typst
#let extract-plain-text(elem) = {
  if type(elem) == str {
    elem
  } else if elem.has("text") {
    elem.text
  } else if elem.has("children") {
    elem.children.map(extract-plain-text).join("")
  } else if elem.has("body") {
    extract-plain-text(elem.body)
  } else if elem == [ ] {
    " "
  } else {
    ""
  }
}

// Trunca limpiamente en limite de palabra cuando un titulo excede el ancho de encabezado
#let truncate-words(txt, max-len) = {
  let chars = txt.clusters()
  if chars.len() <= max-len { return txt }
  let words = txt.split(" ")
  let acc = ""
  for w in words {
    let cand = if acc == "" { w } else { acc + " " + w }
    if cand.clusters().len() > max-len - 1 {
      break
    }
    acc = cand
  }
  if acc == "" {
    chars.slice(0, max-len - 1).join("") + "…"
  } else {
    acc + "…"
  }
}

// Formatea títulos largos de capítulo para encabezado vivo en una sola línea limpia
#let compact-running-title(raw-title) = {
  let clean = raw-title.trim()
  let max-len = if is-print { 52 } else { 40 }
  let chap-match = clean.match(regex("^Capítulo\\s+(\\d+)\\.\\s*(.+)$$"))
  if chap-match != none {
    let num = chap-match.captures.at(0)
    let ttl = chap-match.captures.at(1)
    let short-ttl = if ttl.clusters().len() > max-len and ttl.contains(":") {
      ttl.split(":").at(0).trim()
    } else {
      ttl
    }
    let final-ttl = truncate-words(short-ttl, max-len)
    [#text(weight: "semibold", fill: brand-accent)[CAP. #num] #h(4pt)·#h(4pt) #final-ttl]
  } else if clean.starts-with("Glosario") {
    [#text(weight: "semibold", fill: brand-accent)[ANEXO] #h(4pt)·#h(4pt) Glosario Técnico Comentado]
  } else {
    [#truncate-words(clean, max-len)]
  }
}

// Esquinas arquitectónicas en L con precisión de píxel (eco de la portada)
#let corner-tl(size: 16pt, stroke: 1.2pt + border-subtle) = box(
  width: size, height: size, stroke: (top: stroke, left: stroke),
)
#let corner-tr(size: 16pt, stroke: 1.2pt + border-subtle) = box(
  width: size, height: size, stroke: (top: stroke, right: stroke),
)
#let corner-bl(size: 16pt, stroke: 1.2pt + border-subtle) = box(
  width: size, height: size, stroke: (bottom: stroke, left: stroke),
)
#let corner-br(size: 16pt, stroke: 1.2pt + border-subtle) = box(
  width: size, height: size, stroke: (bottom: stroke, right: stroke),
)

// Ornamento geométrico de rombo (eco directo del motivo gráfico de la portada)
#let diamond-divider(width: 48%) = {
  align(center)[
    #v(0.55em)
    #box(width: width)[
      #grid(
        columns: (1fr, auto, 1fr),
        align: horizon,
        column-gutter: 8pt,
        line(length: 100%, stroke: 0.5pt + border-subtle),
        rotate(45deg, rect(width: 4.5pt, height: 4.5pt, fill: brand-accent)),
        line(length: 100%, stroke: 0.5pt + border-subtle),
      )
    ]
    #v(0.55em)
  ]
}

#let horizontalrule = diamond-divider(width: 42%)

// Sello vectorial CC BY-SA 4.0 armonizado con la identidad esmeralda del libro
#let cc-circle(label, inverted: false) = box(
  width: 22pt,
  height: 22pt,
  radius: 11pt,
  fill: if inverted { brand-deep } else { white },
  stroke: 1.2pt + brand-deep,
  align(center + horizon)[
    #text(
      font: font-sans,
      size: 7.4pt,
      weight: "bold",
      tracking: 0.2pt,
      fill: if inverted { brand-glow } else { brand-deep },
      hyphenate: false,
    )[#label]
  ],
)

#let cc-badge-vector() = {
  v(0.5em)
  block(
    width: 100%,
    fill: surface-tint,
    stroke: (left: 2.5pt + brand-accent, rest: 0.55pt + border-subtle),
    radius: (right: 3.5pt),
    inset: (x: 10pt, y: 8pt),
    breakable: false,
  )[
    #grid(
      columns: (auto, 1fr),
      column-gutter: 11pt,
      align: horizon,
      stack(
        dir: ltr,
        spacing: 4pt,
        cc-circle("CC", inverted: true),
        cc-circle("BY"),
        cc-circle("SA"),
      ),
      stack(
        dir: ttb,
        spacing: 3pt,
        text(font: font-sans, size: 7.6pt, weight: "bold", tracking: 1.4pt, fill: brand-deep, hyphenate: false)[
          CREATIVE COMMONS · CC BY-SA 4.0
        ],
        text(font: font-sans, size: 7.4pt, fill: ink-muted, hyphenate: false)[
          Atribución-CompartirIgual 4.0 Internacional · Obra Cultural Libre
        ],
      ),
    )
  ]
  v(0.5em)
}

// --- 5. Metadatos del documento PDF ---
#set document(
  title: "$if(title)$$title$$else$Fundamentos de TI$endif$",
  author: "$if(author)$$for(author)$$author$$sep$, $endfor$$else$Jesús A. Palencia S.$endif$",
)

// --- 6. Configuración global de página 6" x 9" (márgenes en espejo en imprenta, simétricos en digital) ---
#set page(
  width: 6in,
  height: 9in,
  margin: if is-print {
    (inside: 0.85in, outside: 0.65in, top: 0.84in, bottom: 0.86in)
  } else {
    (x: 0.75in, top: 0.84in, bottom: 0.86in)
  },
  numbering: "i",
  header-ascent: 28%,
  footer-descent: 30%,
  header: context {
    let pg = here().page()
    if is-skipped-blank-page(pg) { return }

    let mode = section-mode.get()
    if mode == "front" { return }

    // Suprimir encabezado vivo en Portadillas de Parte/Anexo (H1), aperturas de Capítulo/Prefacio (H2) y TOC pág. 1
    let has-h1  = query(heading.where(level: 1)).any(h => h.location().page() == pg)
    let has-h2  = query(heading.where(level: 2)).any(h => h.location().page() == pg)
    let has-toc = query(<toc-start>).any(m => m.location().page() == pg)
    if has-h1 or has-h2 or has-toc { return }

    let header-right = if mode == "toc" {
      [#text(tracking: 1.1pt, weight: "medium")[CONTENIDO]]
    } else {
      let h2-before = query(selector(heading.where(level: 2)).before(here()))
      if h2-before.len() > 0 {
        compact-running-title(extract-plain-text(h2-before.last().body))
      } else {
        []
      }
    }

    set text(font: font-sans, size: 7.2pt, fill: ink-muted, hyphenate: false)
    block(
      width: 100%,
      inset: (bottom: 4.5pt),
      stroke: (bottom: 0.45pt + border-subtle),
    )[
      #if is-print {
        if calc.even(pg) {
          align(left)[#text(tracking: 1.1pt, weight: "medium")[FUNDAMENTOS DE TI · 2.ª EDICIÓN]]
        } else {
          align(right)[#header-right]
        }
      } else {
        grid(
          columns: (auto, 1fr),
          column-gutter: 8pt,
          align: (left, right),
          text(tracking: 0.9pt, weight: "medium")[FUNDAMENTOS DE TI],
          header-right,
        )
      }
    ]
  },
  footer: context {
    let pg = here().page()
    if is-skipped-blank-page(pg) { return }

    let mode = section-mode.get()
    if mode == "front" { return }

    let has-h1 = query(heading.where(level: 1)).any(h => h.location().page() == pg)
    if has-h1 { return }

    let has-h2  = query(heading.where(level: 2)).any(h => h.location().page() == pg)
    let has-toc = query(<toc-start>).any(m => m.location().page() == pg)
    let pg-label = counter(page).display(page.numbering)

    set text(font: font-sans, size: 8.2pt, fill: ink-muted, weight: "medium")
    if (not is-print) or has-h2 or has-toc {
      align(center)[#pg-label]
    } else if calc.even(pg) {
      align(left)[#pg-label]
    } else {
      align(right)[#pg-label]
    }
  },
)

// --- 7. Tipografía base, microtipografía en español y ritmo vertical ---
#set text(
  font: font-serif,
  size: 10.1pt,
  fill: ink-body,
  lang: "es",
  region: "ES",
  hyphenate: true,
)

#set smartquote(enabled: true, quotes: ("“", "”"))

#set par(
  justify: true,
  leading: 0.63em,
  spacing: 0.86em,
  linebreaks: "optimized",
)

#set list(
  indent: 0.45em,
  body-indent: 0.55em,
  spacing: 0.52em,
  marker: text(fill: brand-accent, size: 8.5pt)[▪],
)

#set enum(
  indent: 0.45em,
  body-indent: 0.55em,
  spacing: 0.52em,
  numbering: n => text(font: font-sans, size: 8.8pt, weight: "bold", fill: brand-accent)[#n.],
)

#show raw.where(block: false): it => box(
  fill: surface-code,
  inset: (x: 2.2pt, y: 0.8pt),
  outset: (y: 1pt),
  radius: 2pt,
  text(font: font-mono, size: 0.84em, fill: brand-deep)[#it],
)

// Bloques de plantilla operativa (Caps. 18 y 19) -> Fichas enmarcadas íntegras listas para copiar/imprimir
#show raw.where(block: true): it => block(
  width: 100%,
  above: 1.0em,
  below: 1.15em,
  stroke: 0.65pt + border-subtle,
  radius: 3.5pt,
  clip: true,
  breakable: false,
)[
  #block(
    width: 100%,
    fill: brand-deep,
    inset: (x: 9pt, y: 5pt),
  )[
    #text(
      font: font-sans,
      size: 6.9pt,
      weight: "bold",
      tracking: 1.8pt,
      fill: brand-glow,
      hyphenate: false,
    )[PLANTILLA OPERATIVA · LISTA PARA COPIAR O IMPRIMIR]
  ]
  #block(
    width: 100%,
    fill: surface-tint,
    inset: (x: 9pt, y: 8pt),
  )[
    #set text(font: font-mono, size: 7.1pt, fill: brand-deep, hyphenate: false)
    #set par(justify: false, leading: 0.60em, spacing: 0.25em, linebreaks: "simple")
    #for ln in it.text.split("\n") {
      if ln.starts-with("#") {
        block(above: 0.35em, below: 0.22em)[#text(weight: "bold", fill: brand-primary)[#ln]]
      } else if ln.trim() == "" {
        v(0.22em)
      } else {
        block(above: 0pt, below: 0.2em)[#ln]
      }
    }
  ]
]

#show link: it => {
  if type(it.dest) == str {
    text(fill: brand-accent)[#it]
  } else {
    it
  }
}

// --- 8. Citas y epígrafes editoriales ---
#show quote.where(block: true): it => block(
  width: 100%,
  inset: (left: 11pt, right: 10pt, top: 8pt, bottom: 8pt),
  above: 1.05em,
  below: 1.05em,
  fill: surface-tint,
  stroke: (left: 2.5pt + brand-accent),
  radius: (right: 3pt),
  breakable: false,
)[
  #set text(font: font-serif, size: 9.8pt, fill: brand-deep)
  #set par(leading: 0.62em, justify: true)
  #it.body
]

// --- 9. Tablas editoriales con cabecera esmeralda y filas alternadas ---
#show figure.where(kind: table): it => {
  set block(breakable: true)
  v(0.45em)
  it
  v(0.55em)
}

#set table(
  inset: (x: 5.5pt, y: 5.2pt),
  stroke: (x, y) => (
    top: if y == 0 { 0.8pt + brand-deep } else { none },
    bottom: if y == 0 { 1pt + brand-deep } else { 0.45pt + border-subtle },
    left: none,
    right: none,
  ),
  fill: (x, y) => if y == 0 {
    brand-primary
  } else if calc.odd(y) {
    white
  } else {
    surface-tint
  },
)

#show table: it => {
  set text(font: font-sans, size: 7.8pt, fill: ink-body, hyphenate: false)
  set par(justify: false, leading: 0.54em, spacing: 0.4em, linebreaks: "simple")
  it
}

#show table.cell.where(y: 0): set text(
  font: font-sans,
  size: 7.6pt,
  weight: "bold",
  fill: white,
  hyphenate: false,
)

// --- 10. Figuras y diagramas técnicos (300 DPI enmarcados) ---
#show figure.where(kind: image): it => {
  block(
    width: 100%,
    above: 1.0em,
    below: 1.15em,
    breakable: false,
  )[
    #align(center)[
      #box(
        width: 100%,
        fill: white,
        stroke: 0.6pt + border-subtle,
        radius: 4pt,
        inset: 5pt,
      )[
        #align(center)[#it.body]
      ]
      #if it.caption != none {
        v(5pt)
        block(width: 96%)[
          #set text(font: font-sans, size: 8pt, fill: ink-muted, hyphenate: false)
          #set par(justify: false, leading: 0.5em)
          #text(weight: "bold", fill: brand-primary)[Figura #context it.counter.display().]
          #h(3pt)
          #it.caption.body
        ]
      }
    ]
  ]
}

// --- 11. Bloques editoriales dedicados: Checklists (Cap. 20) y Glosario (Cap. 21) ---

#let checklist-group(body) = block(
  width: 100%,
  above: 0.55em,
  below: 1.0em,
  stroke: (top: 0.7pt + border-subtle, bottom: 0.7pt + border-subtle),
  inset: (y: 2pt),
)[#body]

#let checklist-item(checked: false, body) = block(
  width: 100%,
  breakable: false,
  above: 0pt,
  below: 0pt,
  inset: (top: 5pt, bottom: 5.5pt, x: 2pt),
  stroke: (bottom: 0.35pt + border-soft),
)[
  #grid(
    columns: (14pt, 1fr),
    column-gutter: 5pt,
    align: (left + top, left + top),
    move(dy: 1.8pt)[
      #box(
        width: 8.8pt,
        height: 8.8pt,
        radius: 1.5pt,
        fill: if checked { brand-accent } else { white },
        stroke: 0.95pt + brand-accent,
      )
    ],
    {
      set text(font: font-serif, size: 9.6pt, fill: ink-body)
      set par(justify: true, leading: 0.58em, spacing: 0.4em)
      body
    },
  )
]

#let glossary-entry(term, def, trench: none) = block(
  width: 100%,
  breakable: false,
  above: 0pt,
  below: 0pt,
  inset: (top: 6.5pt, bottom: 7.5pt),
  stroke: (bottom: 0.4pt + border-soft),
)[
  #block(above: 0pt, below: 3pt)[
    #set par(justify: false, leading: 0.48em)
    #text(font: font-sans, size: 9pt, weight: "bold", fill: brand-deep, hyphenate: false)[#term]
  ]
  #pad(left: 0.65em)[
    #set text(font: font-serif, size: 9.4pt, fill: ink-body)
    #set par(justify: true, leading: 0.58em, spacing: 0.45em)
    #def
    #if trench != none [
      #v(3.5pt)
      #box(
        fill: surface-badge,
        stroke: 0.4pt + border-subtle,
        inset: (x: 4.5pt, y: 1.4pt),
        outset: (y: 0.8pt),
        radius: 2pt,
        text(font: font-sans, size: 6.5pt, weight: "bold", tracking: 0.8pt, fill: brand-primary, hyphenate: false)[EN LA TRINCHERA],
      )
      #h(4pt)
      #text(size: 9.2pt, fill: brand-deep)[#trench]
    ]
  ]
]

// --- 12. Jerarquía de Encabezados (sin guionado en títulos) ---

// H1: Portadilla de Parte o Anexo (página dedicada completa)
#show heading.where(level: 1): it => {
  let raw-txt = extract-plain-text(it.body).trim()
  let m-part  = raw-txt.match(regex("^Parte\\s+([IVX]+)\\s*[—–-]\\s*(.+)$$"))
  let m-anexo = raw-txt.match(regex("^Anexo\\s*[—–-]\\s*(.+)$$"))

  let badge-label = if m-part != none {
    "PARTE " + m-part.captures.at(0)
  } else if m-anexo != none {
    "ANEXO"
  } else {
    ""
  }
  let big-glyph = if m-part != none {
    m-part.captures.at(0)
  } else if m-anexo != none {
    "A"
  } else {
    ""
  }
  let part-title = if m-part != none {
    m-part.captures.at(1)
  } else if m-anexo != none {
    m-anexo.captures.at(0)
  } else {
    raw-txt
  }

  block(width: 100%, height: 96%)[
    #place(top + right)[#corner-tr(size: 18pt, stroke: 1.35pt + brand-accent)]
    #place(bottom + left)[#corner-bl(size: 18pt, stroke: 1.35pt + brand-accent)]

    #v(19%)
    #if badge-label != "" {
      stack(
        dir: ttb,
        spacing: 12pt,
        box(
          fill: brand-deep,
          inset: (x: 11pt, y: 4.5pt),
          radius: 2.5pt,
          text(font: font-sans, size: 8.5pt, weight: "bold", tracking: 2.8pt, fill: brand-glow, hyphenate: false)[#badge-label],
        ),
        text(font: font-serif, size: 54pt, weight: "bold", fill: border-subtle, hyphenate: false)[#big-glyph],
      )
      v(8pt)
    }

    #block(width: 96%)[
      #set par(justify: false, leading: 0.58em)
      #text(font: font-serif, size: 22pt, weight: "bold", fill: brand-deep, hyphenate: false)[#part-title]
    ]

    #v(14pt)
    #grid(
      columns: (42pt, auto, 1fr),
      align: horizon,
      column-gutter: 6pt,
      line(length: 100%, stroke: 2.2pt + brand-accent),
      rotate(45deg, rect(width: 4.5pt, height: 4.5pt, fill: brand-accent)),
      line(length: 100%, stroke: 0.6pt + border-subtle),
    )
  ]
}

// H2: Apertura de Capítulo, Prefacio o Glosario
#show heading.where(level: 2): it => {
  let raw-txt = extract-plain-text(it.body).trim()
  let m = raw-txt.match(regex("^Capítulo\\s+(\\d+)\\.\\s*(.+)$$"))

  let eyebrow = if m != none {
    "CAPÍTULO " + m.captures.at(0)
  } else if raw-txt.starts-with("Prefacio") {
    "PRELIMINARES"
  } else if raw-txt.starts-with("Glosario") {
    "ANEXO TERMINOLÓGICO"
  } else {
    "SECCIÓN"
  }
  let display-title = if m != none { m.captures.at(1) } else { raw-txt }
  let balanced-title = display-title.replace(regex("\\s+(\\S+)$$"), m => "\u{00A0}" + m.captures.at(0))

  block(width: 100%, sticky: true, above: 0pt, below: 1.5em)[
    #v(12pt)
    #text(
      font: font-sans,
      size: 8.3pt,
      weight: "bold",
      tracking: 2.4pt,
      fill: brand-accent,
      hyphenate: false,
    )[#eyebrow]
    #v(6pt)
    #block(width: 100%)[
      #set par(justify: false, leading: 0.56em)
      #text(
        font: font-serif,
        size: 18.8pt,
        weight: "bold",
        fill: brand-deep,
        hyphenate: false,
      )[#balanced-title]
    ]
    #v(10pt)
    #grid(
      columns: (38pt, 1fr),
      align: horizon,
      line(length: 100%, stroke: 2.2pt + brand-accent),
      line(length: 100%, stroke: 0.55pt + border-subtle),
    )
  ]
}

// H3: Los 4 bloques estructurales del capítulo
#show heading.where(level: 3): it => {
  block(sticky: true, above: 1.55em, below: 0.55em)[
    #set par(justify: false, leading: 0.54em)
    #text(font: font-sans, size: 11pt, weight: "bold", fill: brand-primary, hyphenate: false)[#it.body]
  ]
}

// H4: Subdivisiones operativas (Pasos, Señales de alerta temprana, Checklists)
#show heading.where(level: 4): it => {
  block(sticky: true, above: 1.2em, below: 0.45em)[
    #set par(justify: false, leading: 0.52em)
    #text(font: font-sans, size: 9.5pt, weight: "semibold", fill: brand-accent, hyphenate: false)[#it.body]
  ]
}

// --- 13. Preliminares: Créditos, Dedicatoria y Tabla de Contenido ---

#let colophon-page(body) = {
  pagebreak()
  section-mode.update("front")
  block(width: 100%)[
    #text(font: font-sans, size: 7.8pt, weight: "bold", tracking: 2.2pt, fill: brand-accent, hyphenate: false)[CRÉDITOS Y LICENCIA]
    #v(4pt)
    #line(length: 100%, stroke: 0.6pt + border-subtle)
    #v(8pt)
    #set text(font: font-serif, size: 8.7pt, fill: ink-body)
    #set par(leading: 0.58em, spacing: 0.74em, justify: true)
    #show quote.where(block: true): q => block(
      width: 100%,
      inset: (left: 9pt, right: 8pt, y: 6.5pt),
      above: 0.85em,
      below: 0.4em,
      fill: surface-tint,
      stroke: (left: 2pt + brand-accent),
      radius: (right: 2.5pt),
    )[
      #set text(size: 8.1pt, fill: ink-muted)
      #set par(leading: 0.52em, justify: true)
      #q.body
    ]
    #body
  ]
}

#let dedication-page(body) = {
  section-break()
  section-mode.update("front")
  v(24%)
  pad(left: 16%)[
    #align(left)[
      #rotate(45deg, rect(width: 5pt, height: 5pt, fill: brand-accent))
      #v(10pt)
      #text(font: font-sans, size: 7.6pt, weight: "bold", tracking: 2.4pt, fill: brand-accent, hyphenate: false)[DEDICATORIA]
      #v(10pt)
      #set text(font: font-serif, size: 10.4pt, style: "italic", fill: brand-deep, hyphenate: false)
      #set par(justify: false, leading: 0.72em, spacing: 0.95em)
      #body
    ]
  ]
}

#let book-toc() = {
  section-break()
  section-mode.update("toc")
  [#metadata("toc") <toc-start>]
  block(width: 100%, below: 1.3em)[
    #v(12pt)
    #text(font: font-sans, size: 8.3pt, weight: "bold", tracking: 2.4pt, fill: brand-accent, hyphenate: false)[ÍNDICE GENERAL]
    #v(6pt)
    #text(font: font-serif, size: 19.5pt, weight: "bold", fill: brand-deep, hyphenate: false)[Contenido]
    #v(10pt)
    #grid(
      columns: (38pt, 1fr),
      align: horizon,
      line(length: 100%, stroke: 2.2pt + brand-accent),
      line(length: 100%, stroke: 0.55pt + border-subtle),
    )
  ]

  show outline.entry.where(level: 1): it => {
    v(10pt, weak: true)
    block(sticky: true, above: 0pt, below: 0pt)[
      #link(it.element.location())[
        #grid(
          columns: (1fr, auto),
          column-gutter: 8pt,
          align: (left + bottom, right + bottom),
          text(font: font-sans, size: 8.8pt, weight: "bold", fill: brand-deep, hyphenate: false)[#it.body],
          text(font: font-sans, size: 8.6pt, weight: "bold", fill: brand-accent)[#it.page],
        )
      ]
      #v(2pt)
      #line(length: 100%, stroke: 0.45pt + border-subtle)
    ]
  }

  show outline.entry.where(level: 2): it => {
    v(5pt, weak: true)
    link(it.element.location())[
      #grid(
        columns: (1fr, auto),
        column-gutter: 6pt,
        align: (left + bottom, right + bottom),
        text(font: font-serif, size: 9.4pt, weight: "semibold", fill: brand-primary, hyphenate: false)[
          #it.body #box(width: 1fr, repeat(gap: 2.6pt)[#text(fill: border-subtle, weight: "regular")[.]])
        ],
        text(font: font-sans, size: 8.3pt, weight: "semibold", fill: ink-body)[#it.page],
      )
    ]
  }

  show outline.entry.where(level: 3): it => {
    v(2.2pt, weak: true)
    pad(left: 1.0em)[
      #link(it.element.location())[
        #grid(
          columns: (1fr, auto),
          column-gutter: 6pt,
          align: (left + bottom, right + bottom),
          text(font: font-serif, size: 8.4pt, fill: ink-muted, hyphenate: false)[
            #it.body #box(width: 1fr, repeat(gap: 2.6pt)[#text(fill: border-subtle)[.]])
          ],
          text(font: font-sans, size: 7.9pt, fill: ink-muted)[#it.page],
        )
      ]
    ]
  }

  outline(title: none, depth: 3, indent: 1em)

  if is-sample [
    #v(1fr)
    #block(
      width: 100%,
      inset: (top: 8pt),
      stroke: (top: 0.45pt + border-subtle),
    )[
      #set text(font: font-sans, size: 7.4pt, style: "italic", fill: ink-muted, hyphenate: false)
      #set par(justify: false, leading: 0.52em)
      Muestra gratuita (formato 6" × 9"): incluye portada, preliminares, índice, Parte I y Capítulo 1 completos. La edición completa reúne 4 Partes, 20 Capítulos, 16 diagramas técnicos a 300 DPI y un Glosario comentado de 60 términos.
    ]
  ]
}

// =========================================================================
// APERTURA DEL LIBRO: PORTADA (SOLO DIGITAL) -> PORTADILLA -> CUERPO
// =========================================================================

#if not is-print [
  #page(width: 6in, height: 9in, margin: 0pt, header: none, footer: none)[
    #image("../diagramas/00-portada-2026.png", width: 100%, height: 100%, fit: "cover")
  ]
]

// Portadilla / Página de título (pág. 1 en Imprenta, pág. 2 en Digital)
#counter(page).update(1)
#section-mode.update("front")
#block(width: 100%, height: 98%)[
  #place(top + left)[#corner-tl(size: 16pt, stroke: 1.1pt + border-subtle)]
  #place(top + right)[#corner-tr(size: 16pt, stroke: 1.1pt + border-subtle)]
  #place(bottom + left)[#corner-bl(size: 16pt, stroke: 1.1pt + border-subtle)]
  #place(bottom + right)[#corner-br(size: 16pt, stroke: 1.1pt + border-subtle)]

  #align(center)[
    #v(14%)
    #box(
      fill: surface-tint,
      stroke: 0.7pt + border-subtle,
      inset: (x: 11pt, y: 4.5pt),
      radius: 2.5pt,
      text(font: font-sans, size: 7.8pt, weight: "bold", tracking: 2.6pt, fill: brand-accent, hyphenate: false)[SEGUNDA EDICIÓN · 2026],
    )

    #v(26pt)
    #text(font: font-serif, size: 28pt, weight: "bold", tracking: 1.2pt, fill: brand-deep, hyphenate: false)[FUNDAMENTOS]
    #v(-4pt)
    #text(font: font-serif, size: 17pt, weight: "regular", tracking: 3.5pt, fill: ink-muted, hyphenate: false)[DE]
    #v(-4pt)
    #text(font: font-serif, size: 42pt, weight: "bold", tracking: 2.2pt, fill: brand-deep, hyphenate: false)[TI]

    #v(14pt)
    #block(width: 84%)[
      #set par(justify: false, leading: 0.6em)
      #text(font: font-serif, size: 12pt, style: "italic", fill: brand-primary, hyphenate: false)[
        Un recorrido por las excentricidades de un entorno de TI
      ]
    ]

    #v(12pt)
    #diamond-divider(width: 52%)
    #v(6pt)
    #text(font: font-sans, size: 6.7pt, weight: "semibold", tracking: 1.9pt, fill: ink-muted, hyphenate: false)[
      INFRAESTRUCTURA · CIBERSEGURIDAD · OPERACIONES · GOBIERNO
    ]

    #v(1fr)
    #line(length: 34%, stroke: 0.6pt + border-subtle)
    #v(10pt)
    #text(font: font-serif, size: 13pt, tracking: 1.4pt, fill: brand-deep, hyphenate: false)[JESÚS A. PALENCIA S.]
    #v(4pt)
    #text(font: font-mono, size: 7pt, tracking: 1.2pt, fill: brand-accent, hyphenate: false)[EDICIÓN ABIERTA · BOOKS AS CODE · CC BY-SA 4.0]
    #v(8%)
  ]
]

$body$
