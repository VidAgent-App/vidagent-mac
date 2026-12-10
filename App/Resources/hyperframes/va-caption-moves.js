// Caption animations on the motion runtime's page: every caption's In, Out and Loop (the texts' own animations:
// CaptionAnimations.swift) and Typing, put on each caption item's element as the page is sought. The pose of every
// caption at every frame comes worked out by the app (window.__VA_CAPTION_MOVES__, from TextAnimations); this only draws
// it, the same in the editor's preview and the saved video's captures. It moves, turns and
// sizes the element with the CSS `translate`, `rotate` and `scale` the runtime never sets (about the middle of the
// caption's words), fades and blurs it with `filter`, and cuts it with `clip-path` for a wipe, a type-on and Typing (its
// letters one by one, timed to its words, with a cursor; a bilingual caption's second line is left out of the letters and
// shows once they're all out). It also tells the page's planner which frames these change (window.__motion.plan), so a
// capture made for one pose isn't used for another, and pads a blurred caption's measured bounds.
(function () {
  'use strict'
  if (window.__vaCaptionMoves) return
  const STILL = [1, 0, 0, 1, 0, 0, 1, 1, 1]
  const VERSION = 'vacm1'
  const BIG = 100000
  const table = () => window.__VA_CAPTION_MOVES__ || null

  /** Typing `local` seconds into a caption: the share of its letters out, each word's typed over the start of its
   *  time as it's said (a letter every 0.06 s, at least 0.12 s a word, never past the word's end). The typing family's
   *  other ways come on the caption's entry `e` (CaptionAnimations.typingStyle): tr seconds a letter, tm the least a
   *  word takes, tw a word at a time (whole as it's said), te [from, length] erased again from `from`, a letter at a
   *  time. Without them it's Typing as it always was. */
  function typing(words, local, e) {
    const rate = e && e.tr > 0 ? e.tr : 0.06, least = e && e.tm > 0 ? e.tm : 0.12, whole = !!(e && e.tw)
    let total = 0, done = 0
    for (const [a, b, n] of words) {
      total += n
      if (whole) { done += local >= a ? n : 0; continue }
      const span = Math.max(0.01, Math.min(Math.max(0.01, b - a), Math.max(least, rate * n)))
      done += local >= a + span ? n : local > a ? n * (local - a) / span : 0
    }
    if (!(total > 0)) return 1
    let out = Math.floor(done + 1e-6)
    if (e && Array.isArray(e.te) && local >= e.te[0]) {
      const gone = Math.min(1, (local - e.te[0]) / Math.max(0.01, e.te[1]))
      out = Math.min(out, Math.floor(total * (1 - gone) + 1e-6))
    }
    return out / total
  }

  /** A caption's pose at t: the frame's [opacity, dx, dy, scale, turn, blur, wipe, typed, squash], what's typed
   *  (a share of its letters) and whether Typing's cursor shows; null while it doesn't show. The frame is the runtime's
   *  (it seeks to the frame at or before t, and shows an item from a microsecond before its start to one before its end). */
  function poseAt(e, t) {
    const n = Math.floor(t * e.f + 1e-9), at = n / e.f
    if (!(at >= e.s - 1e-6 && at < e.s + e.d - 1e-6)) return null
    const p = e.p[String(n - e.o)] || STILL
    let typed = p[7], cursor = false
    if (e.t) {
      const share = typing(e.t, at - e.s, e)
      typed = Math.min(typed, share)
      cursor = share < 1 && e.tc !== 0
    }
    return { p, typed, cursor }
  }
  const still = (q) => !q || (!q.cursor && q.typed >= 1 && q.p.every((v, i) => v === STILL[i]))
  // (with this script's version: a change to how it draws makes new captures, not old ones reused)
  const keyOf = (q) => VERSION + ':' + q.p.join(',') + ';' + q.typed.toFixed(4) + (q.cursor ? 'c' : '')

  function reset(el) {
    const s = el.style
    if (s.translate) s.translate = ''
    if (s.rotate) s.rotate = ''
    if (s.scale) s.scale = ''
    if (s.filter) s.filter = ''
    if (s.clipPath) { s.clipPath = ''; s.webkitClipPath = '' }
    const root = el.shadowRoot || el, c = root.querySelector('[data-va-cursor]')
    if (c) c.remove()
  }

  /** The caption's letters (not spaces) in reading order: each one's rect in the element's own px, and its colour. */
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
        let colour = null
        for (const [i, g] of parts) {
          if (!g.trim()) continue
          range.setStart(n, i); range.setEnd(n, i + g.length)
          const r = range.getBoundingClientRect()
          if (r.width < 0.5 || r.height < 0.5) continue
          colour = colour || getComputedStyle(parent).color
          out.push({ x0: (r.left - origin.x) / k, y0: (r.top - origin.y) / k, x1: (r.right - origin.x) / k, y1: (r.bottom - origin.y) / k, colour })
        }
      }
    }
    walk(el.shadowRoot || el)
    return out
  }

  /** The letters in lines (a new line where a letter's middle is below the line's bottom). */
  function lines(ls) {
    const out = []
    for (const l of ls) {
      const last = out[out.length - 1], mid = (l.y0 + l.y1) / 2
      if (last && mid < last.y1 && mid > last.y0) { last.y0 = Math.min(last.y0, l.y0); last.y1 = Math.max(last.y1, l.y1); last.n.push(l) } else out.push({ y0: l.y0, y1: l.y1, n: [l] })
    }
    return out
  }

  function apply(el, q) {
    reset(el)
    if (still(q)) return
    const [opacity, dx, dy, scale, turn, blur, wipe, , squash] = q.p
    const w = el.offsetWidth || 1, h = el.offsetHeight || 1, r = el.getBoundingClientRect(), k = r.width / w || 1
    const ls = letters(el, k, { x: r.left, y: r.top })
    const box = ls.length ? ls.reduce((b, l) => ({ x0: Math.min(b.x0, l.x0), y0: Math.min(b.y0, l.y0), x1: Math.max(b.x1, l.x1), y1: Math.max(b.y1, l.y1) }),
      { x0: Infinity, y0: Infinity, x1: -Infinity, y1: -Infinity }) : { x0: 0, y0: 0, x1: w, y1: h }
    const s = el.style
    // a type-on or Typing: the lines before in full, this one up to its last letter out (and the cursor after it)
    if (q.typed < 1 && ls.length) {
      const count = Math.floor(q.typed * ls.length + 1e-6), rows = lines(ls)
      // (a line full stays the line: its cursor at its end until the next one's first letter is out)
      let seen = 0, row = 0
      while (row < rows.length - 1 && count > seen + rows[row].n.length) { seen += rows[row].n.length; row++ }
      const line = rows[row], shown = count - seen
      // cut just past the last letter out (room for its outline, not the next letter's), the cursor its own notch
      const last = shown > 0 ? line.n[Math.min(shown, line.n.length) - 1] : null, next = line.n[shown]
      let x = last ? last.x1 + (next ? Math.min(2, Math.max(0, (next.x0 - last.x1) / 2)) : 2) : line.n[0].x0 - 1
      const top = row > 0 ? (rows[row - 1].y1 + line.y0) / 2 : -BIG
      // (a bilingual caption's second line, va-caption-subs.js, isn't typed: it shows once the caption is typed out)
      const sub = (el.shadowRoot || el).querySelector('[data-va-sub]'), subTop = sub ? (sub.getBoundingClientRect().top - r.top) / k : null
      const bottom = row < rows.length - 1 ? (line.y1 + rows[row + 1].y0) / 2 : subTop !== null && subTop > line.y1 ? (line.y1 + subTop) / 2 : BIG
      let notch = ''
      if (q.cursor) {
        const tall = line.y1 - line.y0, thick = Math.max(2, tall * 0.08), y0 = line.y0 + tall * 0.1, y1 = line.y0 + tall * 0.9
        const left = last ? x + 0.5 : x - thick, bar = document.createElement('div')
        bar.setAttribute('data-va-cursor', '')
        bar.style.cssText = `position:absolute;left:${left}px;top:${y0}px;width:${thick}px;height:${y1 - y0}px;` +
          `background:${(last || line.n[0]).colour || '#fff'};pointer-events:none;z-index:2147483647`
        ;(el.shadowRoot || el).appendChild(bar)
        const right = left + thick
        notch = right > x ? `, ${x}px ${y0 - 1}px, ${right}px ${y0 - 1}px, ${right}px ${y1 + 1}px, ${x}px ${y1 + 1}px` : ''
        if (left < x) x = Math.max(left - 1, x)
      }
      const clip = `polygon(${-BIG}px ${-BIG}px, ${BIG}px ${-BIG}px, ${BIG}px ${top}px, ${x}px ${top}px${notch}, ${x}px ${bottom}px, ${-BIG}px ${bottom}px)`
      s.clipPath = clip; s.webkitClipPath = clip
    } else if (wipe < 1) {
      const x = box.x0 + (box.x1 - box.x0) * wipe
      const clip = `polygon(${-BIG}px ${-BIG}px, ${x}px ${-BIG}px, ${x}px ${BIG}px, ${-BIG}px ${BIG}px)`
      s.clipPath = clip; s.webkitClipPath = clip
    }
    // moved, turned and sized about the words' middle (the runtime's own origin is the element's middle)
    if (dx || dy || scale !== 1 || turn || squash !== 1) {
      const px = (box.x0 + box.x1) / 2 - w / 2, py = (box.y0 + box.y1) / 2 - h / 2
      const a = turn * Math.PI / 180, cos = Math.cos(a), sin = Math.sin(a), sx = scale * squash, sy = scale
      const rx = cos * sx * px - sin * sy * py, ry = sin * sx * px + cos * sy * py
      s.translate = `${(px - rx + dx).toFixed(3)}px ${(py - ry + dy).toFixed(3)}px`
      if (turn) s.rotate = `${turn}deg`
      if (sx !== 1 || sy !== 1) s.scale = `${sx} ${sy}`
    }
    if (opacity < 1 || blur > 0) s.filter = (opacity < 1 ? `opacity(${Math.max(0, opacity)})` : '') + (blur > 0 ? ` blur(${blur}px)` : '')
  }

  let shownAt = null
  /** The elements given a pose: one whose caption has none now (the animations taken off, or the captions made again)
   *  is put back as the runtime drew it. */
  let posed = new Set()
  function applyAll(t) {
    const tab = table() || {}, now = new Set()
    shownAt = t
    for (const id in tab) {
      const el = document.querySelector('[data-item="' + CSS.escape(id) + '"]')
      if (!el) continue
      const q = el.style.display === 'none' ? null : poseAt(tab[id], t)
      if (q) { apply(el, q); now.add(el) } else reset(el)
    }
    for (const el of posed) if (!now.has(el)) reset(el)
    posed = now
  }

  function wrap(m) {
    if (!m || m.__vaCaptionMoves) return m
    m.__vaCaptionMoves = true
    const seek = m.seek.bind(m), bounds = m.bounds.bind(m), plan = m.plan.bind(m)
    m.seek = async (t) => { await seek(t); applyAll(t) }
    m.bounds = (ids, t) => {
      const other = t !== undefined && t !== shownAt, back = shownAt
      if (other) applyAll(t)
      const out = bounds(ids, t), tab = table(), at = other ? t : shownAt
      if (other && back !== null) applyAll(back)
      if (!tab || at === null) return out
      // (a blur reaches past what the runtime measures)
      return out.map((b) => {
        const e = tab[b.id], q = e && b.visual && poseAt(e, at)
        if (!q || !(q.p[5] > 0)) return b
        const pad = 2.5 * q.p[5]
        return { ...b, visual: { x: b.visual.x - pad, y: b.visual.y - pad, w: b.visual.w + 2 * pad, h: b.visual.h + 2 * pad } }
      })
    }
    m.plan = (times) => plan(times).map((frame) => {
      const tab = table()
      if (!tab || !frame || !Array.isArray(frame.items)) return frame
      for (const it of frame.items) {
        const e = tab[it.id], q = e && poseAt(e, frame.t)
        // (a frame the runtime would draw as its rest picture moved: that picture is captured at `at`, so the pose
        // there counts too, or a picture of a pose would be kept as the plain one)
        if (still(q) && !(it.rest && e && it.at != null && !still(poseAt(e, it.at)))) continue
        if (it.m && !(it.a > 0) && !it.rest) continue        // (the runtime has it showing nothing)
        it.sig = it.sig + '|' + keyOf(q || { p: STILL, typed: 1, cursor: false })
        delete it.m; delete it.rest; delete it.at; delete it.c; delete it.a
      }
      return frame
    })
    return m
  }

  // the runtime's page sets window.__motion (again on each boot): each one is wrapped as it's set
  let current = null
  Object.defineProperty(window, '__motion', { configurable: true, get: () => current, set: (m) => { current = wrap(m) } })
  window.__vaCaptionMoves = { typing, poseAt, applyAll }
})()
