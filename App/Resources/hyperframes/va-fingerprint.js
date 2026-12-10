// VidAgent frame fingerprints for HyperFrames pages (injected after the page loads).
// A frame's look is decided by which clips are visible, their original markup, and how far each GSAP tween on
// them has progressed. Hashing those (without drawing) lets the app reuse the previous frame when nothing changed
// and reuse cached frames across renders, even after an edit shifts timings.
//
// Cameras: an element moved only by transform tweens (x/y/scale), like a freeze's push-in. While a camera's clip is
// on screen a frame is split into layers (under / camera content / over), each with its own key, plus the
// camera's exact transform; the app captures each layer once and does the move itself.
//
// Unsupported pages (their own seek(t), CSS/WAAPI animations, other runtimes, nested compositions, infinite tweens) return a reason
// instead, and every frame is captured as before.
(function () {
  const h32 = (s, seed) => { let h = seed >>> 0; for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; } return h.toString(36); };
  const hash = (s) => h32(s, 0x811c9dc5) + h32(s, 0x2c9277b5);
  const pathIn = (el, clip) => { const p = []; for (let e = el; e && e !== clip; e = e.parentElement) p.push(e.id || [...e.parentElement.children].indexOf(e)); return p.join("/"); };
  const META = new Set(["duration", "ease", "delay", "immediateRender", "overwrite", "id", "lazy", "runBackwards", "data", "startAt", "parent", "paused", "callbackScope"]);
  const MOVE = new Set(["x", "y", "scale", "scaleX", "scaleY"]);
  const moveOnly = (vars) => { const ks = Object.keys(vars).filter((k) => !META.has(k) && typeof vars[k] !== "function"); return ks.length > 0 && ks.every((k) => MOVE.has(k)) && (!vars.startAt || Object.keys(vars.startAt).every((k) => MOVE.has(k) || META.has(k))); };

  window.__vaFingerprintInit = function (src) {
    if (typeof window.seek === "function") return "page draws itself with seek(t)";
    const tl = window.__timelines && window.__timelines.main;
    if (!tl || !window.gsap) return "no GSAP timeline registered as window.__timelines.main";
    if (/@keyframes|\.animate\(|anime\(|lottie|THREE\./i.test(src)) return "page uses non-GSAP animation";
    if (document.querySelectorAll("[data-composition-id]").length > 1) return "nested compositions";
    const pristine = new DOMParser().parseFromString(src, "text/html");
    const root = document.getElementById("root");
    const live = [...document.querySelectorAll("#root [data-start]")], orig = [...pristine.querySelectorAll("#root [data-start]")];
    if (!root || live.length !== orig.length) return "clip structure differs from the source";
    if (live.some((el) => el.parentElement !== root)) return "nested clips";
    const head = hash(pristine.head.innerHTML + [...(pristine.getElementById("root")?.children || [])].filter((e) => !e.hasAttribute("data-start")).map((e) => e.outerHTML).join(""));
    const clips = live.map((el, i) => ({ el, s: +el.dataset.start, e: +el.dataset.start + +el.dataset.duration, key: hash(orig[i].outerHTML), cam: -1 }));
    const hasCanvas = !!document.querySelector("canvas");
    const tweens = [];
    for (const a of tl.getChildren(true, true, false)) {
      if (a.repeat && a.repeat() < 0) return "infinite tween";
      let s = a.startTime(), p = a.parent;
      while (p && p !== tl) { s = p.startTime() + s / (p.timeScale() || 1); p = p.parent; }
      const d = a.totalDuration();
      const idx = new Set(), paths = [], els = [];
      for (const t of a.targets()) {
        // plain-object targets are the runtime's own bookkeeping unless the page draws to a canvas
        if (!(t instanceof Element)) { if (hasCanvas) return "tween drives a non-element on a canvas page"; continue; }
        const c = t.closest("[data-start]"), i = clips.findIndex((x) => x.el === c);
        if (i < 0) return "tween target outside the clips";
        idx.add(i); paths.push(pathIn(t, c)); els.push(t);
      }
      if (!idx.size) continue;
      const vars = JSON.stringify(a.vars, (k, v) => (typeof v === "function" ? String(v) : k === "parent" ? undefined : v));
      tweens.push({ s, d, clips: [...idx], els, move: els.length === 1 && moveOnly(a.vars), key: hash(vars + "@" + paths.join(",")) });
    }
    // cameras: one element per clip, moved only by move tweens, nothing painted after it inside its clip
    const cams = [];
    for (const [ci, c] of clips.entries()) {
      const movers = [...new Set(tweens.filter((t) => t.move && t.clips[0] === ci).map((t) => t.els[0]))];
      if (movers.length !== 1) continue;
      const T = movers[0];
      if (T === c.el || tweens.some((t) => !t.move && t.els.includes(T))) continue;
      const walker = document.createTreeWalker(c.el, NodeFilter.SHOW_ELEMENT);
      let after = false, ok = true;
      for (let n = walker.nextNode(); n; n = walker.nextNode()) { if (n === T) { after = true; continue; } if (after && !T.contains(n)) { ok = false; break; } }
      if (!ok) continue;
      let lx = 0, ly = 0;
      for (let e = T; e && e !== root; e = e.offsetParent) { lx += e.offsetLeft; ly += e.offsetTop; }
      const o = getComputedStyle(T).transformOrigin.split(" ").map(parseFloat);
      // the camera's markup from the source (live markup carries GSAP's changing inline styles)
      const idxPath = []; for (let e = T; e && e !== c.el; e = e.parentElement) idxPath.unshift([...e.parentElement.children].indexOf(e));
      let origT = orig[ci]; for (const k of idxPath) origT = origT && origT.children[k];
      cams.push({ clip: ci, el: T, lx, ly, ox: o[0] || 0, oy: o[1] || 0, w: T.offsetWidth, h: T.offsetHeight, key: hash((origT ? origT.outerHTML : T.outerHTML) + "@" + pathIn(T, c.el)) });
      c.cam = cams.length - 1;
    }
    window.__vaFp = { tl, head, clips, tweens, cams };
    return "ok";
  };

  const progress = (tw, t) => (t < tw.s ? "b" : tw.d > 0 ? Math.min(1, (t - tw.s) / tw.d).toFixed(4) : "1");
  const clipPart = (F, i, t, filter) => {
    let p = F.clips[i].key;
    for (const tw of F.tweens) if (tw.clips.includes(i) && (!filter || filter(tw))) p += "|" + tw.key + ":" + progress(tw, t);
    return p;
  };

  /// One fingerprint per time; equal fingerprints draw identical frames.
  window.__vaFingerprints = function (times) {
    const F = window.__vaFp;
    return times.map((t) => {
      const parts = [F.head];
      F.clips.forEach((c, i) => { if (t >= c.s && t < c.e) parts.push(clipPart(F, i, t)); });
      return hash(parts.join("#"));
    });
  };

  /// Per time: {k} for a whole-frame key, or a layered frame {u, c, o, cam, m: [ex, ey, sx, sy]} while one camera's
  /// clip is on screen. m maps camera content pixels to frame pixels: frame = (ex, ey) + (sx, sy) * content.
  window.__vaPlan = function (times) {
    const F = window.__vaFp;
    const out = times.map((t) => {
      const vis = F.clips.map((c, i) => (t >= c.s && t < c.e ? i : -1)).filter((i) => i >= 0);
      const camClips = vis.filter((i) => F.clips[i].cam >= 0);
      if (camClips.length !== 1) {
        const parts = [F.head]; vis.forEach((i) => parts.push(clipPart(F, i, t)));
        return { k: hash(parts.join("#")) };
      }
      const ci = camClips[0], cam = F.cams[F.clips[ci].cam], T = cam.el;
      const inCam = (tw) => tw.els.every((e) => T.contains(e)) && !(tw.move && tw.els[0] === T);
      const under = [F.head, "U"], over = [F.head, "O"];
      for (const i of vis) {
        if (i < ci) under.push(clipPart(F, i, t));
        else if (i > ci) over.push(clipPart(F, i, t));
        else under.push(clipPart(F, i, t, (tw) => !tw.els.some((e) => T.contains(e))));
      }
      const camKey = [cam.key, "C"]; for (const tw of F.tweens) if (tw.clips.includes(ci) && inCam(tw)) camKey.push(tw.key + ":" + progress(tw, t));
      return { u: hash(under.join("#")), c: hash(camKey.join("#")), o: over.length > 2 ? hash(over.join("#")) : "", cam: F.clips[ci].cam, t };
    });
    // the camera's transform per layered frame, read from GSAP without painting
    const saved = F.tl.time();
    for (const p of out) if (p.cam !== undefined) {
      F.tl.time(p.t, true);
      const cam = F.cams[p.cam];
      const x = +gsap.getProperty(cam.el, "x") || 0, y = +gsap.getProperty(cam.el, "y") || 0;
      const sx = +gsap.getProperty(cam.el, "scaleX") || 1, sy = +gsap.getProperty(cam.el, "scaleY") || 1;
      p.m = [cam.lx + cam.ox * (1 - sx) + x, cam.ly + cam.oy * (1 - sy) + y, sx, sy];
      delete p.t;
    }
    F.tl.time(saved, true);
    return out;
  };

  /// Capture modes: "under" hides the camera and everything painted after its clip; "cam" shows only the camera,
  /// with clip backgrounds cleared and the given transform; "over" shows only clips after the camera's clip.
  const restore = [];
  const set = (el, prop, v) => { restore.push([el, prop, el.style[prop]]); el.style[prop] = v; };
  // The camera layer is captured from a clone: GSAP and the HyperFrames runtime keep re-applying the animated
  // transform to the real element, so overriding it in place doesn't stick.
  let clone = null;
  window.__vaLayer = async function (mode, camIndex, ref) {
    const F = window.__vaFp, cam = F.cams[camIndex], ci = cam.clip, T = cam.el;
    F.clips.forEach((c, i) => {
      if (mode === "under" && i > ci) set(c.el, "visibility", "hidden");
      if (mode === "over" && i <= ci) set(c.el, "visibility", "hidden");
      if (mode === "cam" && i !== ci) set(c.el, "visibility", "hidden");
    });
    if (mode === "under") set(T, "visibility", "hidden");
    if (mode === "cam") {
      for (let e = T; e && e !== F.clips[ci].el.parentElement; e = e.parentElement) {
        if (e !== T) { set(e, "background", "transparent"); set(e, "filter", "none"); }
        if (e.parentElement && e !== F.clips[ci].el) for (const sib of e.parentElement.children) if (sib !== e) set(sib, "visibility", "hidden");
      }
      clone = T.cloneNode(true);                       // carries the current inline styles (oval progress etc.)
      clone.removeAttribute("id");
      clone.style.transformOrigin = "0px 0px";
      clone.style.transform = `translate(${ref.tx}px, ${ref.ty}px) scale(${ref.s})`;
      clone.style.visibility = "visible";
      T.parentElement.insertBefore(clone, T.nextSibling);
      set(T, "visibility", "hidden");
      await Promise.all([...clone.querySelectorAll("img")].map((i) => i.decode().catch(() => {})));
    }
  };
  window.__vaCams = function () { return (window.__vaFp?.cams || []).map((c) => [c.w, c.h, c.lx, c.ly]); };
  window.__vaLayerRestore = function () {
    if (clone) { clone.remove(); clone = null; }
    while (restore.length) { const [el, prop, v] = restore.pop(); el.style[prop] = v; }
  };
})();
