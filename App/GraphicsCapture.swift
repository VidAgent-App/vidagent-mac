import WebKit
import UIKit

/// Capture-only web views have an explicit timeline. They must not wait for a display refresh while the app isn't
/// on screen. The timer also covers a visibility change after a frame callback was scheduled.
@MainActor
enum GraphicsCapture {
  static let clock = """
  (() => {
    const raf = window.requestAnimationFrame.bind(window), cancel = window.cancelAnimationFrame.bind(window);
    const pending = new Map(); let next = 0;
    window.requestAnimationFrame = callback => {
      const id = ++next, entry = {};
      const fire = time => {
        if (!pending.delete(id)) return;
        clearTimeout(entry.timer); if (entry.frame) cancel(entry.frame);
        callback(time);
      };
      pending.set(id, entry);
      entry.timer = setTimeout(() => fire(performance.now()), document.hidden ? 16 : 100);
      if (!document.hidden) entry.frame = raf(fire);
      return id;
    };
    window.cancelAnimationFrame = id => {
      const entry = pending.get(id); if (!entry) return;
      pending.delete(id); clearTimeout(entry.timer); if (entry.frame) cancel(entry.frame);
    };
  })();
  """

  /// WebKit's PDF drops the transparency of a gradient it paints as one shading over its box: a fade to clear came
  /// out solid (Cyan Grid's lower half black, Blue Hour's glows as discs). A gradient tile goes in as a bitmap and keeps
  /// it, but on iPhone only while the tile is small (about 380×640 page px). So before each capture, every see-through
  /// gradient layer covering its box is drawn as: a tile half a pixel shorter (small boxes); a 4 px strip repeated
  /// across (big fades straight down or across, which don't change the other way); or, for big glows and slanted
  /// fades, a bitmap painted on a canvas, blended the way CSS blends. The same picture. Opaque gradients and patterns
  /// that already tile stay as they are. Run with callAsyncJavaScript (it waits for painted bitmaps to decode).
  static let gradients = #"""
  return await (async () => {
  const SMALL = 180000, short = "calc(100% - 0.5px)";
  const seeThrough = /rgba|hsla|transparent|#[0-9a-f]{8}\b|\/\s*[0-9.]+%?\)/i;
  const top = (s, sep) => { const out = []; let d = 0, cur = ""; for (const c of s) { if (c === "(") d++; if (c === ")") d--; if (c === sep && !d) { out.push(cur.trim()); cur = ""; } else cur += c; } if (cur.trim()) out.push(cur.trim()); return out; };
  const words = (s) => top(s, " ").filter(Boolean);
  const isColor = (t) => /^(#|rgb|hsl|hwb|lab|lch|oklab|oklch|color\(|transparent|currentcolor|[a-z]+$)/i.test(t) && !/^(to|at|circle|ellipse|from|closest|farthest|left|right|top|bottom|center)/i.test(t);
  const angle = (t) => { const v = parseFloat(t); return /turn$/.test(t) ? v * 360 : /rad$/.test(t) ? v * 180 / Math.PI : /grad$/.test(t) ? v * 0.9 : v; };
  const len = (t, of) => (/%$/.test(t) ? parseFloat(t) / 100 * of : parseFloat(t));
  // the stops as [fraction, colour], positions filled in the way CSS does
  function stops(args, length) {
    const out = [];
    for (const a of args) {
      const w = words(a), col = w.find(isColor); if (!col) continue;
      const pos = w.filter((x) => x !== col).map((x) => /deg|turn|rad$/.test(x) ? angle(x) / 360 : len(x, length) / length);
      if (!pos.length) out.push([null, col]); else pos.forEach((p) => out.push([p, col]));
    }
    if (!out.length) return out;
    if (out[0][0] == null) out[0][0] = 0;
    if (out.at(-1)[0] == null) out.at(-1)[0] = 1;
    for (let i = 1; i < out.length; i++) {
      if (out[i][0] == null) { let j = i; while (out[j][0] == null) j++; const a = out[i - 1][0], b = out[j][0]; for (let k = i; k < j; k++) out[k][0] = a + (b - a) * (k - i + 1) / (j - i + 1); }
      out[i][0] = Math.max(out[i][0], out[i - 1][0]);
    }
    return out;
  }
  // CSS blends stops with their transparency applied (red to transparent stays red); a canvas blends the colours
  // as they are (red to clear black goes muddy). So each span between stops gets 8 stops of the CSS blend.
  const probe = document.createElement("canvas").getContext("2d");
  const rgba = (col) => {
    probe.fillStyle = "#000"; probe.fillStyle = col; const v = probe.fillStyle;
    if (v[0] === "#") return [parseInt(v.slice(1, 3), 16), parseInt(v.slice(3, 5), 16), parseInt(v.slice(5, 7), 16), 1];
    const n = v.match(/[\d.]+/g).map(Number); return [n[0], n[1], n[2], n[3] ?? 1];
  };
  const addStops = (g, list) => {
    const c = list.map(([p, col]) => [Math.min(1, Math.max(0, p)), rgba(col)]);
    const put = (p, [r, gr, b, a]) => g.addColorStop(p, `rgba(${r.toFixed(1)}, ${gr.toFixed(1)}, ${b.toFixed(1)}, ${a.toFixed(4)})`);
    c.forEach(([p, col], i) => {
      put(p, col);
      const next = c[i + 1]; if (!next || next[0] <= p) return;
      for (let k = 1; k < 8; k++) {
        const t = k / 8, [r0, g0, b0, a0] = col, [r1, g1, b1, a1] = next[1], a = a0 + (a1 - a0) * t;
        const mix = (x, y) => (a > 0 ? (x * a0 + (y * a1 - x * a0) * t) / a : 0);
        put(p + (next[0] - p) * t, [mix(r0, r1), mix(g0, g1), mix(b0, b1), a]);
      }
    });
  };
  const at = (w, W, H) => {                         // "at" position → x, y in px
    const kw = { left: 0, center: 0.5, right: 1, top: 0, bottom: 1 };
    let x = W / 2, y = H / 2;
    const p = w.slice(w.indexOf("at") + 1);
    if (p.length === 1) { if (p[0] === "top" || p[0] === "bottom") y = kw[p[0]] * H; else x = p[0] in kw ? kw[p[0]] * W : len(p[0], W); }
    else if (p.length >= 2) {
      let [a, b] = p; if (a === "top" || a === "bottom" || b === "left" || b === "right") [a, b] = [b, a];
      x = a in kw ? kw[a] * W : len(a, W); y = b in kw ? kw[b] * H : len(b, H);
    }
    return [x, y];
  };
  // a gradient layer painted on a canvas the size of the box (null: one this doesn't draw)
  function paint(layer, W, H) {
    const m = /^(linear|radial|conic)-gradient\((.*)\)$/s.exec(layer.trim()); if (!m) return null;
    const args = top(m[2], ","), first = words(args[0]), config = !isColor(first[0]) || first[0] === "to" ? args.shift() : "";
    const k = Math.min(1, Math.sqrt(2400000 / (W * H)));
    const c = document.createElement("canvas"); c.width = Math.max(1, Math.round(W * k)); c.height = Math.max(1, Math.round(H * k));
    const ctx = c.getContext("2d"); ctx.scale(k, k);
    let g;
    if (m[1] === "linear") {
      const w = words(config);
      let a = 180;
      if (w[0] === "to") {
        const s = new Set(w.slice(1)), v = (s.has("top") ? -1 : s.has("bottom") ? 1 : 0), h = (s.has("left") ? -1 : s.has("right") ? 1 : 0);
        a = v && h ? (h > 0 ? (v < 0 ? Math.atan(H / W) : Math.PI - Math.atan(H / W)) : (v < 0 ? -Math.atan(H / W) : Math.PI + Math.atan(H / W))) * 180 / Math.PI
          : h ? (h > 0 ? 90 : 270) : (v < 0 ? 0 : 180);
      } else if (w[0]) a = angle(w[0]);
      const r = a * Math.PI / 180, dx = Math.sin(r), dy = -Math.cos(r), L = Math.abs(W * dx) + Math.abs(H * dy);
      g = ctx.createLinearGradient(W / 2 - dx * L / 2, H / 2 - dy * L / 2, W / 2 + dx * L / 2, H / 2 + dy * L / 2);
      addStops(g, stops(args, L));
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    } else if (m[1] === "radial") {
      const w = words(config), [x, y] = w.includes("at") ? at(w, W, H) : [W / 2, H / 2];
      const head = w.includes("at") ? w.slice(0, w.indexOf("at")) : w, circle = head.includes("circle") || (head.filter((t) => /\d/.test(t)).length === 1 && !head.includes("ellipse"));
      const dl = x, dr = W - x, dt = y, db = H - y, sizes = head.filter((t) => /\d/.test(t)), kind = head.find((t) => /^(closest|farthest)-/.test(t)) || "farthest-corner";
      const corner = (f) => f(...[[dl, dt], [dr, dt], [dl, db], [dr, db]].map(([a, b]) => Math.hypot(a, b)));
      let rx, ry;
      if (sizes.length) { rx = len(sizes[0], W); ry = sizes[1] ? len(sizes[1], H) : rx; }
      else if (circle) rx = ry = kind === "closest-side" ? Math.min(dl, dr, dt, db) : kind === "farthest-side" ? Math.max(dl, dr, dt, db) : kind === "closest-corner" ? corner(Math.min) : corner(Math.max);
      else {
        const side = kind.startsWith("closest") ? Math.min : Math.max, sx = side(dl, dr), sy = side(dt, db);
        if (kind.endsWith("side")) { rx = sx; ry = sy; }
        else { const cx = side(dl, dr), cy = side(dt, db); rx = Math.hypot(cx, cy * (sx / (sy || 1))); ry = rx * (sy / (sx || 1)); }
      }
      rx = Math.max(rx, 0.01); ry = Math.max(ry, 0.01);
      ctx.translate(x, y); ctx.scale(1, ry / rx);
      g = ctx.createRadialGradient(0, 0, 0, 0, 0, rx);
      addStops(g, stops(args, rx));
      ctx.fillStyle = g; ctx.fillRect(-x, -y / (ry / rx), W, H / (ry / rx));
    } else {
      if (!ctx.createConicGradient) return null;
      const w = words(config), from = w.includes("from") ? angle(w[w.indexOf("from") + 1]) : 0, [x, y] = w.includes("at") ? at(w, W, H) : [W / 2, H / 2];
      g = ctx.createConicGradient((from - 90) * Math.PI / 180, x, y);
      addStops(g, stops(args, 1));
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    }
    return c.toDataURL("image/png");
  }
  const straight = (layer) => {                     // a fade straight down/up (true) or across (false); else null
    const m = /^linear-gradient\((.*)\)$/s.exec(layer.trim()); if (!m) return null;
    const f = words(top(m[1], ",")[0]);
    if (isColor(f[0])) return true;
    if (f[0] === "to") return f.length === 2 ? (f[1] === "top" || f[1] === "bottom") : null;
    const a = ((angle(f[0]) % 360) + 360) % 360;
    return a % 180 === 0 ? true : a % 180 === 90 ? false : null;
  };
  const pending = [];
  // every element, inside shadow roots too (the motion runtime mounts each item in one) and same-page frames
  function* every(root) {
    for (const el of root.querySelectorAll("*")) {
      yield el;
      if (el.shadowRoot) yield* every(el.shadowRoot);
      if (el.tagName === "IFRAME") { let d = null; try { d = el.contentDocument; } catch {} if (d) yield* every(d); }
    }
  }
  for (const el of every(document)) {
    const cs = el.ownerDocument.defaultView.getComputedStyle(el), img = cs.backgroundImage;
    if (!img.includes("gradient(")) continue;
    const key = img + "|" + el.offsetWidth + "x" + el.offsetHeight;
    if (el.__vaGradient === key) continue;
    const layers = top(img, ","), sizes = top(cs.backgroundSize, ","), repeats = top(cs.backgroundRepeat, ",");
    const W = el.offsetWidth, H = el.offsetHeight;
    let changed = false;
    const out = layers.map((l, i) => {
      const s = sizes[i % sizes.length] || "auto", r = repeats[i % repeats.length] || "repeat";
      const keep = { image: l, size: s, repeat: r };
      if (!/^(linear|radial|conic)-gradient\(/.test(l) || !seeThrough.test(l) || !["auto", "auto auto", "100% 100%", "cover"].includes(s) || !W || !H) return keep;
      changed = true;
      if (W * H <= SMALL) return { image: l, size: "100% " + short, repeat: "repeat-y" };
      const down = straight(l);
      if (down === true) return { image: l, size: "4px " + short, repeat: "repeat" };
      if (down === false) return { image: l, size: short + " 4px", repeat: "repeat" };
      const url = paint(l, W, H);
      if (!url) return keep;
      const pic = new Image(); pic.src = url; pending.push(pic.decode().catch(() => {}));   // decoded before the capture
      return { image: `url("${url}")`, size: "100% 100%", repeat: "no-repeat" };
    });
    if (changed) {
      el.style.backgroundImage = out.map((x) => x.image).join(", ");
      el.style.backgroundSize = out.map((x) => x.size).join(", ");
      el.style.backgroundRepeat = out.map((x) => x.repeat).join(", ");
    }
    el.__vaGradient = getComputedStyle(el).backgroundImage + "|" + el.offsetWidth + "x" + el.offsetHeight;
  }
  await Promise.all(pending);
  return true;
  })()
  """#

  /// PDF capture paints the current DOM without a window-server update. Rasterize immediately to a transparent
  /// sRGB image at the requested export size; no PDF is persisted. Use the same path before/after app switching.
  static func image(_ web: WKWebView, rect: CGRect? = nil, scale: Double, documentWidth: Double) async throws -> CGImage {
    let area = rect ?? web.bounds
    let width = Int((area.width * web.windowScale * scale).rounded())
    let height = Int((area.height * web.windowScale * scale).rounded())
    let cfg = WKSnapshotConfiguration(); cfg.afterScreenUpdates = true
    cfg.rect = area; cfg.snapshotWidth = NSNumber(value: Double(area.width) * scale)
    guard let image = try await web.takeSnapshot(configuration: cfg).cgImage else {
      throw RenderErrorText("The graphics capture returned no image.")
    }
    return image
  }

}

private extension WKWebView {
  var windowScale: CGFloat { window?.screen.scale ?? UIScreen.main.scale }
}
