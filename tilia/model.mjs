// Randomised model test of tilia. Not a part of `pnpm test`.
// Run from the `tilia` folder of the repository, after `npx rescript`:
//   node model.mjs [seeds] [first seed] [src folder] [events]
//     [--one] [--reduce] [--off=kind,kind] [--only=kind,kind]
// A program is a list of abstract events, so a failure is reduced by removing
// events. Each change goes to tilia and to a mirror of plain objects, where a
// computed value has no cache. After each change, what each observer and each
// view last saw must equal a new calculation from the mirror.
import { pathToFileURL } from "node:url";
import { resolve } from "node:path";
const args = process.argv.slice(2).filter((a) => !a.startsWith("--"));
const flags = new Set(process.argv.slice(2).filter((a) => a.startsWith("--")));
const list = (name) => [...flags].filter((f) => f.startsWith(`--${name}=`)).flatMap((f) => f.split("=")[1].split(","));
// Not decided or not fixed yet: --all runs them.
//   has     a reader of `key in object` does not hear that the key is added
//   late    the setter of a source or a store that was replaced still writes
//   idle    a source or a store that is set while nobody observes it hears no
//           later change of its dependencies
//   freeze  a write of the value a computed has now does not replace the computed
//   raw     a plain object that is put at two places has two proxies
//   inner   a computed that returns a computed does not always hear its own changes
const UNDECIDED = ["has", "late", "idle", "freeze", "raw", "inner"];
const off = new Set([...list("off"), ...(flags.has("--all") ? [] : UNDECIDED)]), only = new Set(list("only"));
const T = await import(pathToFileURL(resolve(args[2] ?? "src", "Tilia.mjs")).href);

class Failure extends Error {}
class Boom extends Error {}
const fail = (m) => { throw new Failure(m); };
const pick = (xs, i) => xs[i % xs.length];
const KEYS = ["a", "b", "d", "c0", "c1", "c2"];

// ---------------------------------------------------------------- mirror
// A dynamic value of the mirror: read again at each epoch.
class Calc { constructor(w, read) { this.w = w; this.read = read; this.epoch = -1; this.open = false; }
  get value() {
    if (this.blown) throw new Boom();
    if (this.epoch === this.w.epoch) return this.v;
    if (this.open) fail("model: a cycle");
    this.open = true;
    try { this.v = this.read(); } finally { this.open = false; }
    this.epoch = this.w.epoch; return this.v;
  } }
const wraps = new WeakMap(), wrapped = new WeakSet();
const object = (v) => typeof v === "object" && v !== null;
let log = null; // what a calculation read, to count useless runs
let ids = 0; const idOf = new WeakMap(), id = (o) => idOf.get(o) ?? (idOf.set(o, ++ids), ids);
const wrap = (o) => {
  if (wrapped.has(o)) return o;
  if (!wraps.has(o)) {
    const p = new Proxy(o, { get: (t, k) => {
      let v = t[k]; if (v instanceof Calc) v = v.value;
      v = object(v) ? wrap(v) : v;
      if (log && typeof k === "string" && typeof v !== "function") log.push([id(t) + k, object(v) ? "#" + id(v) : typeof v + v]);
      return v;
    }, ownKeys: (t) => { if (log) log.push([id(t) + "keys", Object.keys(t)]); return Reflect.ownKeys(t); } });
    wraps.set(o, p); wrapped.add(p);
  }
  return wraps.get(o);
};

// ---------------------------------------------------------------- expressions
// The same function reads tilia and the mirror. A computed at level n reads the
// keys c0 to c(n-1) only: no cycle.
const show = (v) => (Array.isArray(v) ? "A" : object(v) ? "O" : typeof v === "string" ? v : typeof v === "undefined" ? "-" : String(v));
const step = (o, n, level) => o[Array.isArray(o) ? n % 4 : KEYS[n % (3 + level)]];
const walk = (world, n, level) => {
  let v = world.roots[n % 2]; n = n >> 1;
  for (let i = n % 4; i >= 0; i--) { n = (n * 7 + 3) % 1009; if (!object(v)) return v; v = step(v, n, level); }
  return v;
};
const near = (world, n, level) => { const v = walk(world, n, level); return object(v) ? v : world.roots[n % 2]; };
const low = (k, level) => !(k[0] === "c" && Number(k[1]) >= level);
const deep = (v, level, depth = 0) => !object(v) ? show(v) : depth > 5 ? "…" : Array.isArray(v)
  ? "[" + v.map((x) => deep(x, level, depth + 1)).join() + "]"
  : "{" + Object.keys(v).sort().filter((k) => low(k, level)).map((k) => k + ":" + deep(v[k], level, depth + 1)).join() + "}";
// A computed can return a parent: JSON then throws on both sides.
const json = (v) => { try { return JSON.stringify(v); } catch (e) { if (e instanceof TypeError) return "cycle"; throw e; } };
const EXPR = {
  leaf: (w, a, b, l) => show(walk(w, a, l)),
  keys: (w, a, b, l) => Object.keys(near(w, a, l)).join(),
  forin: (w, a, b, l) => { let s = ""; const o = near(w, a, l); for (const k in o) if (low(k, l)) s += k + show(o[k]); return s; },
  json: (w, a, b, l) => (l < 3 ? deep(near(w, a, l), l) : json(near(w, a, l))),
  each: (w, a, b, l) => { let s = ""; const o = near(w, a, l); if (Array.isArray(o)) for (const x of o) s += show(x) + ";"; else for (const k of Object.keys(o)) if (low(k, l)) s += show(o[k]); return s; },
  length: (w, a, b, l) => { const o = near(w, a, l); return show(Array.isArray(o) ? o.length : undefined); },
  cond: (w, a, b, l) => (walk(w, a, l) ? "1" + show(walk(w, b, l)) : "0" + show(walk(w, (a + b) % 997, l))),
  sum: (w, a, b, l) => show(walk(w, a, l)) + "+" + show(walk(w, b, l)),
  same: (w, a, b, l) => { const x = walk(w, a, l), y = walk(w, b, l); return String(object(x) && x === y); },
  sort: (w, a, b, l) => { const o = near(w, a, l); return Array.isArray(o) ? o.map(show).sort().concat(o.filter(object).map((x) => show(x.a))).join() : show(o.a); },
  copy: (w, a, b, l) => { const o = near(w, a, l); return Object.keys(l < 3 ? o : { ...o }).length + show(o.a); },
  signal: (w, a) => show(w.signals[a % 3].value),
  mixed: (w, a, b, l) => show(w.signals[a % 3].value) + (w.signals[a % 3].value ? show(walk(w, b, l)) : ""),
  out: (w, a, b, l) => (l < 3 ? "" : show(w.out["o" + (a % 3)])),
  has: (w, a, b, l) => String(pick(KEYS, b) in near(w, a, l)),
};
const evaluate = ([kind, a, b], world, level = 3) => EXPR[kind](world, a, b, level);

// ---------------------------------------------------------------- world
class World {
  constructor({ gc, events }, trace) {
    this.trace = trace; this.ctx = T.make(gc); this.gc = gc; this.epoch = 0; this.pairs = []; this.byTarget = new Map(); this.byMirror = new Map();
    this.watchers = []; this.views = []; this.calcs = []; this.sources = []; this.fired = 0; this.runs = 0; this.useless = 0; this.useful = 0; this.glitch = 0; this.locked = 0; this.lost = 0; // observers with no handle: an error ended their creation
    const roots = [0, 1].map(() => { const p = this.fresh(2, 1); p.proxy = this.ctx.tilia(p.target); return p; });
    const signals = [0, 1, 2].map((i) => { const [s, set] = this.ctx.signal(i); return { s, set, m: { value: i }, version: 0 }; });
    this.signals = signals;
    const out = this.pair({}, {}); out.proxy = this.ctx.tilia(out.target); this.out = out;
    this.live = { roots: roots.map((p) => p.proxy), signals: signals.map((s) => s.s), out: out.proxy };
    this.plain = { roots: roots.map((p) => wrap(p.mirror)), signals: signals.map((s) => wrap(s.m)), out: wrap(out.mirror) };
    this.roots = roots;
  }
  say(m) { if (this.trace) console.log("   ", m); }
  pair(target, mirror) { const p = { target, mirror, n: this.pairs.length }; this.pairs.push(p); this.byTarget.set(target, p); this.byMirror.set(mirror, p); return p; }
  fresh(n, depth = 0) {
    const array = n % 3 === 0, target = array ? [] : {}, mirror = array ? [] : {};
    for (let i = 0; i < (n % 4) + depth; i++) {
      const k = array ? i : KEYS[(n + i) % 3];
      if (depth < 2 && (n + i) % 2) { const q = this.fresh(n + i + 1, depth + 1); target[k] = q.target; mirror[k] = q.mirror; } else target[k] = mirror[k] = (n + i) % 4;
    }
    return this.pair(target, mirror);
  }
  // Finds the proxy of each object that can be reached, as an app does.
  reach() {
    const seen = new Set(), todo = this.roots.slice();
    while (todo.length) {
      const p = todo.shift(); if (seen.has(p)) continue; seen.add(p);
      for (const k of Object.keys(p.mirror)) { const q = this.byMirror.get(p.mirror[k]);
        if (q && !seen.has(q)) { const proxy = p.proxy[k]; if (!object(proxy)) fail(`${k} of ${p.n} is not an object`); q.proxy ??= proxy; if (q.proxy !== proxy) fail("two proxies of one object"); todo.push(q); } }
    }
    return [...seen];
  }
  // The object and its children: no cycle, and not too large.
  inside(mirror, target) { let n = 0; const visit = (o) => { if (o === target) n = 1e9; if (n++ < 60) for (const k of Object.keys(o)) if (this.byMirror.has(o[k])) visit(o[k]); }; visit(mirror); return n >= 60; }
  size() { let n = 0; const visit = (o) => { if (n++ < 400) for (const k of Object.keys(o)) if (this.byMirror.has(o[k])) visit(o[k]); }; this.roots.forEach((r) => visit(r.mirror)); return n; }
  value(a, b, into) {
    const prim = [0, 1, 2, "s", "", null, undefined, true, 5, 7][b % 10];
    if (a % 5 < 2) return { t: prim, m: prim, text: show(prim) };
    if (a % 5 === 2 || this.size() > 150) { const p = this.fresh(b); return { t: p.target, m: p.mirror, text: "new " + JSON.stringify(p.target) }; }
    const ps = this.reach(), p = a % 5 === 3 ? pick(ps, b) : pick(this.pairs.filter((p) => p.proxy), b);
    if (p === this.out || this.roots.includes(p) || this.inside(p.mirror, into.mirror)) return { t: 1, m: 1, text: "1" };
    if (!off.has("raw") && b % 2) return { t: p.target, m: p.mirror, text: `raw ${p.n}` };
    return { t: p.proxy, m: p.mirror, text: `proxy ${p.n}` };
  }
  changed() { this.epoch++; }
  // A writer changes both sides: tilia finds the object, the mirror follows.
  effectWrite(proxy, key, v) {
    const p = this.byTarget.get(T._meta(proxy).target); if (!p) return;
    p.mirror[key] = v; this.changed(); this.say(`      writes ${p.n}.${key} = ${show(v)}`); proxy[key] = v;
  }
  mirror(expr, level) { try { const s = evaluate(expr, this.plain, level); return s; } catch (e) { if (e instanceof Boom) return e; throw e; } }
  reads(expr) { log = []; try { this.mirror(expr, 3); return log; } finally { log = null; } }
  // ------------------------------------------------ observers
  ran(o, seen) {
    if (++this.runs > 3000) fail("runs without end");
    if (o.dead) fail(`${o.name} runs after its end`);
    const reads = this.reads(o.expr).join("|");
    if (o.reads !== undefined) o.reads === reads ? this.useless++ : this.useful++;
    o.reads = reads; o.seen = seen; o.own = seen; o.loose = false;
    const want = this.mirror(o.expr); if (!(want instanceof Boom) && want !== seen) this.glitch++;
    this.say(`      ${o.name} ran: ${seen}`);
  }
  end(o) { if (o.stop) { o.dead = true; o.stop(); } }
  // What an observer does after its read.
  act(o, v) {
    const [kind, a, b] = o.act; o.count = (o.count ?? 0) + 1;
    switch (kind) {
      case "out": this.effectWrite(this.live.out, "o" + (a % 3), v); break;
      case "clamp": { const n = near(this.live, a, 0); if (!Array.isArray(n)) { const k = KEYS[b % 3]; if (typeof n[k] === "number" && n[k] > 3) this.effectWrite(n, k, 0); } break; }
      case "copy": { const n = near(this.live, a, 0); if (!Array.isArray(n) && !object(n.a) && !object(n.b) && n.a !== n.b && "a" in n && !(n.a > 3)) this.effectWrite(n, "b", n.a); break; }
      case "cancel": if (o.count > 1 && this.watchers.length) { const x = pick(this.watchers, a); if (x.stop && (x !== o || !off.has("suicide"))) { this.say(`      ${o.name} ends ${x.name}`); this.end(x); } } break;
      case "spawn": if (o.count > 1 && this.watchers.length < 12) this.observe([pick(["leaf", "json", "cond"], a), b, a], ["none"], a % 2); break;
      case "unmount": if (o.count > 1 && this.views.length) this.unmount(pick(this.views, a)); break;
      case "throw": if (o.count > 1 + (a % 2)) { this.fired++; o.dead = true; this.say(`      ${o.name} throws`); throw new Boom("boom"); } break;
    }
  }
  guard(o, f) { if (o.running) fail(`${o.name} runs inside itself`); o.running = true; try { f(); } catch (e) { if (!(e instanceof Failure)) { if (!(e instanceof Boom)) throw e; o.dead = true; } else this.failure ??= e; throw e; } finally { o.running = false; } }
  observe(expr, act, watch) {
    const o = { name: (watch ? "watch" : "observer") + (this.watchers.length + 1), expr, act }; this.watchers.push(o);
    this.say(`      ${o.name}: ${expr} ${act}`);
    if (watch) {
      o.stop = this.ctx.watch(() => { let v; this.guard(o, () => { v = evaluate(expr, this.live); this.ran(o, v); }); return v; }, (v) => {
        if (o.dead) fail(`the effect of ${o.name} runs after its end`);
        if (v !== o.seen) fail("the effect has another value than the capture");
        // The watch does not hear its own writes, and did not read what they add.
        const before = this.reads(expr).map(([p]) => p).join(); this.guard(o, () => this.act(o, v)); const own = this.mirror(expr); const places = () => this.reads(expr).map(([p]) => p).join(); o.own = own instanceof Boom ? v : own; o.loose = places() !== before;
      });
    } else o.stop = this.ctx.observe(() => this.guard(o, () => { const v = evaluate(expr, this.live); this.ran(o, v); this.act(o, v); }));
    if (o.dead) o.stop?.();
  }
  // ------------------------------------------------ views, as @tilia/react
  render(v) {
    const o = this.ctx._observe(() => {
      if (v.dead || (o !== v.o && o !== v.next?.o && !v.committing)) { if (!v.strict) fail(`${v.name} is notified after its end`); }
      this.say(`      ${v.name} is dirty`); v.dirty = true; if (++this.runs > 3000) fail("runs without end");
    });
    v.dirty = false; let seen; try { seen = evaluate(v.expr, this.live); } catch (e) { if (!(e instanceof Boom)) throw e; seen = e; }
    if (v.leaf) T._done(o); if (v.next) T._clear(v.next.o); // a render that is thrown away
    v.next = { o, seen, reads: this.reads(v.expr).join("|") };
  }
  commit(v) {
    if (!v.next) return; const { o, seen, reads } = v.next;
    if (v.o) T._clear(v.o); v.o = o; v.next = undefined; v.seen = seen; v.reads = reads;
    T._ready(o, true); if (v.strict && !v.dirty) { T._clear(o); T._ready(o, true); }
  }
  unmount(v) { if (v.dead) return; this.say(`      ${v.name} unmounts`); if (v.o) T._clear(v.o); if (v.next) T._clear(v.next.o); v.dead = true; }
  paint() { for (let i = 0; i < 20; i++) { const vs = this.views.filter((v) => !v.dead && v.dirty); if (!vs.length) return; for (const v of vs) { const before = v.reads; this.render(v); this.commit(v); if (v.reads === before) this.useless++; else this.useful++; } } }
  // ------------------------------------------------ dynamic values
  dynamic(level, a, b, c) {
    const w = this, expr = [pick(["leaf", "json", "cond", "sum", "sort", "keys", "mixed", "each"], a), b, c];
    const computed = (f, m) => ({ t: T.computed(() => { try { return f(); } catch (e) { m.blown = true; w.changed(); throw e; } }), m });
    const calc = (read) => { const x = new Calc(w, read); w.calcs.push(x); return x; };
    const kinds = ["text", "text", "node", "object", "list", "boom", "source", "wait", "store", "lift", "inner"].filter((k) => !off.has(k));
    const kind = pick(kinds, (a >> 3) + c), read = (world) => evaluate(expr, world, level); this.say(`      c${level} is ${kind} of ${expr}`);
    if (kind === "node") { const f = (world) => walk(world, b, level); return computed(() => f(w.live), calc(() => f(w.plain))); }
    if (kind === "object") return computed(() => ({ a: read(w.live), b: walk(w.live, c, level) }), calc(() => ({ a: read(w.plain), b: walk(w.plain, c, level) })));
    if (kind === "list") { const f = (world) => Object.values(level < 3 ? Object.fromEntries(Object.keys(near(world, b, level)).filter((k) => low(k, level)).map((k) => [k, near(world, b, level)[k]])) : near(world, b, level)).filter((x) => x); return computed(() => f(w.live), calc(() => f(w.plain))); }
    if (kind === "inner") { const f = (world) => walk(world, b, level) ? (w) => "in" + evaluate(expr, w, level) : (w) => "out" + show(w.signals[c % 3].value);
      return computed(() => { const g = f(w.live); return T.computed(() => g(w.live)); }, calc(() => f(w.plain)(w.plain))); }
    if (kind === "lift") { const s = w.signals[b % 3]; return { t: T.lift(s.s), m: calc(() => s.m.value) }; }
    if (kind === "boom") { let left = 1 + (c % 3); const m = calc(() => read(w.plain)); return computed(() => { const v = read(w.live); if (--left <= 0) { w.fired++; w.say(`      c${level} throws`); throw new Boom("boom"); } return v; }, m); }
    if (kind === "text") return computed(() => read(w.live), calc(() => read(w.plain)));
    // A source or a store reads one signal.
    const s = w.signals[b % 3], x = { kind, s, current: "start", ran: -1, sets: 0 }; w.sources.push(x);
    const current = (v) => { if (!x.emits) x.current = v; w.changed(); };
    if (kind === "source") return { t: w.ctx.source("start", (previous, set) => { if (previous !== x.current) fail(`the previous value of a source is ${previous} and not ${x.current}`); const v = "src" + s.s.value; current(v); set(v); }), m: x.m = calc(() => "src" + s.m.value) };
    if (kind === "wait") return { t: w.ctx.source("start", (_, set) => { x.ran = s.version; x.input = s.s.value; x.set = set; }), m: x.m = calc(() => x.current) };
    return { t: w.ctx.store((set) => { x.ran = s.version; x.set = set; current("sto" + s.s.value); return x.current; }), m: x.m = calc(() => (x.ran === s.version ? x.current : "sto" + s.m.value)) };
  }
  mirrorValue(p, k) { try { return wrap(p.mirror)[k]; } catch { return undefined; } }
  replaced(v) { for (const x of this.sources) if (x.m === v) x.gone = true; }
  // ------------------------------------------------ one event
  event([t, a, b, c, d]) {
    const say = (m) => this.say(t + " " + m), ps = this.reach();
    const objects = ps.filter((p) => !Array.isArray(p.mirror)), arrays = ps.filter((p) => Array.isArray(p.mirror));
    const put = (p, k, v, how = "") => { this.replaced(p.mirror[k]); p.mirror[k] = v.m; this.changed(); say(`${p.n}.${k} ${how}= ${v.text}`); p.proxy[k] = v.t; };
    switch (t) {
      case "set": { const p = pick(ps, a), k = Array.isArray(p.mirror) ? b % (p.mirror.length + 1) : KEYS[b % 3]; const v = this.value(c, d, p); if (off.has("hole") && v.m === undefined && !(k in p.mirror)) return; put(p, k, v); break; }
      case "replace": { const p = pick(objects, a), k = KEYS[3 + (b % 3)]; if (!(k in p.mirror)) return; const v = this.value(0, d, p); if (off.has("freeze") && this.mirrorValue(p, k) === v.m) return; put(p, k, v); break; }
      case "again": { const p = pick(ps, a), ks = Object.keys(p.mirror).filter((k) => !(p.mirror[k] instanceof Calc)); if (!ks.length) return; const k = pick(ks, b), v = p.proxy[k]; say(`${p.n}.${k} is written with its value`); const runs = this.runs; p.proxy[k] = v; if (!off.has("quiet") && !this.locked && this.runs !== runs) fail("a write of the same value notifies"); break; }
      case "delete": { const p = pick(objects, a), ks = Object.keys(p.mirror); if (!ks.length) return; const k = pick(ks, b); this.replaced(p.mirror[k]); delete p.mirror[k]; this.changed(); say(`${p.n}.${k}`); delete p.proxy[k]; break; }
      case "computed": { const p = pick(objects, a), level = b % 3, v = this.dynamic(level, b, c, d); put(p, "c" + level, { ...v, text: "computed" }); break; }
      case "array": {
        if (!arrays.length) return; const p = pick(arrays, a), m = p.mirror, v = this.value(c, d, p), i = c % (m.length + 1);
        if (m.length > 8) return;
        const f = pick([(x, v) => x.push(v), (x, v) => x.unshift(v), (x, v) => x.splice(i, d % 3, v), (x) => x.splice(i, 1 + (d % 2)), (x) => x.pop(), (x) => x.shift(), (x) => x.reverse(), (x) => x.sort((x, y) => (show(x) < show(y) ? -1 : show(x) > show(y) ? 1 : 0)), off.has("length") ? (x) => x.pop() : (x) => (x.length = i)], b);
        say(`${p.n} ${f} i=${i} d=${d} v=${v.text}`); f(m, v.m); this.changed();
        // An error of a flush ends an array method before its last write.
        this.ctx.batch(() => f(p.proxy, v.t)); break; }
      case "signal": { const s = this.signals[a % 3], v = b % 5; say(`${a % 3} = ${v}`); if (s.m.value !== v) s.version++; s.m.value = v; this.changed(); s.set(v); break; }
      case "resolve": { const xs = this.sources.filter((x) => x.set && (!x.gone || !off.has("late")) && !(off.has("idle") && this.pruned(x))); if (!xs.length) return; const x = pick(xs, a); say(x.kind + " sets" + (x.gone ? " after its end" : "")); const v = "set" + ++x.sets; if (!x.gone) { x.current = v; this.changed(); } x.emits = true; try { x.set(v); } finally { x.emits = false; } break; }
      case "observe": case "watch": { if (this.watchers.filter((o) => !o.dead).length > 7) return; const acts = ["none", "none", "none", "out", "clamp", "copy", "cancel", "spawn", "unmount", "throw"].filter((k) => !off.has(k)); const kinds = Object.keys(EXPR).filter((k) => !off.has(k)); say(""); this.observe([pick(kinds, a), b, c], [pick(acts, d), b, c], t === "watch"); break; }
      case "cancel": { const xs = this.watchers.filter((o) => !o.dead); if (!xs.length) return; const o = pick(xs, a); say(o.name); this.end(o); break; }
      case "mount": { if (this.inner) return; if (this.views.filter((v) => !v.dead).length > 5) return; const kinds = Object.keys(EXPR).filter((k) => !off.has(k)); const v = { name: "view" + (this.views.length + 1), expr: [pick(kinds, a), b, c], leaf: d % 2, strict: d % 3 === 0 }; this.views.push(v); say(v.name + " " + v.expr); this.render(v); if (d % 4) this.commit(v); break; }
      case "render": if (this.inner) return; case "commit": case "unmount": { const xs = this.views.filter((v) => !v.dead); if (!xs.length) return; const v = pick(xs, a); say(v.name); this[t](v); break; }
      case "paint": if (this.inner) return; say(""); this.paint(); break;
      case "read": { const p = pick(ps, a), ks = Object.keys(p.mirror); if (!ks.length) return; const k = pick(ks, b); say(`${p.n}.${k}`); this.compare(() => deep(p.proxy[k], 3), () => deep(wrap(p.mirror)[k], 3), `a read of ${p.n}.${k}`); break; }
      case "canopy": { say(""); for (const p of ps) T._canopy(p.proxy); break; }
      case "stop": if (!this.locked || this.inner) return; say(""); this.fired++; throw new Boom("stop");
      default: throw new Error(t);
    }
  }
  compare(live, plain, name) {
    if (this.locked) return; // a batch shows the old values of computed
    const get = (f) => { try { return f(); } catch (e) { if (e instanceof Boom) return "boom"; throw e; } };
    const got = get(live), want = get(plain); if (got !== want && want !== "boom") fail(`${name} gives another value: ${got} / ${want}`);
  }
  // ------------------------------------------------ after a change
  attempt(f) { const fired = this.fired; try { f(); } catch (e) { if (!(e instanceof Boom)) throw e; this.say("      an error: " + e.message); } }
  check() {
    if (this.failure) throw this.failure;
    for (const o of this.watchers) if (!o.dead) {
      const want = this.mirror(o.expr); if (want instanceof Boom || o.own === want || o.loose) continue;
      fail(`${o.name} saw another value: ${o.seen} / ${want}`);
    }
    for (const v of this.views) if (!v.dead && !v.dirty && v.o && !v.next) {
      const want = this.mirror(v.expr); if (want instanceof Boom || v.seen === want) continue;
      fail(`${v.name} saw another value: ${v.seen} / ${want}`);
    }
    for (const x of this.sources) if (x.kind === "wait" && !x.gone && x.ran >= 0 && x.ran !== x.s.version && this.observedSource(x)) fail("a source did not run again");
    this.count();
  }
  // Nobody observes the source: its value is taken away until the next read.
  pruned(x) { return this.pairs.some((p) => Object.keys(p.mirror).some((k) => p.mirror[k] === x.m && p.target[k]?.TAG === "Compiled")); }
  observedSource(x) { for (const p of this.pairs) for (const k of Object.keys(p.mirror)) if (p.mirror[k] === x.m && p.proxy) return T._canopy(p.proxy).live.has(k); return false; }
  // No record of an observer that ended.
  count(last) {
    const observers = new Set(), metas = new Set(); let empty = 0;
    const visit = (m) => { if (metas.has(m)) return; metas.add(m); for (const w of m.observed.values()) { if (!w.observers.size) empty++; for (const o of w.observers) observers.add(o); } for (const q of m.proxied.values()) visit(q); };
    for (const p of this.pairs) if (p.proxy) visit(T._meta(p.proxy)); for (const s of this.signals) visit(T._meta(s.s));
    const calcs = this.calcs.length + this.lost, most = calcs + (last ? this.watchers.filter((o) => !o.dead).length : this.watchers.filter((o) => !o.dead).length + this.views.filter((v) => !v.dead && v.o).length);
    if (observers.size > most) fail(`${observers.size} observers for ${most} users`);
    this.most = Math.max(this.most ?? 0, empty);
  }
  finish() {
    this.attempt(() => this.paint()); this.check();
    for (const p of this.reach()) { const bare = (o) => JSON.stringify(Object.fromEntries(Object.entries(o).filter(([k]) => k[0] !== "c").map(([k, v]) => [k, object(v) ? (this.byTarget.get(T._meta(v)?.target ?? v) ?? this.byMirror.get(v)).n + "#" : show(v)]))); if (bare(p.target) !== bare(p.mirror)) fail(`object ${p.n} is ${bare(p.target)} and not ${bare(p.mirror)}`); }
    for (const p of this.reach()) for (const k of Object.keys(p.mirror)) { this.compare(() => deep(p.proxy[k], 3), () => deep(wrap(p.mirror)[k], 3), `at the end a read of ${p.n}.${k}`); this.check(); }
    for (const o of this.watchers) if (!o.dead) this.end(o); for (const v of this.views) this.attempt(() => this.unmount(v));
    this.count(true);
  }
}

// ---------------------------------------------------------------- runs
const WEIGHTS = { set: 24, replace: 2, again: 2, delete: 4, computed: 8, array: 10, signal: 6, resolve: 3, observe: 7, watch: 3, cancel: 2, mount: 4, render: 2, commit: 2, unmount: 1, paint: 5, read: 5, canopy: 1, "batch(": 4, "in(": 1, "effect(": 1, stop: 0.5 };
const rng = (seed) => { let x = (seed * 2654435761) >>> 0 || 1; return () => { x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0; return x / 2 ** 32; }; };
export const generate = (seed, n) => {
  const r = rng(seed); for (let i = 0; i < 5; i++) r();
  const weights = { ...WEIGHTS }; for (const k of Object.keys(weights)) { if (r() < 0.1) weights[k] = 0; else if (r() < 0.1) weights[k] *= 4; if (off.has(k) || off.has(k.replace("(", ""))) weights[k] = 0; if (only.size && !only.has(k)) weights[k] = 0; }
  const total = Object.values(weights).reduce((a, b) => a + b, 0), num = () => Math.floor(r() * 960);
  const events = [["observe", num(), num(), num(), num()]];
  for (let i = 0; i < n; i++) { let x = r() * total, t; for (const [k, w] of Object.entries(weights)) { t = k; if ((x -= w) < 0) break; } events.push([t, num(), num(), num(), num()]); if (t.endsWith("(")) { const size = 1 + Math.floor(r() * 5); events.push(...Array.from({ length: 0 })); closes.push(i + size); } while (closes.length && closes.at(-1) <= i) { closes.pop(); events.push([")"]); } }
  closes.length = 0;
  return { gc: pick([0, 1, 3, 50], Math.floor(r() * 4)), events };
};
const closes = [];
export const run = (test, trace = false) => {
  let w, at = "start";
  try {
    w = new World(test, trace); let i = 0; const { events } = test;
    const go = (depth) => { while (i < events.length) {
      const e = events[i++]; at = e.join(); if (e[0] === ")") { if (depth) return; continue; }
      if (e[0].endsWith("(")) {
        w.say(e[0]); const body = () => { w.locked++; const inner = w.inner; w.inner ||= e[0] !== "batch("; try { go(depth + 1); } finally { w.locked--; w.inner = inner; } };
        // The events after an error in a batch are outside of it.
        let threw = false; const f = e[0] === "batch(" ? () => w.ctx.batch(body)
          : e[0] === "in(" ? () => { let first = true; w.lost++; const stop = w.ctx.observe(() => { if (first) { first = false; body(); } }); stop(); w.lost--; }
          : () => { const [s, set] = w.ctx.signal(0); const stop = w.ctx.watch(() => s.value, body); set(1); stop(); };
        if (depth) { f(); } else { w.attempt(() => { try { f(); } catch (x) { threw = x instanceof Boom; throw x; } }); if (threw) w.attempt(() => w.ctx.batch(() => {})); }
        w.say(")");
      } else if (depth) w.event(e); else w.attempt(() => w.event(e));
      if (!depth) { w.runs = 0; w.check(); }
    } };
    go(0); at = "end"; w.runs = 0; w.finish();
    return { ok: true, w };
  } catch (e) { return { ok: false, message: e instanceof Failure ? e.message : "THROWN " + (e?.stack ?? e), at, w }; }
};
const kind = (m) => m.replace(/:(?! N).*/s, "").replace(/\d+/g, "N").slice(0, 70);
export const reduce = (test, want) => {
  let { gc, events } = test; const bad = (events) => { const r = run({ gc, events }); return !r.ok && kind(r.message) === want; };
  for (let again = true; again; ) { again = false;
    for (let size = Math.ceil(events.length / 2); size >= 1; size = size === 1 ? 0 : Math.ceil(size / 2))
      for (let i = 0; i < events.length; ) { const cut = [...events.slice(0, i), ...events.slice(i + size)]; if (bad(cut)) { events = cut; again = true; } else i += size; }
    // Smaller numbers, too.
    for (let i = 0; i < events.length; i++) for (let j = 1; j < events[i].length; j++) for (const x of [0, 1, 2, 3, 5]) { if (events[i][j] <= x) break; const e = events[i].slice(); e[j] = x; const cut = events.with(i, e); if (bad(cut)) { events = cut; again = true; break; } } }
  return { gc, events };
};
console.error = () => {};
const seeds = Number(args[0] ?? 1000), first = Number(args[1] ?? 1), length = Number(args[3] ?? 40);
if (flags.has("--one")) { const r = run(generate(first, length), true); console.log(r.ok ? "ok" : r.message, r.at ?? ""); process.exit(0); }
const found = new Map(), sum = { useful: 0, useless: 0, glitch: 0, most: 0 }; let bad = 0;
for (let s = first; s < first + seeds; s++) {
  const test = generate(s, length), r = run(test);
  if (r.w) { for (const k of ["useful", "useless", "glitch"]) sum[k] += r.w[k]; sum.most = Math.max(sum.most, r.w.most ?? 0); }
  if (!r.ok) { bad++; const k = kind(r.message); if (!found.has(k)) found.set(k, []); found.get(k).push({ s, test }); }
}
console.log(`${seeds} seeds from ${first}, ${length} events each: ${bad} failed. Runs: ${sum.useful} useful, ${sum.useless} useless, ${sum.glitch} with a passing value; at most ${sum.most} empty records`);
for (const [k, xs] of [...found].sort((a, b) => b[1].length - a[1].length)) {
  console.log(`\n== ${xs.length} × ${k}   seeds ${xs.slice(0, 6).map((x) => x.s)}`);
  if (flags.has("--reduce")) {
    let best = null; for (const x of xs.slice(0, 4)) { const small = reduce(x.test, k); if (!best || small.events.length < best.events.length) best = small; }
    console.log("  gc", best.gc, JSON.stringify(best.events)); const r = run(best, true); console.log("  =>", r.message, "at", r.at);
  }
}
