// Single Line captions on the motion runtime's page: each caption's words one at a time, each alone in the middle of
// where the caption sits, as it's said, drawn white.
//
// Each caption's words and their times come worked out (window.__VA_CAPTION_ONE__: {item id: {s, d, f, w: [[a, b,
// letters]…], x: [its words]}}, by CaptionAnimations.singleLineTable). This runs after the animations' script
// (va-caption-moves.js, which puts an Out or a Loop on the same captions and takes its own pose off every seek): it cuts
// the caption to the word showing (clip-path), moves that word to the middle of the caption's words (adding to the
// animations' translate), and turns every painted pixel white (filter), keeping how see-through each one is. It also
// tells the page's planner which word each frame shows (window.__motion.plan), so a capture of one word isn't used for
// another.
//
// The editor's preview can't blend inside one web view either, so it shows two (TimelineCaptions): the page of everything
// with these captions hidden (window.__VA_CAPTION_ONE_MODE__ "hide"), and over it a page of these captions alone
// ("only"), its layer laid on with a difference blend. The saved video's pages leave items out with their own CSS instead
// (MotionOverlay.page) and set no mode.
(function () {
  'use strict'
  if (window.__vaCaptionOne) return
  const VERSION = 'vaone5'
  const BIG = 100000
  const table = () => window.__VA_CAPTION_ONE__ || null

  /** The word showing `t` seconds in (the runtime's frame at or before t): the last whose time has come (the first
   *  before any has); null while the caption doesn't show. */
  function wordAt(e, t) {
    const n = Math.floor(t * e.f + 1e-9), at = n / e.f
    if (!(at >= e.s - 1e-6 && at < e.s + e.d - 1e-6) || !e.w || !e.w.length) return null
    const local = at - e.s
    let k = 0
    for (let i = 0; i < e.w.length; i++) if (e.w[i][0] <= local + 1e-6) k = i
    return k
  }

  /** The caption's letters (not spaces) in reading order, each one's rect in the element's own px (as
   *  va-caption-moves.js finds them: a bilingual second line and Typing's cursor left out). */
  function letters(el, k, origin) {
    const out = [], range = document.createRange()
    const split = typeof Intl !== 'undefined' && Intl.Segmenter ? new Intl.Segmenter(undefined, { granularity: 'grapheme' }) : null
    const walk = (root) => {
      const w = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT)
      for (let n = w.nextNode(); n; n = w.nextNode()) {
        if (n.nodeType === 1) { if (n.shadowRoot) walk(n.shadowRoot); continue }
        const parent = n.parentElement
        if (!parent || parent.closest('style, script, [data-va-cursor], [data-va-sub]')) continue
        const text = n.textContent
        if (!text || !text.trim()) continue
        const parts = split ? [...split.segment(text)].map((g) => [g.index, g.segment]) : [...text].map((c, i) => [i, c])
        for (const [i, g] of parts) {
          if (!g.trim()) continue
          range.setStart(n, i); range.setEnd(n, i + g.length)
          const r = range.getBoundingClientRect()
          if (r.width < 0.5 || r.height < 0.5) continue
          out.push({ x0: (r.left - origin.x) / k, y0: (r.top - origin.y) / k, x1: (r.right - origin.x) / k, y1: (r.bottom - origin.y) / k })
        }
      }
    }
    walk(el.shadowRoot || el)
    return out
  }

  const box = (ls) => ls.reduce((b, l) => ({ x0: Math.min(b.x0, l.x0), y0: Math.min(b.y0, l.y0), x1: Math.max(b.x1, l.x1), y1: Math.max(b.y1, l.y1) }),
    { x0: Infinity, y0: Infinity, x1: -Infinity, y1: -Infinity })

  /** The letters of word `k`: its share of the caption's letters by the words' own letter counts (a style that drops or
   *  adds a mark keeps each word's share). */
  function wordLetters(ls, words, k) {
    const total = words.reduce((s, w) => s + w[2], 0)
    if (!(total > 0) || !ls.length) return []
    let before = 0
    for (let i = 0; i < k; i++) before += words[i][2]
    const scale = ls.length / total
    const a = Math.round(before * scale), b = Math.max(a + 1, Math.round((before + words[k][2]) * scale))
    return ls.slice(a, Math.min(ls.length, b))
  }

  /** Marks put on an element, so they come off when it's no longer a Single Line caption showing. */
  const mine = new WeakMap()
  // (the letters alone: a style's outline, shadow and glow drawn white too made each word a blob)
  // (and no box or highlight behind it: drawn white, it hid the word it was behind)
  const PLAIN = '*, *::before, *::after { -webkit-text-stroke: 0 !important; text-stroke: 0 !important; text-shadow: none !important; ' +
    'box-shadow: none !important; filter: none !important; background: none !important; backdrop-filter: none !important; ' +
    '-webkit-backdrop-filter: none !important; border-color: transparent !important; }'
  function plain(el, on) {
    const root = el.shadowRoot || el, had = root.querySelector('style[data-va-one]')
    if (on && !had) { const st = document.createElement('style'); st.setAttribute('data-va-one', ''); st.textContent = PLAIN; root.appendChild(st) }
    if (!on && had) had.remove()
  }
  function undo(el) {
    const m = mine.get(el)
    plain(el, false)
    if (!m) return
    const s = el.style
    if (s.clipPath === m.clip) { s.clipPath = ''; s.webkitClipPath = '' }
    if (s.translate === m.translate) s.translate = m.before
    if (s.filter === m.filter) s.filter = m.filterBefore
    if (m.sub) m.sub.el.style.translate = m.sub.before
    for (const w of m.others || []) w.style.visibility = ''
    mine.delete(el)
  }

  /** The words' boxes as drawn (the element's own px, untransformed): the runtime's own word spans when there's one for
   *  each word (punctuation a style leaves out and capitals that change a word's length can't shift them), otherwise
   *  the letters shared out by each word's letters (its marks left out when that's what the page drew). */
  function words(el, e, z, origin) {
    const rect = (b) => ({ x0: (b.left - origin.x) / z, y0: (b.top - origin.y) / z, x1: (b.right - origin.x) / z, y1: (b.bottom - origin.y) / z })
    const root = el.shadowRoot || el
    const spans = [...root.querySelectorAll('.w')].filter((w) => !w.closest('[data-va-sub]') && w.textContent.trim())
    if (spans.length === e.w.length) {
      const out = spans.map((w) => { const b = rect(w.getBoundingClientRect()); return b.x1 - b.x0 >= 0.5 ? b : null })
      out.spans = spans
      return out
    }
    const ls = letters(el, z, origin)
    const counts = (n) => n.reduce((t, c) => t + c, 0)
    let n = e.w.map((w) => w[2])
    if (counts(n) !== ls.length && Array.isArray(e.x)) {
      // (the page's letters without the words' marks: a style that leaves out punctuation)
      const marks = e.x.map((t) => [...String(t)].filter((c) => /[\p{L}\p{N}]/u.test(c)).length)
      if (counts(marks) === ls.length) n = marks
    }
    return n.map((_, k) => { const l = wordLetters(ls, n.map((c) => [0, 0, c]), k); return l.length ? box(l) : null })
  }

  /** Boxes in rows (a new row where one's middle is below the row's bottom), each row's top and bottom. */
  function rows(bs) {
    const out = []
    for (const b of bs) {
      if (!b) continue
      const last = out[out.length - 1], mid = (b.y0 + b.y1) / 2
      if (last && mid < last.y1 && mid > last.y0) { last.y0 = Math.min(last.y0, b.y0); last.y1 = Math.max(last.y1, b.y1); last.n.push(b) } else out.push({ y0: b.y0, y1: b.y1, n: [b] })
    }
    return out
  }

  function apply(el, e, k) {
    undo(el)
    plain(el, true)
    const s = el.style
    // measured as drawn without the animations' move, turn and size (a turned caption's rects aren't the element's own px)
    const moved = { translate: s.translate, rotate: s.rotate, scale: s.scale }
    s.translate = ''; s.rotate = ''; s.scale = ''
    const w = el.offsetWidth || 1, r = el.getBoundingClientRect(), z = r.width / w || 1
    const bs = words(el, e, z, { x: r.left, y: r.top })
    // a bilingual caption's second line (va-caption-subs.js): kept whole, where it was, under the word
    const sub = (el.shadowRoot || el).querySelector('[data-va-sub]')
    const sb = sub && sub.textContent.trim() ? sub.getBoundingClientRect() : null
    const subBox = sb && sb.width >= 0.5 ? { x0: (sb.left - r.left) / z, y0: (sb.top - r.top) / z, x1: (sb.right - r.left) / z, y1: (sb.bottom - r.top) / z } : null
    s.translate = moved.translate; s.rotate = moved.rotate; s.scale = moved.scale
    const one = bs[k]
    if (!one) return
    const all = box(bs.filter(Boolean))
    // cut to the word: halfway to the words beside it on its row and to the rows above and below (room for an outline
    // or a glow, not another word's letters)
    const rs = rows(bs), row = rs.findIndex((x) => x.n.includes(one)), line = rs[row]
    const tall = line.y1 - line.y0, pad = Math.max(2, tall * 0.25)
    const at = line.n.indexOf(one), prev = line.n[at - 1], next = line.n[at + 1]
    const left = prev ? (prev.x1 + one.x0) / 2 : one.x0 - pad
    const right = next ? (one.x1 + next.x0) / 2 : one.x1 + pad
    const top = row > 0 ? (rs[row - 1].y1 + line.y0) / 2 : line.y0 - pad
    const bottom = row < rs.length - 1 ? (line.y1 + rs[row + 1].y0) / 2 : line.y1 + pad
    const lx = (all.x0 + all.x1) / 2 - (one.x0 + one.x1) / 2, ly = (all.y0 + all.y1) / 2 - (one.y0 + one.y1) / 2
    let clip = `polygon(${left}px ${top}px, ${right}px ${top}px, ${right}px ${bottom}px, ${left}px ${bottom}px`
    // (the second line moved back by the word's step, so it stays put, and its own place in the cut: a second rectangle
    // joined to the first by a seam with no width)
    let subMoved = null, others = []
    // (the other words hidden outright where the runtime's word spans are there: with a second line kept, its moved
    // rectangle could reach another row's letters)
    if (bs.spans) {
      bs.spans.forEach((w, i) => { if (i !== k && w.style.visibility !== 'hidden') { others.push(w); w.style.visibility = 'hidden' } })
    }
    if (subBox) {
      subMoved = { el: sub, before: sub.style.translate || '' }
      sub.style.translate = `${(-lx).toFixed(3)}px ${(-ly).toFixed(3)}px`
      const p = Math.max(2, (subBox.y1 - subBox.y0) * 0.25)
      const x0 = subBox.x0 - lx - p, x1 = subBox.x1 - lx + p, y0 = subBox.y0 - ly - p, y1 = subBox.y1 - ly + p
      clip += `, ${left}px ${top}px, ${x0}px ${y0}px, ${x1}px ${y0}px, ${x1}px ${y1}px, ${x0}px ${y1}px, ${x0}px ${y0}px`
    }
    clip += ')'
    // (a wipe or a type-on of the animations' cuts this caption too: the word's own cut stands for it)
    s.clipPath = clip; s.webkitClipPath = clip
    // to the middle of the caption's words: that step in the element's own px, turned and sized as the animations turn
    // and size it, added to their move (the translate is laid on outside the turn and the size)
    const before = s.translate || ''
    const [bx, by] = before ? before.split(/\s+/).map((v) => parseFloat(v) || 0) : [0, 0]
    const turn = (parseFloat(s.rotate) || 0) * Math.PI / 180
    const [sx, sy] = s.scale ? (() => { const v = s.scale.split(/\s+/).map(parseFloat); return [v[0] || 1, v.length > 1 ? v[1] || 1 : v[0] || 1] })() : [1, 1]
    const dx = Math.cos(turn) * sx * lx - Math.sin(turn) * sy * ly, dy = Math.sin(turn) * sx * lx + Math.cos(turn) * sy * ly
    s.translate = `${(bx + dx).toFixed(3)}px ${((by || 0) + dy).toFixed(3)}px`
    // every painted pixel white, as see-through as it was (the difference blend inverts what's behind it by that much)
    const filterBefore = s.filter || ''
    s.filter = (filterBefore ? filterBefore + ' ' : '') + 'brightness(0) invert(1)'
    mine.set(el, { clip: s.clipPath, translate: s.translate, before, filter: s.filter, filterBefore, sub: subMoved, others })
  }

  let shownAt = null
  let shown = new Set()
  /** The elements this page's mode hid ("hide": the Single Line captions; "only": everything else). */
  let hidden = new Set()
  function hideFor(tab) {
    const mode = window.__VA_CAPTION_ONE_MODE__, now = new Set()
    if (mode === 'hide' || mode === 'only') {
      for (const el of document.querySelectorAll('[data-item]')) {
        const one = Object.prototype.hasOwnProperty.call(tab, el.getAttribute('data-item'))
        if (mode === 'hide' ? one : !one) { el.style.visibility = 'hidden'; now.add(el) }
      }
    }
    for (const el of hidden) if (!now.has(el)) el.style.visibility = ''
    hidden = now
  }
  function applyAll(t) {
    const tab = table() || {}, now = new Set()
    shownAt = t
    hideFor(tab)
    if (window.__VA_CAPTION_ONE_MODE__ === 'hide') {
      for (const el of shown) undo(el)
      shown = now
      return
    }
    for (const id in tab) {
      const el = document.querySelector('[data-item="' + CSS.escape(id) + '"]')
      if (!el) continue
      const k = el.style.display === 'none' ? null : wordAt(tab[id], t)
      if (k === null) { undo(el); continue }
      apply(el, tab[id], k)
      now.add(el)
    }
    for (const el of shown) if (!now.has(el)) undo(el)
    shown = now
  }

  function wrap(m) {
    if (!m || m.__vaCaptionOne) return m
    m.__vaCaptionOne = true
    const seek = m.seek.bind(m), bounds = m.bounds.bind(m), plan = m.plan.bind(m)
    m.seek = async (t) => { await seek(t); applyAll(t) }
    // (the animations' script puts its pose for another time on and back to measure: this one's marks go back on after)
    m.bounds = (ids, t) => {
      const out = bounds(ids, t)
      if (t !== undefined && t !== shownAt && shownAt !== null) applyAll(shownAt)
      return out
    }
    m.plan = (times) => plan(times).map((frame) => {
      const tab = table()
      if (!tab || !frame || !Array.isArray(frame.items)) return frame
      for (const it of frame.items) {
        const e = tab[it.id], k = e ? wordAt(e, frame.t) : null
        if (k === null) continue
        it.sig = it.sig + '|' + VERSION + ':w' + k
        // (never its rest picture moved or faded: that picture is the whole caption, not this word)
        delete it.m; delete it.rest; delete it.at; delete it.c; delete it.a
      }
      return frame
    })
    return m
  }

  // the runtime's page sets window.__motion (again on each boot): the scripts before this one wrap it first, then this
  // one wraps what they give, so its seek runs after theirs
  const prior = Object.getOwnPropertyDescriptor(window, '__motion')
  let current = null
  Object.defineProperty(window, '__motion', {
    configurable: true,
    get: () => current,
    set: (m) => {
      if (prior && prior.set) { prior.set(m); current = wrap(prior.get ? prior.get() : m) } else current = wrap(m)
    },
  })
  window.__vaCaptionOne = { wordAt, wordLetters, applyAll }
})()
