// Native captions (App/NativeCaptions.swift): what the app needs to paint a caption item itself instead of
// snapshotting it. Loaded on the motion page before the runtime. WebKit still lays the line out; this reads the laid-out
// item at a time as a display list (elements with their untransformed boxes, transforms, opacity, backgrounds, borders,
// and text runs with their fonts, colours and shadows) for Core Text + Core Graphics to paint. It returns null when the
// item uses anything the painter doesn't draw (gradients, filters, text stroke, clipping, decorations…), and the app
// captures that item from WebKit as before.
(() => {
  // The faces the runtime declares (core/fonts.ts: new FontFace(family, `url("va://font/<file>")`, {weight, style})),
  // so the painter loads the same files.
  const faces = []
  const Native = window.FontFace
  if (Native) {
    window.FontFace = function (family, source, desc) {
      const m = typeof source === 'string' ? /url\("?([^")]+)"?\)/.exec(source) : null
      faces.push({ family: String(family), url: m ? m[1] : '', weight: String(desc?.weight ?? '400'), style: String(desc?.style ?? 'normal') })
      return new Native(family, source, desc)
    }
    window.FontFace.prototype = Native.prototype
  }

  const px = (v) => parseFloat(v) || 0
  // Computed values the painter can't draw: the item stays a WebKit capture.
  const unsupported = (cs) =>
    (cs.backgroundImage !== 'none' && 'background-image') || (cs.filter !== 'none' && 'filter') ||
    ((cs.backdropFilter || cs.webkitBackdropFilter || 'none') !== 'none' && 'backdrop-filter') ||
    (px(cs.webkitTextStrokeWidth) > 0 && 'text-stroke') || (cs.clipPath !== 'none' && 'clip-path') ||
    ((cs.maskImage || cs.webkitMaskImage || 'none') !== 'none' && 'mask') || (cs.mixBlendMode !== 'normal' && 'blend mode') ||
    (cs.boxShadow !== 'none' && 'box-shadow') || (cs.textDecorationLine !== 'none' && 'text-decoration') ||
    (cs.outlineStyle !== 'none' && px(cs.outlineWidth) > 0 && 'outline') || (cs.visibility !== 'visible' && 'visibility') ||
    (cs.textTransform !== 'none' && 'text-transform') || (cs.overflow !== 'visible' && 'overflow') ||
    (cs.fontFeatureSettings !== 'normal' && 'font-feature-settings') || (cs.fontVariationSettings !== 'normal' && 'font-variation-settings') ||
    (cs.fontVariantLigatures !== 'normal' && 'ligatures') || (cs.fontVariantCaps !== 'normal' && 'small caps') ||
    (cs.fontKerning === 'none' && 'kerning') || (cs.textRendering !== 'auto' && 'text-rendering') ||
    (cs.writingMode !== 'horizontal-tb' && 'writing-mode') || (cs.direction !== 'ltr' && 'direction') ||
    (!/^(none|matrix\()/.test(cs.transform) && 'a 3D transform') || (cs.perspective !== 'none' && 'perspective') ||
    (['top', 'right', 'bottom', 'left'].some((s) => px(cs[`border-${s}-width`]) > 0 && cs[`border-${s}-style`] !== 'solid') && 'border style') ||
    (['top-left', 'top-right', 'bottom-right', 'bottom-left'].some((c) => cs[`border-${c}-radius`].trim().includes(' ')) && 'elliptical corner') ||
    (cs.display === 'inline' && (cs.backgroundColor !== 'rgba(0, 0, 0, 0)' || px(cs.borderTopWidth) > 0) && 'inline box') ||
    null

  /** The display list of item `id` at t (composition px), or {unsupported: why}. Seeks the page (and solos the item,
   *  as a sprite capture does), so a capture view calls it between captures. */
  window.__vaNative = async (id, t) => {
    const m = window.__motion
    m.solo(id)
    await m.seek(t)
    const b = m.bounds([id])[0]
    if (!b || !b.visual) return null
    const host = document.querySelector(`[data-item="${CSS.escape(id)}"]`)
    const root = host?.shadowRoot
    if (!root) return { unsupported: 'no item' }
    const stage = host.parentElement, sr = stage.getBoundingClientRect(), k = sr.width / (stage.offsetWidth || sr.width) || 1
    const els = [host, ...root.querySelectorAll('*')].filter((e) => !(e instanceof HTMLStyleElement || e instanceof HTMLBRElement))
    const styles = els.map((e) => getComputedStyle(e))
    for (const [i, cs] of styles.entries()) {
      if (cs.display === 'none') continue
      const why = unsupported(cs)
      if (why) return { unsupported: `${why} on ${els[i].className || els[i].tagName}` }
      if (els[i] instanceof HTMLImageElement || els[i] instanceof HTMLCanvasElement || els[i] instanceof SVGElement) return { unsupported: 'a picture' }
    }
    // computed styles are live: the transforms as they are, before they're taken off below
    const moves = new Map(els.map((e, i) => { const cs = styles[i]; return [e, { transform: cs.transform, translate: cs.translate, rotate: cs.rotate, scale: cs.scale, origin: cs.transformOrigin }] }))
    // the layout boxes without any transform (transforms don't change layout), then put back
    const saved = els.map((e) => ['transform', 'translate', 'rotate', 'scale'].map((p) => [p, e.style.getPropertyValue(p), e.style.getPropertyPriority(p)]))
    for (const e of els) for (const p of ['transform', 'translate', 'rotate', 'scale']) e.style.setProperty(p, 'none', 'important')
    const box = (r) => [(r.left - sr.left) / k, (r.top - sr.top) / k, r.width / k, r.height / k]
    const styleOf = new Map(els.map((e, i) => [e, styles[i]]))
    const out = { faces, nodes: [] }
    let bad = null
    // elements and their text runs in document order; `parent` indexes nodes
    const walk = (e, parent) => {
      const cs = styleOf.get(e), me = out.nodes.length
      out.nodes.push({
        kind: 'el', parent, box: box(e.getBoundingClientRect()), display: cs.display, position: cs.position, z: cs.zIndex,
        ...moves.get(e),
        opacity: px(cs.opacity), background: cs.backgroundColor,
        radius: ['top-left', 'top-right', 'bottom-right', 'bottom-left'].map((c) => px(cs[`border-${c}-radius`])),
        border: ['top', 'right', 'bottom', 'left'].map((s) => px(cs[`border-${s}-width`])),
        borderColors: ['top', 'right', 'bottom', 'left'].map((s) => cs[`border-${s}-color`]),
      })
      if (cs.display === 'none') return
      for (const n of (e === host ? root : e).childNodes) {
        if (bad) return
        if (n.nodeType === 1 && styleOf.has(n)) { walk(n, me); continue }
        if (n.nodeType !== 3 || /^[\s\u00a0]*$/.test(n.data)) continue      // spaces between words: no ink
        const r = document.createRange(); r.selectNodeContents(n)
        const rects = [...r.getClientRects()].filter((q) => q.width > 0)
        if (rects.length !== 1) { bad = 'text over two lines'; return }
        const text = n.data.replace(/[\t\n\r ]+/g, ' ')
        if (text !== n.data || /^ | $/.test(text) || /\p{Extended_Pictographic}/u.test(text)) { bad = 'text with spacing or emoji'; return }
        // Latin, Greek and Cyrillic only: other scripts (right to left, Indic, Thai, CJK…) are shaped and broken in ways
        // the painter doesn't follow, so WebKit draws them
        if (/[^\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}\p{Script=Common}\p{Script=Inherited}]/u.test(text)) { bad = 'script'; return }
        out.nodes.push({
          kind: 'text', parent: me, box: box(rects[0]), text, color: cs.color, shadow: cs.textShadow, family: cs.fontFamily, weight: cs.fontWeight,
          style: cs.fontStyle, size: px(cs.fontSize), letterSpacing: cs.letterSpacing === 'normal' ? 0 : px(cs.letterSpacing), wordSpacing: px(cs.wordSpacing),
        })
      }
    }
    walk(host, -1)
    for (const [i, e] of els.entries()) for (const [p, v, pr] of saved[i]) v ? e.style.setProperty(p, v, pr) : e.style.removeProperty(p)
    if (bad) return { unsupported: bad }
    out.visual = [b.visual.x, b.visual.y, b.visual.w, b.visual.h]
    return out
  }
})()
