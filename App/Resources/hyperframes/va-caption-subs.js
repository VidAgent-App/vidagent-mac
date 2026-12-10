// Bilingual captions on the motion runtime's page: a translated second line under each caption. The line for each caption
// item comes worked out (window.__VA_CAPTION_SUBS__: {item id: text}, from the edit's captions.translation by
// CaptionTranslation.swift); this only draws it, the same in the editor's preview and the saved video's captures.
//
// The line goes inside the caption's own element (its shadow root's.vacap, under its words), as one more word span with
// the class the runtime gives a word once it's said (`w done`), so it takes the caption's style: its font, colour,
// outline, shadow and glow, at 72% of its size. Being inside the caption, the runtime measures it with it (bounds), the
// captures hold it, and it moves with the caption (a drag, an In, Out or Loop). It also tells the page's planner which
// captions carry one (window.__motion.plan), so a capture made without it isn't used for a caption with it.
//
// Loaded after va-caption-moves.js when that's on the page: this wraps the runtime first, so the animations' poses are
// worked out with the second line already there.
(function () {
  'use strict'
  if (window.__vaCaptionSubs) return
  const VERSION = 'vasub1'
  const SIZE = 0.72
  const subs = () => window.__VA_CAPTION_SUBS__ || null

  /** A short, stable key for a line's text (for the planner's signature). */
  function hash(s) {
    let h = 2166136261
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) }
    return (h >>> 0).toString(36)
  }

  /** The caption's words as drawn, in capitals when the caption's are (a style that writes them in capitals). */
  function cased(c, text) {
    let said = ''
    for (const w of c.querySelectorAll('.w')) if (!w.closest('[data-va-sub]')) said += w.textContent
    const letters = said.replace(/[^\p{L}]/gu, '')
    const capital = [...letters].filter((ch) => ch.toLowerCase() !== ch.toUpperCase()).length >= 3 && letters === letters.toUpperCase()
    return capital ? text.toUpperCase() : text
  }

  /** The caption element's second line set to `text` (or taken off with none). */
  function put(el, text) {
    // (a caption look's words are in its page, `.vpg` inside `.vin`, which its In, drift and box are put on: the line
    // goes there, under the last line, so it moves and sits in the box with them; a style's are straight in `.vacap`)
    const root = el.shadowRoot || el, c = root.querySelector('.vacap .vpg') || root.querySelector('.vacap')
    let sub = root.querySelector('[data-va-sub]')
    if (!c || !text) { if (sub) sub.remove(); return }
    const look = c.classList.contains('vpg')
    if (sub && (sub.getAttribute('data-va-sub') === 'look') !== look) { sub.remove(); sub = null }
    if (!sub) {
      sub = document.createElement('div')
      sub.setAttribute('data-va-sub', look ? 'look' : '')
      sub.style.cssText = `display:block;font-size:${SIZE}em;line-height:1.12;margin-top:0.22em;white-space:normal;`
      const w = document.createElement('span')
      w.className = 'w done'
      w.setAttribute('dir', 'auto')
      // (a look's words keep their spaces with white-space: pre; this one wraps within the caption's width)
      w.style.cssText = 'font-size:inherit;white-space:normal;max-width:100%;overflow-wrap:anywhere;'
      if (look) {
        // a look's line and its block (`.ln` › `.lb`), so a look that boxes or tags each line boxes this one too
        const ln = document.createElement('div'), lb = document.createElement('span')
        ln.className = 'ln'; lb.className = 'lb'
        lb.style.cssText = 'white-space:normal;max-width:100%;'
        lb.appendChild(w); ln.appendChild(lb); sub.appendChild(ln)
      } else sub.appendChild(w)
    }
    const word = sub.querySelector('.w')
    const shown = cased(c, text)
    if (word.textContent !== shown) word.textContent = shown
    if (sub.parentNode !== c || c.lastElementChild !== sub) c.appendChild(sub)
  }

  /** Every caption item's second line as the table has it now (one whose line went is put back as the runtime drew it). */
  let given = new Set()
  function applyAll() {
    const tab = subs() || {}, now = new Set()
    for (const id in tab) {
      const el = document.querySelector('[data-item="' + CSS.escape(id) + '"]')
      if (!el || typeof tab[id] !== 'string' || !tab[id].trim()) continue
      put(el, tab[id].trim())
      now.add(el)
    }
    for (const el of given) if (!now.has(el)) put(el, null)
    given = now
  }

  function wrap(m) {
    if (!m || m.__vaCaptionSubs) return m
    m.__vaCaptionSubs = true
    const seek = m.seek.bind(m), bounds = m.bounds.bind(m), plan = m.plan.bind(m)
    const update = typeof m.update === 'function' ? m.update.bind(m) : null
    m.seek = async (t) => { applyAll(); await seek(t); applyAll() }
    m.bounds = (ids, t) => { applyAll(); return bounds(ids, t) }
    if (update) m.update = (doc) => { update(doc); applyAll() }
    m.plan = (times) => plan(times).map((frame) => {
      const tab = subs()
      if (!tab || !frame || !Array.isArray(frame.items)) return frame
      for (const it of frame.items) {
        const text = typeof tab[it.id] === 'string' ? tab[it.id].trim() : ''
        if (!text) continue
        const mark = '|' + VERSION + ':' + hash(text)
        it.sig = it.sig + mark
        // (a frame drawn as the item's rest picture moved and faded: that picture is the caption with its line too)
        if (typeof it.rest === 'string') it.rest = it.rest + mark
      }
      return frame
    })
    return m
  }

  // the runtime's page sets window.__motion (again on each boot): each one is wrapped as it's set, before the caption
  // animations' script (when it's on the page) wraps it in turn
  const prior = Object.getOwnPropertyDescriptor(window, '__motion')
  let current = null
  Object.defineProperty(window, '__motion', {
    configurable: true,
    get: () => (prior && prior.get ? prior.get() : current),
    set: (m) => { const mine = wrap(m); if (prior && prior.set) prior.set(mine); else current = mine },
  })
  window.__vaCaptionSubs = { applyAll, put }
})()
