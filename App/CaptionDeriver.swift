// The captions of an edit made on the device: the motion runtime's own deriveMotion (the build the app ships,
// MotionFiles) run in JavaScriptCore, given the spoken words and the clips' analysis (faces, for where the lines
// sit). The timeline editor draws its captions lane and the preview's captions from this, so what it shows is what
// the export shows. Nil when there's no runtime or it can't load.
import Foundation
import JavaScriptCore
import VideoAgentCore

@MainActor final class CaptionDeriver {
  private let context: JSContext

  /// `analysis`: the project's analysis.json (what's known of each clip).
  init?(analysis: Data) {
    guard let url = MotionFiles.file("motion-runtime.js"), let runtime = try? String(contentsOf: url, encoding: .utf8),
          let ctx = JSContext() else { return nil }
    var failed = false
    ctx.exceptionHandler = { _, e in failed = true; print("captions: \(e?.toString() ?? "?")") }
    ctx.evaluateScript("var window = globalThis, self = globalThis;")
    ctx.evaluateScript(runtime)
    ctx.evaluateScript(Self.words)
    guard !failed, ctx.evaluateScript("typeof OCMotion.deriveMotion === 'function'")?.toBool() == true else { return nil }
    ctx.setObject(String(decoding: analysis, as: UTF8.self), forKeyedSubscript: "__analysis" as NSString)
    ctx.evaluateScript("VACaptions.load(__analysis); delete globalThis.__analysis;")
    context = ctx
  }

  /// The edit's caption items (a motion document of them alone) and its lines with their words' keys; nil when the
  /// runtime can't make them (a style it doesn't have), an empty list without captions.
  func derive(_ edit: [String: Any], duration: Double) -> (motion: [String: Any], lines: [TimelineCaption])? {
    // (an edit whose shape the editor changed: captions with no size drawn against the shorter side)
    let edit = TimelineCut.captionsForDrawing(edit) { [self] in defaultSize($0) }
    // the same answer as one made before when everything the caption maker read of the edit then is the same now (the
    // last one first: a drag's steps; an older one for an undo or a redo, back to an edit it has made captions for)
    if let k = kept.firstIndex(where: { l in l.duration == duration && l.read.allSatisfy { Self.same(edit[$0.key], $0.value) } }) {
      let l = kept.remove(at: k)
      kept.insert(l, at: 0)
      return l.made
    }
    guard let d = try? JSONSerialization.data(withJSONObject: edit) else { return nil }
    context.setObject(String(decoding: d, as: UTF8.self), forKeyedSubscript: "__edit" as NSString)
    guard let out = context.evaluateScript("VACaptions.derive(__edit, \(duration))")?.toString(),
          let o = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any], o["error"] == nil,
          let motion = o["motion"] as? [String: Any], let lines = o["lines"] as? [[String: Any]] else { return nil }
    let made = (motion, lines.compactMap(TimelineCaption.init))
    // (`read`: the edit's own fields the maker took anything from, by name; none when it couldn't be told, and then
    // nothing is kept for it)
    if let names = o["read"] as? [String] {
      kept.insert((duration, Dictionary(uniqueKeysWithValues: Set(names).map { ($0, edit[$0]) }), made), at: 0)
      if kept.count > Self.keep { kept.removeLast() }
    }
    return made
  }
  /// The captions made lately, the last first: for which length, what each field of the edit the maker read held then,
  /// and what it made. A drag changes the edit sixty times a second, and most of what it changes (a sticker's or an
  /// overlay clip's place, an effect block, a filter block) the caption maker never looks at: making the captions again
  /// took 27 to 34 ms on an iPhone 15 Pro for three minutes of them, every time. An undo or a redo goes back to an edit
  /// whose captions were made a moment ago. Which fields it looks at is the runtime's own business, so it isn't written
  /// down here: the runtime is watched as it reads (VACaptions.derive, below) and says.
  private var kept: [(duration: Double, read: [String: Any?], made: (motion: [String: Any], lines: [TimelineCaption]))] = []
  /// The top-level edit fields the most recent `derive` read, or nil if no cached entry exists yet.
  var lastReadKeys: Set<String>? { kept.first.map { Set($0.read.keys) } }

  /// Returns the most recently derived captions when the caller already proved none of `lastReadKeys` or `duration` changed,
  /// recording `"captions kept"` without running `applied()`.
  func keepLast(duration: Double) -> (motion: [String: Any], lines: [TimelineCaption])? {
    guard let first = kept.first, first.duration == duration else { return nil }
    return first.made
  }

  /// How many are kept: an undo or a redo a few steps back.
  static let keep = 8
  /// Whether two of an edit's values are the same (as JSON holds them: numbers by value, lists and objects all through).
  static func same(_ a: Any?, _ b: Any?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case (let a?, let b?): return (a as AnyObject).isEqual(b)
    default: return false
    }
  }

  /// What the edit has to make captions from (Auto captions' Generate from): video clips, and a voice-over that's heard
  /// and has words.
  func sources(_ edit: [String: Any]) -> (video: Bool, voiceover: Bool) {
    guard let d = try? JSONSerialization.data(withJSONObject: edit) else { return (true, false) }
    context.setObject(String(decoding: d, as: UTF8.self), forKeyedSubscript: "__edit" as NSString)
    let o = (context.evaluateScript("VACaptions.sources(__edit)")?.toString()).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Bool] } ?? [:]
    return (o["video"] ?? true, o["voiceover"] ?? false)
  }

  /// A font captions can be drawn in (the runtime's bundled ones): its family, weights upright and italic, and the
  /// weight it's picked at.
  struct Font: Hashable { let family: String; let weights: [Int]; let italics: [Int]; let weight: Int }
  private(set) lazy var fonts: [Font] = {
    let list = (context.evaluateScript("JSON.stringify(OCMotion.CAPTION_FONT_OPTIONS || [])")?.toString()).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] } ?? []
    return list.compactMap { f in
      guard let family = f["family"] as? String else { return nil }
      let weights = f["normalWeights"] as? [Int] ?? [], italics = f["italicWeights"] as? [Int] ?? []
      return Font(family: family, weights: weights, italics: italics, weight: f["defaultWeight"] as? Int ?? weights.first ?? italics.first ?? 400)
    }
  }()

  /// What a style's look can change besides its colours (the runtime's: words, case, stroke, shadow, captionAnimation,
  /// wordAnimation…), and the entrances there are.
  func controls(_ style: String) -> [String] {
    context.setObject(style, forKeyedSubscript: "__style" as NSString)
    return (context.evaluateScript("JSON.stringify(OCMotion.CAPTION_STYLES[__style] ? OCMotion.captionControls(__style) : [])")?.toString())
      .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] } ?? []
  }
  /// A style's own size (px of a 1080-wide frame), as the runtime sizes a caption with none set (80 when it has none).
  func defaultSize(_ style: String) -> Double? {
    context.setObject(style, forKeyedSubscript: "__style" as NSString)
    guard let v = context.evaluateScript("OCMotion.CAPTION_STYLES[__style] ? (OCMotion.CAPTION_STYLES[__style].size || 80) : null"), v.isNumber else { return nil }
    return v.toDouble()
  }
  /// The style's own values for those (stroke "medium", captionAnimation "none"…).
  func settings(_ style: String) -> [String: Any] {
    context.setObject(style, forKeyedSubscript: "__style" as NSString)
    return (context.evaluateScript("JSON.stringify(OCMotion.CAPTION_STYLES[__style] ? OCMotion.captionSettings(__style) : {})")?.toString())
      .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
  }
  private(set) lazy var animations: [String] = (context.evaluateScript("JSON.stringify(OCMotion.CAPTION_ANIMATIONS || [])")?.toString())
    .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] } ?? []

  /// The colours a style's look can change (the runtime's: Text, Highlight, Outline, Box…) with the style's own.
  func colors(_ style: String) -> [(key: String, label: String, value: String)] {
    context.setObject(style, forKeyedSubscript: "__style" as NSString)
    let list = (context.evaluateScript("JSON.stringify(OCMotion.CAPTION_STYLES[__style] ? OCMotion.captionColorControls(__style) : [])")?.toString())
      .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] } ?? []
    return list.compactMap { c in (c["key"] as? String).flatMap { k in (c["label"] as? String).map { (k, $0, c["value"] as? String ?? "#FFFFFF") } } }
  }

  /// The script that lists an edit's spoken words for its captions; each word also carries its source text (`raw`) and
  /// its spelling key (`key`, captionWordKey).
  private static let words = #"""
  var VACaptions = (function () {
    let clips = {};
    const rateOf = (pc) => { const s = Number(pc?.speed); return pc?.speed == null || !Number.isFinite(s) || s <= 0 ? 1 : Math.min(100, Math.max(0.1, s)); };
    // a speed curve
    const knotsOf = (c) => {
      const k = (Array.isArray(c?.points) ? c.points : []).filter((p) => Array.isArray(p) && Number.isFinite(p[0]) && Number.isFinite(p[1]) && p[1] > 0)
        .map((p) => [Math.min(1, Math.max(0, p[0])), Math.min(10, Math.max(0.1, p[1]))]).sort((a, b) => a[0] - b[0]);
      if (!k.length) return null;
      if (k[0][0] > 0) k.unshift([0, k[0][1]]);
      if (k[k.length - 1][0] < 1) k.push([1, k[k.length - 1][1]]);
      return k;
    };
    const stretchTime = (l, v0, v1, w, even) => {
      if (Math.abs(v1 - v0) < 1e-9) return w / v0;
      if (even) { const u = l > 0 ? Math.min(1, Math.max(0, w / l)) : 1; return 2 * w / (v0 + Math.sqrt(v0 * v0 + (v1 * v1 - v0 * v0) * u)); }
      return l * Math.log((v0 + (v1 - v0) * w / l) / v0) / (v1 - v0);
    };
    const stretches = (k, span, even) => { const out = []; for (let i = 0; i + 1 < k.length; i++) { const l = span * (k[i + 1][0] - k[i][0]); if (l > 0) out.push({ l, v0: k[i][1], v1: k[i + 1][1], d: stretchTime(l, k[i][1], k[i + 1][1], l, even) }); } return out.length ? out : [{ l: span, v0: 1, v1: 1, d: span }]; };
    const spanOf = (pc) => (Number(pc?.out) || 0) - (Number(pc?.in) || 0);
    const curveOf = (pc) => (pc?.curve ? knotsOf(pc.curve) : null);
    const evenOf = (pc) => pc?.curve?.timing === "time";
    const lengthOf = (pc) => { const k = curveOf(pc); return k ? stretches(k, spanOf(pc), evenOf(pc)).reduce((a, x) => a + x.d, 0) : spanOf(pc) / rateOf(pc); };
    const timelineAt = (pc, start, src) => {
      const k = curveOf(pc), from = Number(pc?.in) || 0;
      if (!k) return start + (src - from) / rateOf(pc);
      let s = 0, at = 0; const even = evenOf(pc), st = stretches(k, spanOf(pc), even);
      for (let i = 0; i < st.length; i++) { const x = st[i]; if (src - from < s + x.l || i === st.length - 1) return start + at + stretchTime(x.l, x.v0, x.v1, Math.min(Math.max(0, src - from - s), x.l), even); s += x.l; at += x.d; }
      return start + at;
    };
    const wordsOf = (c) => (c?.transcript?.words || []).map((w) => ({ w: w.w, a: w.a, b: w.b }));
    // A song isn't a voice-over: the share of a track's sounding time (its pause map's chunks, over the part that plays)
    // its words fill. A voice-over talks through nearly all of it; a song sounds all the way with a few sung or misheard
    // words, and those took a video's captions for the song's whole length. Under SUNG it's music. Without a pause map it
    // counts as a voice.
    const SUNG = 0.3;
    const spokenShare = (c, ws, a, b) => {
      const chunks = c?.pauses?.chunks;
      if (!Array.isArray(chunks) || !chunks.length || !(b > a)) return 1;
      const over = (x, y) => Math.max(0, Math.min(Number(y), b) - Math.max(Number(x), a));
      const sounding = chunks.reduce((s, k) => s + over(k.a, k.b), 0);
      return sounding > 0 ? ws.reduce((s, w) => s + over(w.a, w.b), 0) / sounding : 0;
    };
    const keyOf = (clip, at) => `${clip}:${at.toFixed(3)}`;
    // captions.source (Auto captions' Generate from): "video", "voiceover" or "all"; left out (or unknown), all
    const sourceOf = (doc) => (["all", "video", "voiceover"].includes(doc.captions?.source) ? doc.captions.source : "all");
    function captionWords(doc) {
      const out = [], tracks = [], source = sourceOf(doc);
      for (const tr of source === "video" ? [] : doc.audio?.tracks || []) {
        if ((tr.gainDb ?? 0) <= -60) continue;
        const c = clips[tr.clip]; if (!c) continue;
        const ws = wordsOf(c); if (!ws.length) continue;
        const sourceEnd = Number.isFinite(c.duration) ? c.duration : ws.reduce((end, w) => Math.max(end, w.b), 0);
        const sp = tr.speed, rate = typeof sp === "number" && Number.isFinite(sp) && sp > 0 ? Math.min(100, Math.max(0.1, sp)) : 1;   // its Speed
        const end = Math.min(tr.to ?? Infinity, tr.from + Math.max(0, sourceEnd - (tr.srcIn || 0)) / rate);
        if (end <= tr.from) continue;
        if (spokenShare(c, ws, tr.srcIn || 0, (tr.srcIn || 0) + (end - tr.from) * rate) < SUNG) continue;   // a song: music, not a voice-over
        tracks.push([tr.from, end]);
        for (const w of ws) {
          if (w.a < (tr.srcIn || 0)) continue;
          const a = tr.from + (w.a - (tr.srcIn || 0)) / rate, b = tr.from + (w.b - (tr.srcIn || 0)) / rate;
          if (a >= end) break;
          out.push({ w: w.w, a, b: Math.min(b, end), clip: tr.clip, src: w.a });
        }
      }
      // Overlay clips that talk (the editor's Overlay: a talking head over B-roll, say): their speech is the video's too,
      // and wins over the main track's where it's heard, as a voice-over does. Muted (<= -60 dB), reversed or
      // speed-curved ones aren't read.
      for (const ov of source === "voiceover" ? [] : doc.clipOverlays || []) {
        if ((ov.gainDb ?? 0) <= -60 || ov.reverse === true || ov.curve) continue;
        const c = clips[ov.clip]; if (!c) continue;
        const ws = wordsOf(c); if (!ws.length) continue;
        const from = Number(ov.from) || 0, srcIn = Number(ov.in) || 0, srcOut = Number(ov.out) || 0;
        const sp = ov.speed, rate = typeof sp === "number" && Number.isFinite(sp) && sp > 0 ? Math.min(100, Math.max(0.1, sp)) : 1;
        const end = from + Math.max(0, srcOut - srcIn) / rate;
        if (end <= from) continue;
        const spans = [];
        for (const w of ws) {
          const mid = (w.a + w.b) / 2;
          if (mid < srcIn || mid > srcOut) continue;
          const a = from + (w.a - srcIn) / rate, b = Math.min(end, from + (w.b - srcIn) / rate);
          if (tracks.some(([x, y]) => a + 0.05 >= x && a < y)) continue;   // a voice-over playing there wins
          out.push({ w: w.w, a: Math.max(from, a), b, clip: ov.clip, src: w.a });
          spans.push([Math.max(from, a), b]);
        }
        if (spans.length) tracks.push([spans[0][0], spans[spans.length - 1][1]]);
      }
      let t = 0;
      for (const pc of source === "voiceover" ? [] : doc.pieces || []) {
        const len = lengthOf(pc), start = t; t += len;
        const c = clips[pc.clip]; if (!c || (pc.gainDb ?? 0) <= -40) continue;
        if (pc.reverse === true) continue;                     // reversed: its speech plays backwards, no words are said
        for (const w of wordsOf(c)) {
          const mid = (w.a + w.b) / 2;
          if (mid < pc.in || mid > pc.out) continue;
          const a = Math.max(start, timelineAt(pc, start, w.a)), b = Math.min(start + len, timelineAt(pc, start, w.b));
          if (tracks.some(([x, y]) => a + 0.05 >= x && a < y)) continue;
          out.push({ w: w.w, a, b, clip: pc.clip, src: w.a });
        }
      }
      const corrections = doc.captions?.wordCorrections || {};
      return out.filter((w) => w.w && w.w.trim()).sort((x, y) => x.a - y.a).flatMap((word) => {
        const key = keyOf(word.clip, word.src), text = corrections[key];
        if (typeof text !== "string") return [{ ...word, raw: word.w, key }];
        return text.trim() ? [{ ...word, w: text.trim(), raw: word.w, key }] : [];
      });
    }
    // what an edit has to caption from (Generate from's list): video clips on the main track, and voice tracks that
    // are heard and have words (a muted one, or music, isn't a voice-over)
    function sources(doc) {
      const video = (doc.pieces || []).some((pc) => clips[pc.clip] && clips[pc.clip].kind !== "photo")
        || (doc.clipOverlays || []).some((ov) => (ov.gainDb ?? 0) > -60 && wordsOf(clips[ov.clip]).length > 0);
      const voiceover = (doc.audio?.tracks || []).some((tr) => {
        if ((tr.gainDb ?? 0) <= -60) return false;
        const c = clips[tr.clip], ws = wordsOf(c);
        return ws.length > 0 && spokenShare(c, ws, 0, Number.isFinite(c?.duration) ? c.duration : Infinity) >= SUNG;
      });
      return { video, voiceover };
    }
    return {
      load(json) { for (const c of JSON.parse(json).clips || []) clips[c.id] = c; },
      sources(json) { try { return JSON.stringify(sources(JSON.parse(json))); } catch (e) { return JSON.stringify({ video: true, voiceover: false }); } },
      // the words alone
      words(json) { return JSON.stringify(captionWords(JSON.parse(json)).map((w) => ({ w: w.w, a: w.a, b: w.b, clip: w.clip, src: w.src }))); },
      derive(json, duration) {
        // watched: the edit behind a door that notes which of its own fields are asked for (`read`), so the app can
        // tell when a change to the edit can't have changed the captions. Anything that lists the edit's fields rather
        // than asking for one (a copy of the whole edit) means it can't be told (`read` is left out); and if the
        // runtime won't work through the door at all, the captions are made without it.
        const made = (watch) => {
          let doc = JSON.parse(json), read = new Set(), every = false;
          if (watch) doc = new Proxy(doc, {
            get(t, k, r) { if (typeof k === "string") read.add(k); return Reflect.get(t, k, r); },
            has(t, k) { if (typeof k === "string") read.add(k); return Reflect.has(t, k); },
            getOwnPropertyDescriptor(t, k) { if (typeof k === "string") read.add(k); return Reflect.getOwnPropertyDescriptor(t, k); },
            ownKeys(t) { every = true; return Reflect.ownKeys(t); },
          });
          const out = this.make(doc, duration);
          if (watch && !every && !out.error) out.read = [...read];
          return out;
        };
        try {
          let out;
          // (only a watched run that throws is made again unwatched: one that answers, an error for a style the
          // runtime doesn't have included, is the answer, so that case isn't made twice on every change)
          try { out = made(true); } catch (e) { out = null; }
          if (!out) out = made(false);
          return JSON.stringify(out);
        } catch (e) { return JSON.stringify({ error: String(e?.message || e) }); }
      },
      make(doc, duration) {
          const words = captionWords(doc);
          const p = { clips: new Map(Object.entries(clips)) };
          const r = OCMotion.deriveMotion({ ...OCMotion.fromProject(p, doc, duration), words });
          if (r.unsupported.some((u) => u.startsWith("caption"))) return { error: r.unsupported.join(", ") };
          const items = r.motion.items.filter((i) => i.type === "caption");
          // each word's spelling key: the listed word with the same source time, nearest on the timeline
          // each line's height as the runtime placed it (captions.top's middle: a look that wobbles its lines puts the
          // box off it by a little, TimelineCut.moveCaptionsTogether)
          const H = doc.format?.height || doc.format?.h || 1920;
          const topOf = (it) => {
            if (!it.box) return null;
            let off = 0;
            try {
              const L = typeof OCMotion.lookOffset === "function" ? OCMotion.resolveCaptionStyle(it.fields.style, it.fields.appearance)?.look : null;
              if (L && it.fields.index != null) off = OCMotion.lookOffset(L, it.fields.index, Math.max(0, ...(it.fields.words || []).map((w) => w.line ?? 0)) + 1, H);
            } catch {}
            return it.box.y + it.box.h / 2 - off;
          };
          const lines = items.map((it) => ({ key: it.key, start: it.start, duration: it.duration, style: it.fields.style, top: topOf(it),
            size: it.fields.size, appearance: it.fields.appearance || {}, box: it.box, keyword: it.fields.keyword ?? -1, words: (it.fields.words || []).map((w) => {
              const at = it.start + w.a;
              let best = null;
              for (const x of words) if (w.src != null && Math.abs(x.src - w.src) < 5e-4 && (!best || Math.abs(x.a - at) < Math.abs(best.a - at))) best = x;
              return { w: w.w, raw: best?.raw ?? w.w, key: best?.key ?? null, at: Math.round(at * 1000) / 1000 };
            }) }));
          return { motion: { ...r.motion, items }, lines };
      },
    };
  })();
  """#
}
