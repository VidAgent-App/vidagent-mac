// VidAgent motion helpers for pages that draw every frame from the time alone (window.seek(t)): no transitions,
// timers or carried state, so any frame can be rendered on its own and in any order. Loaded as va://lib/va-motion.js;
// everything is on window.VA.
//
//   VA.spring(t, o)          closed-form spring step response 0 → 1 (t = seconds since the change; 0 before it)
//   VA.track(t, keys, o)     a value moved by springs: keys [[t0, v0], [t1, v1], …]; each key springs from wherever
//                            the value is toward v_i (step responses summed per change, so a retarget mid-flight is
//                            smooth). Values are numbers or arrays of numbers.
//   VA.color(t, keys, o)     the same for colors ("#rrggbb"), in OKLab, returned as "rgb(…)"
//   VA.swap(t, at, o)        a blur content swap at `at`: {out: {opacity, blur, y}, in: {…}}, each side with its own timing
//   VA.drag(t, o)            direct manipulation: follows the pointer while held, springs to rest on release
//   VA.grid({bpm, start})    a beat grid: beat(n), bar(n, beat?), and which beat a time falls on
//   VA.loop(t, length)       t wrapped into [0, length) for a seamless loop
// Springs take {response, damping} like SwiftUI: response ≈ seconds to get there, damping 1 = no overshoot,
// 0.82 = a tiny overshoot (about 1 %). Presets: VA.springs.snappy / smooth / gentle.
(function () {
  const springs = {
    snappy: { response: 0.32, damping: 0.82 },   // UI morphs: quick, a hair of overshoot
    smooth: { response: 0.45, damping: 1 },      // camera moves, big shapes: no overshoot
    gentle: { response: 0.7, damping: 1 },       // slow drifts
  };
  const DEFAULT = springs.snappy;
  const opts = (o) => (typeof o === "string" ? springs[o] : { ...DEFAULT, ...(o || {}) });

  /** Step response of a damped spring released from 0 toward 1 at t = 0 (0 for t <= 0, exactly 1 once settled). */
  function spring(t, o) {
    if (!(t > 0)) return 0;
    const { response, damping: z } = opts(o);
    const w = (2 * Math.PI) / response;
    let x;
    if (z < 1) {
      const wd = w * Math.sqrt(1 - z * z);
      const e = Math.exp(-z * w * t);
      if (e * (1 + (z * w) / wd) < 1e-5) return 1;
      x = 1 - e * (Math.cos(wd * t) + ((z * w) / wd) * Math.sin(wd * t));
    } else if (z === 1) {
      const e = Math.exp(-w * t);
      if (e * (1 + w * t) < 1e-5) return 1;
      x = 1 - e * (1 + w * t);
    } else {
      const s = Math.sqrt(z * z - 1), r1 = -w * (z - s), r2 = -w * (z + s);
      x = 1 - (r2 * Math.exp(r1 * t) - r1 * Math.exp(r2 * t)) / (r2 - r1);
      if (1 - x < 1e-5) return 1;
    }
    return x;
  }

  const add = (a, b, k) => (Array.isArray(a) ? a.map((v, i) => v + (b[i] - v) * k) : a + (b - a) * k);
  /** keys: [[t, value], …] in time order; the first is where it starts. Per-key options: [t, value, {response, damping}]. */
  function track(t, keys, o) {
    let v = Array.isArray(keys[0][1]) ? [...keys[0][1]] : keys[0][1];
    for (let i = 1; i < keys.length; i++) {
      const [at, to, own] = keys[i], from = keys[i - 1][1];
      const k = spring(t - at, own || o);
      if (k === 0) continue;
      if (Array.isArray(v)) v = v.map((x, j) => x + (to[j] - from[j]) * k);
      else v += (to - from) * k;
    }
    return v;
  }

  // colors: sRGB hex ↔ OKLab (springs add linearly there, so a retarget mid-flight stays on a clean path)
  const lin = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  const gam = (c) => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);
  function hexLab(hex) {
    const h = hex.replace("#", ""), f = h.length === 3 ? h.split("").map((c) => c + c).join("") : h;
    const [r, g, b] = [0, 2, 4].map((i) => lin(parseInt(f.slice(i, i + 2), 16) / 255));
    const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
  }
  function labRgb([L, A, B], alpha) {
    const l = (L + 0.3963377774 * A + 0.2158037573 * B) ** 3, m = (L - 0.1055613458 * A - 0.0638541728 * B) ** 3,
          s = (L - 0.0894841775 * A - 1.291485548 * B) ** 3;
    const rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                 -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s].map((c) => Math.round(Math.min(1, Math.max(0, gam(c))) * 255));
    return alpha == null ? `rgb(${rgb.join(",")})` : `rgba(${rgb.join(",")},${alpha})`;
  }
  const color = (t, keys, o) => labRgb(track(t, keys.map(([at, c, own]) => [at, hexLab(c), own]), o));
  const mixColor = (a, b, p) => labRgb(add(hexLab(a), hexLab(b), p));

  /** Content swap at `at`: the old content blurs and fades out quickly, the new one comes in a little later and
   *  slower, so text that changes never cross-fades into mush. o: {out: 0.12, in: 0.22, gap: 0.04, blur: 8, rise: 6} */
  function swap(t, at, o = {}) {
    const d = { out: 0.12, in: 0.22, gap: 0.04, blur: 8, rise: 6, ...o };
    const e = (x) => 1 - (1 - x) ** 3;
    const po = Math.min(1, Math.max(0, (t - at) / d.out)), pi = Math.min(1, Math.max(0, (t - at - d.gap) / d.in));
    return {
      out: { opacity: 1 - e(po), blur: d.blur * e(po), y: -d.rise * e(po), visible: po < 1 },
      in: { opacity: e(pi), blur: d.blur * (1 - e(pi)), y: d.rise * (1 - e(pi)), visible: pi > 0 },
    };
  }

  /** A drag: o = {down, up, rest, pointer: (t) => value while held, spring?}. Before `down` the value is `rest`; while
   *  held it is pointer(t) exactly (direct manipulation, no lag); after `up` it springs from where it was let go
   *  back to `rest` (or to o.to). Numbers or arrays. */
  function drag(t, o) {
    if (t < o.down) return o.rest;
    if (t < o.up) return o.pointer(t);
    const from = o.pointer(o.up), to = o.to ?? o.rest, k = spring(t - o.up, o.spring);
    return add(from, to, k);
  }

  /** Beat grid from find_beats (bpm and the first downbeat). Bars and beats count from 0. */
  function grid({ bpm = 120, start = 0, beatsPerBar = 4 } = {}) {
    const spb = 60 / bpm;
    return {
      spb, bpm, start, beatsPerBar,
      beat: (n) => start + n * spb,
      bar: (n, beat = 0) => start + (n * beatsPerBar + beat) * spb,
      beatAt: (t) => Math.floor((t - start) / spb + 1e-6),
      length: (bars) => bars * beatsPerBar * spb,
    };
  }

  const loop = (t, length) => ((t % length) + length) % length;
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
  const mix = (a, b, p) => add(a, b, p);
  const ease = { out: (x) => 1 - (1 - clamp(x)) ** 3, inOut: (x) => (x = clamp(x), x < 0.5 ? 4 * x ** 3 : 1 - (-2 * x + 2) ** 3 / 2) };

  window.VA = { spring, springs, track, color, mixColor, swap, drag, grid, loop, clamp, mix, ease };
})();
