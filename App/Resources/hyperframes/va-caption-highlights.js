// Per-word caption highlights on the motion runtime's page: styles picked words in each caption with their own font
// (for example a bundled script font like Caveat or Pacifico), colour, outline and size scale while surrounding words
// keep the base caption style. Works identically in the editor's live WebKit preview and saved video captures.
//
// Reads window.__VA_CAPTION_HIGHLIGHTS__:
//   { items: { "cap:...": [wordIndex, ...] }, style: { fontFamily, fontFile, fontWeight, textColor, outlineColor, scale, bold, italic } }
(function () {
  'use strict'
  if (window.__vaCaptionHighlights) return
  const VERSION = 'vahl2'
  const cfg = () => window.__VA_CAPTION_HIGHLIGHTS__ || null
  const loadedFonts = new Map()

  function hash(s) {
    let h = 2166136261
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) }
    return (h >>> 0).toString(36)
  }

  function ensureFont(style) {
    if (!style || !style.fontFamily || !style.fontFile) return Promise.resolve()
    const fam = style.fontFamily
    const weight = style.bold ? 800 : (style.fontWeight || 400)
    const italic = style.italic === true ? 'italic' : 'normal'
    const key = fam + '|' + style.fontFile + '|' + weight + '|' + italic
    if (loadedFonts.has(key)) return loadedFonts.get(key)
    const p = (async () => {
      try {
        const url = 'va://font/' + encodeURIComponent(style.fontFile)
        // Register both regular and bold descriptors on the same face file so any weight picks it up cleanly
        const f1 = new FontFace(fam, `url("${url}")`, { weight: '100 900', style: 'normal' })
        await f1.load()
        document.fonts.add(f1)
      } catch (_) {}
    })()
    loadedFonts.set(key, p)
    return p
  }

  function ensureAllFonts(data) {
    if (!data) return Promise.resolve()
    const list = []
    if (data.style) list.push(ensureFont(data.style))
    if (data.wordStyles && typeof data.wordStyles === 'object') {
      for (const id in data.wordStyles) {
        const perItem = data.wordStyles[id]
        if (!perItem || typeof perItem !== 'object') continue
        for (const idx in perItem) list.push(ensureFont(perItem[idx]))
      }
    }
    return list.length ? Promise.all(list) : Promise.resolve()
  }

  function clearSpan(w) {
    if (!w.hasAttribute('data-va-hl')) return
    w.removeAttribute('data-va-hl')
    for (const prop of [
      'font-family', 'color', 'font-size', 'font-weight', 'font-style',
      'line-height', 'vertical-align', '-webkit-text-stroke', 'paint-order', 'text-shadow',
      'padding-left', 'padding-right', 'padding-top', 'padding-bottom',
      'background', 'border-radius', 'text-decoration', 'text-decoration-thickness', 'text-underline-offset', 'position',
    ]) {
      w.style.removeProperty(prop)
    }
    const emo = w.querySelector('[data-va-hl-emo]')
    if (emo) emo.remove()
  }

  function outlineShadow(color) {
    if (!color) return ''
    const c = color
    return [
      `-2px -2px 0 ${c}`, `2px -2px 0 ${c}`, `-2px 2px 0 ${c}`, `2px 2px 0 ${c}`,
      `0 -2.5px 0 ${c}`, `0 2.5px 0 ${c}`, `-2.5px 0 0 ${c}`, `2.5px 0 0 ${c}`,
      `0 3px 6px rgba(0,0,0,0.45)`,
    ].join(', ')
  }

  function styleSpan(w, style) {
    w.setAttribute('data-va-hl', '1')
    if (style.fontFamily) {
      w.style.setProperty('font-family', `"${style.fontFamily.replace(/"/g, '\\"')}", cursive, sans-serif`, 'important')
    } else {
      w.style.removeProperty('font-family')
    }
    if (style.textColor) {
      w.style.setProperty('color', style.textColor, 'important')
    }
    const scale = typeof style.scale === 'number' && isFinite(style.scale) ? style.scale : 1.35
    w.style.setProperty('font-size', `${Math.round(scale * 100)}%`, 'important')
    w.style.setProperty('line-height', '0.95', 'important')
    w.style.setProperty('vertical-align', 'baseline', 'important')
    if (style.bold === true) {
      w.style.setProperty('font-weight', '800', 'important')
    } else if (style.fontWeight) {
      w.style.setProperty('font-weight', String(style.fontWeight), 'important')
    } else {
      w.style.removeProperty('font-weight')
    }
    if (style.italic === true) {
      w.style.setProperty('font-style', 'italic', 'important')
    } else if (style.italic === false) {
      w.style.setProperty('font-style', 'normal', 'important')
    } else {
      w.style.removeProperty('font-style')
    }
    const glowPart = typeof style.glowColor === 'string' && style.glowColor
      ? `0 0 0.28em ${style.glowColor}, 0 0 0.12em ${style.glowColor}`
      : ''
    if (typeof style.outlineColor === 'string') {
      if (style.outlineColor === '') {
        w.style.setProperty('-webkit-text-stroke', '0px transparent', 'important')
        w.style.setProperty('text-shadow', glowPart || 'none', 'important')
      } else {
        w.style.setProperty('-webkit-text-stroke', `3px ${style.outlineColor}`, 'important')
        w.style.setProperty('paint-order', 'stroke fill', 'important')
        const base = outlineShadow(style.outlineColor)
        w.style.setProperty('text-shadow', glowPart ? `${base}, ${glowPart}` : base, 'important')
      }
    } else if (glowPart) {
      w.style.setProperty('text-shadow', glowPart, 'important')
    }
    if (typeof style.backgroundColor === 'string' && style.backgroundColor) {
      w.style.setProperty('background', style.backgroundColor, 'important')
      w.style.setProperty('border-radius', '0.22em', 'important')
      w.style.setProperty('padding-left', '0.18em', 'important')
      w.style.setProperty('padding-right', '0.18em', 'important')
      w.style.setProperty('padding-top', '0.04em', 'important')
      w.style.setProperty('padding-bottom', '0.04em', 'important')
    } else {
      w.style.removeProperty('background')
      w.style.removeProperty('border-radius')
      w.style.removeProperty('padding-top')
      w.style.removeProperty('padding-bottom')
      if (style.fontFamily) {
        w.style.setProperty('padding-left', '0.06em', 'important')
        w.style.setProperty('padding-right', '0.08em', 'important')
      } else {
        w.style.removeProperty('padding-left')
        w.style.removeProperty('padding-right')
      }
    }
    if (style.underline === true) {
      w.style.setProperty('text-decoration', 'underline', 'important')
      w.style.setProperty('text-decoration-thickness', '0.07em', 'important')
      w.style.setProperty('text-underline-offset', '0.14em', 'important')
    } else {
      w.style.removeProperty('text-decoration')
      w.style.removeProperty('text-decoration-thickness')
      w.style.removeProperty('text-underline-offset')
    }
    const existingEmo = w.querySelector('[data-va-hl-emo]')
    if (typeof style.emoji === 'string' && style.emoji) {
      w.style.setProperty('position', 'relative', 'important')
      const emoEl = existingEmo || document.createElement('span')
      emoEl.setAttribute('data-va-hl-emo', '1')
      emoEl.textContent = style.emoji
      emoEl.style.cssText = 'position:absolute;left:50%;bottom:98%;transform:translateX(-50%);font-size:0.85em;line-height:1;font-family:"Apple Color Emoji","Noto Color Emoji",sans-serif;text-shadow:none;-webkit-text-stroke:0;pointer-events:none;font-style:normal;text-decoration:none;'
      if (!existingEmo) w.appendChild(emoEl)
    } else if (existingEmo) {
      existingEmo.remove()
    }
  }

  let given = new Set()
  function applyAll() {
    const data = cfg()
    const items = (data && data.items && typeof data.items === 'object') ? data.items : null
    const style = (data && data.style && typeof data.style === 'object') ? data.style : {}
    const wordStyles = (data && data.wordStyles && typeof data.wordStyles === 'object') ? data.wordStyles : null
    const now = new Set()
    if (items) {
      for (const id in items) {
        const list = items[id]
        if (!Array.isArray(list) || !list.length) continue
        const el = document.querySelector('[data-item="' + CSS.escape(id) + '"]')
        if (!el) continue
        const root = el.shadowRoot || el
        const spans = [...root.querySelectorAll('.w')].filter((w) => !w.closest('[data-va-sub]') && w.textContent.trim())
        const picked = new Set(list)
        const itemOverrides = wordStyles && wordStyles[id] && typeof wordStyles[id] === 'object' ? wordStyles[id] : null
        for (let i = 0; i < spans.length; i++) {
          if (picked.has(i)) {
            const ov = itemOverrides && itemOverrides[String(i)]
            styleSpan(spans[i], ov ? { ...style, ...ov } : style)
          } else {
            clearSpan(spans[i])
          }
        }
        now.add(el)
      }
    }
    for (const el of given) {
      if (now.has(el)) continue
      const root = el.shadowRoot || el
      for (const w of root.querySelectorAll('.w[data-va-hl]')) clearSpan(w)
    }
    given = now
  }

  function wrap(m) {
    if (!m || m.__vaCaptionHighlights) return m
    m.__vaCaptionHighlights = true
    const seek = m.seek.bind(m), bounds = m.bounds.bind(m), plan = m.plan.bind(m)
    const update = typeof m.update === 'function' ? m.update.bind(m) : null
    m.seek = async (t) => {
      const data = cfg()
      if (data) await ensureAllFonts(data)
      applyAll()
      await seek(t)
      applyAll()
    }
    m.bounds = (ids, t) => { applyAll(); return bounds(ids, t) }
    if (update) m.update = (doc) => { update(doc); applyAll() }
    m.plan = (times) => plan(times).map((frame) => {
      const data = cfg()
      if (!data || !data.items || !frame || !Array.isArray(frame.items)) return frame
      const styleKey = JSON.stringify(data.style || {})
      const ws = data.wordStyles && typeof data.wordStyles === 'object' ? data.wordStyles : null
      for (const it of frame.items) {
        const list = data.items[it.id]
        if (!Array.isArray(list) || !list.length) continue
        const itemWs = ws && ws[it.id] ? JSON.stringify(ws[it.id]) : ''
        const mark = '|' + VERSION + ':' + hash(list.join(',') + '|' + styleKey + '|' + itemWs)
        it.sig = it.sig + mark
        if (typeof it.rest === 'string') it.rest = it.rest + mark
      }
      return frame
    })
    return m
  }

  const prior = Object.getOwnPropertyDescriptor(window, '__motion')
  let current = null
  Object.defineProperty(window, '__motion', {
    configurable: true,
    get: () => (prior && prior.get ? prior.get() : current),
    set: (m) => { const mine = wrap(m); if (prior && prior.set) prior.set(mine); else current = mine },
  })
  window.__vaCaptionHighlights = { applyAll, ensureFont }
})()
