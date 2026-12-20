// Randomised test of views on the store: `model.mjs`, with views that stay open.
// After each step, what a view saw last must equal what the same read gives now.
// Kinds: array, one, a computed over array, the status, the kept scopes, and a
// component of @tilia/react.
// Run from the `query` folder of the repository, after `npx rescript`:
//   node views.mjs [seeds] [first seed] [src folder] [events] [--one] [--boom]
// --boom: some views of the app throw when their query changes.
// A run is a list of abstract events, so a failure is reduced by removing events.
import { pathToFileURL } from "node:url";
import { createRequire } from "node:module";
import { resolve as path } from "node:path";
const args = process.argv.slice(2).filter((a) => !a.startsWith("--"));
const flags = new Set(process.argv.slice(2).filter((a) => a.startsWith("--")));
const here = process.cwd();
const src = path(here, args[2] ?? "src");
const { make, Store } = await import(pathToFileURL(src + "/TiliaQuery.mjs").href);
// --worker: the store runs in a SharedWorker that the browser can stop, with two pages.
const WORKER = flags.has("--worker"), Worker = WORKER ? await import(pathToFileURL(src + "/TiliaQueryWorker.mjs").href) : null;
const locks = new Map(), realTimeout = globalThis.setTimeout; let mailbox = null;
if (WORKER) {
  Object.defineProperty(globalThis.navigator ?? (globalThis.navigator = {}), "locks", { configurable: true, value: { request: (name, _o, taken) => new Promise(() => locks.get(name)(taken)) } });
  globalThis.BroadcastChannel = class { postMessage() {} };
  globalThis.setTimeout = (f, ms, ...more) => (ms === 50 && mailbox ? (mailbox.push(f), 0) : realTimeout(f, ms, ...more));
}
let worlds = 0;
const require = createRequire(here + "/x.js");
const Tilia = await import(pathToFileURL(require.resolve("tilia/src/Tilia.mjs")).href);

const pick = (xs, i) => xs[i % xs.length];
const turn = () => new Promise((r) => setImmediate(r));
const clone = (v) => JSON.parse(JSON.stringify(v));
const same = (a, b) => canon(a) === canon(b);
const canon = (v) =>
  JSON.stringify(v, (_, x) => (x && typeof x === "object" && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort()) : x));

// ---------------------------------------------------------------- domain
const SCOPES = ["a", "b", "c"];
const QUERIES = [
  { place: "a" }, { place: "b" }, { place: "a", seen: 0 }, { place: "b", seen: 1 }, { place: "c" },
  {}, { seen: 0 }, { place: "x" }, { place: "z" },
];
const matches = (q, r) => (q.place === undefined || q.place === r.place) && (q.seen === undefined || q.seen === r.seen);
const scopeOf = (q) => (SCOPES.includes(q.place) ? q.place : undefined);

// ---------------------------------------------------------------- server
class Server {
  constructor() {
    this.seq = 0; this.log = []; this.lost = new Set(); this.universe(0);
    this.accepted = new Map(); // mark -> count
    this.removedIds = new Map(); // id -> count of accepted removes
    this.listeners = new Set(); this.unreadable = new Set();
  }
  universe(n) {
    this.era = n; this.rows = new Map(); this.guests = { a: new Set(), b: new Set(), c: new Set() }; this.next = 0; this.log = [];
    this.lost = new Set();
    const s = "~" + n;
    const put = (id, place, seen) => { this.rows.set(id + s, { id: id + s, place, seen, title: "t0", mark: 0, version: 1 }); };
    if (flags.has("--small")) { put("a1", "a", 0); put("b1", "b", 0); put("x1", "x", 0); this.guests.a.add("x1" + s); this.states = [this.photo()]; this.base = this.seq; return; }
    put("a1", "a", 0); put("a2", "a", 1); put("b1", "b", 0); put("b2", "b", 1); put("c1", "c", 0); put("z1", "z", 0); put("x1", "x", 0);
    this.guests.a.add("x1" + s); this.guests.b.add("x1" + s);
    this.states = [this.photo()]; this.base = this.seq;
  }
  photo() { return { rows: new Map([...this.rows].map(([k, v]) => [k, clone(v)])), guests: { a: new Set(this.guests.a), b: new Set(this.guests.b), c: new Set(this.guests.c) } }; }
  at(seq) { return this.states[seq - this.base]; }
  in(scope, id, state = this) { const r = state.rows.get(id); return !!r && (r.place === scope || state.guests[scope].has(id)); }
  members(scope, state = this) { return [...state.rows.keys()].filter((id) => this.in(scope, id, state)); }
  change(id, f) {
    const before = SCOPES.filter((s) => this.in(s, id));
    f();
    const after = SCOPES.filter((s) => this.in(s, id));
    this.seq++;
    for (const s of new Set([...before, ...after])) this.log.push({ seq: this.seq, scope: s, id });
    this.states.push(this.photo());
    for (const l of this.listeners) l(id);
  }
  put(row) { const version = (this.rows.get(row.id)?.version ?? 0) + 1; const r = { ...clone(row), version }; this.change(r.id, () => this.rows.set(r.id, r)); return r; }
  del(id) { this.change(id, () => { this.rows.delete(id); for (const s of SCOPES) this.guests[s].delete(id); }); }
  readable(r) { return !this.lost.has(r.place); }
  select(q) { return [...this.rows.values()].filter((r) => this.readable(r) && matches(q, r)).map(clone); }
  touched(scope, since) { return new Set(this.log.filter((l) => l.scope === scope && l.seq > since).map((l) => l.id)); }
  // One operation. `null`: try again later.
  apply(op, era) {
    if (era !== this.era) return { kind: "old" };
    if (op.op === "remove") {
      const r = this.rows.get(op.id);
      if (r && !this.readable(r)) { this.unreadable.add(op.id); return { kind: "reject", id: op.id }; }
      if (r) this.del(op.id);
      this.removedIds.set(op.id, (this.removedIds.get(op.id) ?? 0) + 1);
      return { kind: "removed", id: op.id };
    }
    const v = op.value, r = this.rows.get(v.id);
    if (r && !this.readable(r)) this.unreadable.add(v.id);
    if (this.lost.has(v.place) || (r && !this.readable(r))) return { kind: "reject", id: v.id };
    if (v.title === "bad" && !r) this.unreadable.add(v.id);
    if (v.title === "bad") return { kind: "reject", id: v.id };
    if (r && v.version !== r.version) return { kind: "conflict", value: clone(r) };
    this.accepted.set(v.mark, (this.accepted.get(v.mark) ?? 0) + 1);
    return { kind: "set", value: clone(this.put(v)) };
  }
}

// ---------------------------------------------------------------- storage, with the order of IndexedDB
class Disk { constructor() { this.data = new Map(); this.commits = 0; } }
class Kv {
  constructor(disk, world) { this.disk = disk; this.world = world; this.pending = new Map(); this.jobs = []; this.alive = true; this.scheduled = false; this.abort = 0; this.closed = false; }
  flush() { if (this.pending.size) { this.jobs.push({ writes: this.pending }); this.pending = new Map(); } }
  get api() {
    return {
      get: (tag, keys, set) => { if (!this.alive) return; this.flush(); this.jobs.push({ read: () => {
        const at = (k) => this.disk.data.get(tag + "\0" + k);
        const ks = keys ?? this.keys(tag); return ks.map(at).filter((v) => v !== undefined); }, set }); },
      keys: (tag, set) => { if (!this.alive) return; this.flush(); this.jobs.push({ read: () => this.keys(tag), set }); },
      set: (tag, key, value) => { if (!this.alive) return; this.pending.set(tag + "\0" + key, value);
        if (!this.scheduled) { this.scheduled = true; queueMicrotask(() => { this.scheduled = false; this.flush(); }); } },
    };
  }
  keys(tag) { const p = tag + "\0"; return [...this.disk.data.keys()].filter((k) => k.startsWith(p)).map((k) => k.slice(p.length)); }
  step() {
    const job = this.jobs.shift(); if (!job) return false;
    if (job.writes) {
      if (this.closed) return true;
      if (this.abort > 0) { this.abort--; this.world.aborts++; return true; }
      for (const [k, v] of job.writes) v === undefined ? this.disk.data.delete(k) : this.disk.data.set(k, v);
      this.world.committed(job.writes);
    } else { const v = this.closed ? [] : job.read(); if (this.alive) quiet(() => job.set(v)); }
    return true;
  }
}

// ---------------------------------------------------------------- world
class Failure extends Error {}
class Boom extends Error {}
// The error of a view reaches the code that made the change: here, the app survives it.
const quiet = (f) => { try { return f(); } catch (e) { if (!(e instanceof Boom)) throw e; } };
const fail = (m) => { throw new Failure(m); };

// ---------------------------------------------------------------- views
const PROBES = ["array", "one", "computed", "count", "status", "rejected", "kept", "keys", "component", "array"];
const row = (r) => [r.id, r.place, r.seen, r.title, r.mark, r.version].join("/");
const answer = (a) => (a === "loading" || a === undefined ? "loading" : typeof a !== "object" ? String(a) : a.data !== undefined ? a.claim + " " + (Array.isArray(a.data) ? a.data.map(row).join() : row(a.data)) : "no " + canon(a.reason));
const reader = (kind, query, store, q, x) => ({
  array: () => answer(query.array(q)),
  one: () => answer(query.one(q)),
  component: () => answer(query.array(q)),
  computed: () => answer(query.array(q)).length + answer(query.array(q)),
  count: () => { const a = query.array(q); return String(a?.data?.filter((r) => r.seen).length); },
  status: () => store.status.pending + " " + store.status.rejected.length,
  rejected: () => store.status.rejected.map((r) => r.rejection + (r.edited ?? r.base).id + (r.edited ?? r.base).title).join(),
  kept: () => canon({ ...store.scopes?.kept }),
  keys: () => Object.keys(store.scopes?.kept ?? {}).sort().join() + store.scopes?.kept[x],
})[kind];

class World {
  constructor(opts) {
    this.opts = opts; this.server = new Server(); this.disk = new Disk(); this.now = 1e6; this.aborts = 0; this.crashes = 0;
    this.mark = 0; this.writes = new Map(); this.trace = []; this.views = new Set(); this.kept = new Map(); this.dropped = new Map();
    this.online = true; this.errors = []; this.discarded = new Set(); this.problem = null; this.cleared = 0; this.remembered = new Map(); this.repeat = new Set(); this.writers = new Map(); this.sent = 0; this.unclear = false; this.flaky = 0; this.followed = new Set(); this.probes = []; this.seenRuns = 0;
  }
  say(m) { if (this.opts.trace) console.log("   ", m); }
  committed(writes) {
    // Which writes of the person are durable.
    for (const [k, v] of writes) if (k.startsWith("outbox\0") && v) { const e = JSON.parse(v); const id = e.op.op === "remove" ? e.op.id : e.op.value.id; const w = this.writes.get(id); if (w && (e.op.op === "remove" ? w.remove : w.mark === e.op.value.mark)) w.durable = true; }
    if (this.opts.storage !== false) this.checkStorage();
  }
  stored(tag) { const p = tag + "\0"; return new Map([...this.disk.data].filter(([k]) => k.startsWith(p)).map(([k, v]) => [k.slice(p.length), v])); }
  // What a stamp promises, at each commit.
  checkStorage(strict) {
    const S = this.server;
    for (const [scope, v] of this.stored("keep")) {
      const { stamp } = JSON.parse(v); if (stamp === undefined || !SCOPES.includes(scope)) continue;
      const [era, s] = stamp.split(":").map(Number); if (era !== S.era) { if (strict) fail(`old scope ${scope} after a clear`); continue; }
      const state = S.at(s); if (!state) fail("no state for stamp " + stamp);
      const members = this.stored("in:" + scope), rows = this.stored("row"), touched = S.touched(scope, s);
      for (const id of S.members(scope, state)) if (!touched.has(id)) {
        if (!members.has(id)) fail(`storage: ${scope}@${s} misses member ${id}`);
        if (!rows.has(id) && this.aborts) continue; // the scope is downloaded again
        if (!rows.has(id)) fail(`storage: ${scope}@${s} misses row ${id}`);
        const row = JSON.parse(rows.get(id));
        if (!same(row, S.rows.get(id))) {
          const others = SCOPES.filter((o) => o !== scope && this.stored("keep").has(o) && this.stored("in:" + o).has(id));
          if (others.length) { this.m9 = true; continue; }
          // Limit: an aborted release or drop, then a write to one of its rows.
          if (this.aborts && this.app.scopes?.kept[scope] === undefined) { this.limit = true; continue; }
          fail(`storage: ${scope}@${s} has an old row ${id}: ${rows.get(id)} / ${JSON.stringify(S.rows.get(id))}`);
        }
      }
      const was = new Set(S.members(scope, state));
      for (const id of members.keys()) if (!was.has(id) && !touched.has(id)) fail(`storage: ${scope}@${s} has ${id}, which is not in it`);
    }
  }
  // ------------------------------------------------ the app
  start() {
    const w = this, kv = new Kv(this.disk, this);
    const [online, setOnline] = Tilia.signal(this.online);
    const app = { kv, setOnline, alive: true, known: false, fetches: [], pushes: [], feeds: [], views: new Map(), flight: new Map(), wires: { rest: [] }, session: this.server.era };
    this.app = app;
    const guard = (f) => (...a) => { if (app.alive) f(...a); };
    const remote = {
      online,
      fetch: (query, channel) => {
        const f = { query, channel, era: app.session, phase: "asked", open: true };
        channel.finally(() => { f.open = false; });
        app.fetches.push(f);
      },
      push: (ops, channel) => {
        for (const op of ops) {
          const key = op.op === "remove" ? "-" + op.id : "+" + op.value.mark;
          if (app.flight.has(key) && !w.aborts && !(WORKER && (op.op === "remove" || w.repeat.has(op.value.mark)))) { if (w.opts.trace) console.log(new Error().stack.split("\n").slice(1,9).join("\n")); fail("duplicate: sent while in flight " + key); }
          const id = op.op === "remove" ? op.id : op.value.id;
          if (!(WORKER && app.clearing) && !id.endsWith("~" + app.session)) fail("a cleared write was sent: " + id);
          app.flight.set(key, "out");
        }
        app.pushes.push({ ops: ops, sent: 0, channel, era: app.session, answers: [] });
      },
    };
    const follow = (scope, stamp, channel) => {
      const feed = { scope, channel, sent: stamp, era: app.session, open: true, out: [], first: true };
      if (w.app === app) for (const other of app.feeds) if (other.open && other.scope === scope) fail("two follows of " + scope);
      channel.finally(() => { feed.open = false; feed.out = []; });
      app.feeds.push(feed);
    };
    const config = {
      id: (r) => r.id, matches, now: () => w.now, key: canon,
      onError: (q, m) => w.errors.push({ q, m }),
      store: Store.custom({ remote, persist: kv.api, merge: Store.byMember({ ignore: ["version"] }), scopes: this.opts.noScopes ? undefined : { scope: scopeOf, follow } }),
    };
    if (WORKER) return this.serve(app, config);
    const [query, store] = make(config);
    app.query = query; app.store = store;
    app.scopes = store._alone && !this.opts.noScopes ? store._alone((era) => { app.known = true; app.eraSaid = era; }) : undefined;
    app.scopes = app.scopes?.scopes ?? app.scopes;
    if (!store._alone || this.opts.noScopes) kv.api.keys("none", () => { app.known = true; });
    // The page sends a clear again, until it is done.
    if (this.unclear) { app.known = false; app.clearing = true; this.attempt(app); }
  }
  // ------------------------------------------------ a worker and two pages
  serve(app, config) {
    const w = this, page = () => w.pages[w.who];
    Object.defineProperties(app, {
      views: { value: w.allViews }, known: { get: () => !w.cl, set() {} }, clearing: { get: () => w.cl, set: (x) => { w.cl = x; } },
      store: { get: () => page().store }, scopes: { get: () => page().store.scopes },
      query: { get: () => ({ array: (q) => page().query.array(q), tick: () => { w.app.beat?.(); for (const p of w.pages) p.query.tick(); } }) },
    });
    let taken; locks.set("@tilia/query " + w.name, (f) => { taken = f; });
    app.beat = Worker.serve({ ...config, onError: (q, m) => w.errors.push({ q, m }) }, w.name);
    const onconnect = globalThis.onconnect; app.connect = (port) => onconnect({ ports: [port] });
    w.mail.push(() => app.alive && taken());
  }
  port(app) {
    const w = this, early = [], n = (w.ports = (w.ports ?? 0) + 1), log = (dir, data) => flags.has("--mail") && w.say(`      port ${n} ${dir} ` + data.replace(/\d\.\d+/g, "").slice(0, 200)); let closed = false, hear = null;
    const outside = { postMessage: (data) => w.mail.push(() => { if (!app.alive) return; log("->", data); hear ? hear({ data }) : early.push({ data }); }), onmessage() {}, close() { closed = true; } };
    const inside = { postMessage: (data) => app.alive && w.mail.push(() => { if (!closed) { log("<-", data); outside.onmessage({ data }); } }), close() {}, get onmessage() { return hear; }, set onmessage(f) { hear = f; early.splice(0).forEach(f); } };
    app.connect(inside); return { port: outside };
  }
  openPages() {
    const w = this; w.pages = [0, 1].map((who) => {
      const start = () => { if (!w.app?.alive) w.start(); return w.port(w.app); };
      const [query, store] = make({ id: (r) => r.id, matches, now: () => w.now, key: canon, onError: (q, m) => w.errors.push({ q, m }), store: Worker.shared(start, () => {}) });
      return { query, store };
    });
    if (w.unclear) { w.cl = true; w.attempt(w.app); }
  }
  async post() { while (this.mail.length) { quiet(this.mail.shift()); await turn(); } }
  look(a, b, c) {
    if (this.probes.length > 7) return false;
    const kind = PROBES[a % PROBES.length], q = QUERIES[b % QUERIES.length], { query, store } = WORKER ? this.pages[this.who] : this.app;
    const p = { name: kind + " " + canon(q) + (WORKER ? " of page " + this.who : ""), kind, q, runs: 0 }, read = reader(kind, query, store, q, pick(SCOPES, c));
    p.now = () => read();
    const saw = (v) => { p.runs++; this.seenRuns++; p.seen = v; if (flags.has("--views")) this.say("      " + p.name + " saw " + v); };
    if (kind === "component") {
      const render = () => { p.dirty = false; const o = Tilia._observe(() => { p.dirty = true; }); saw(read()); Tilia._done(o); if (p.o) Tilia._clear(p.o); p.o = o; Tilia._ready(o, true); if (c % 2 && !p.dirty) { Tilia._clear(o); Tilia._ready(o, true); } };
      p.paint = () => { for (let i = 0; p.dirty; i++) { if (i > 50) fail(p.name + " renders without end"); render(); } };
      p.close = () => Tilia._clear(p.o); render();
    } else if (kind === "computed" || kind === "count") { const box = Tilia.tilia({ v: Tilia.computed(read) }); p.close = Tilia.observe(() => saw(box.v)); }
    else p.close = Tilia.observe(() => saw(read()));
    this.probes.push(p); return p.name;
  }
  // Each view saw last what a read gives now, and one row is the same everywhere.
  checkProbes() {
    const known = new Map();
    for (const p of this.probes) { p.paint?.(); const now = p.now(); if (p.seen !== now) fail(`${p.kind} is old: saw ${p.seen} / now ${now}  [${p.name}]`); }
    if (!WORKER) for (const p of this.probes) if (p.q && p.kind === "array") { const a = this.app.query.array(p.q); for (const r of a?.data ?? []) {
      // An answer to another query can bring a row that this list keeps until its own answer.
      if (!matches(p.q, r)) { if (flags.has("--strict")) fail(`array shows a row that does not match: ${row(r)}  [${p.name}]`); this.strangers = (this.strangers ?? 0) + 1; }
      if (known.has(r.id) && known.get(r.id) !== row(r)) fail(`one row has two values: ${known.get(r.id)} / ${row(r)}`); known.set(r.id, row(r)); } }
  }
  shut(i) { if (!this.probes.length) return false; const [p] = this.probes.splice(i % this.probes.length, 1); p.close(); return p.name; }
  open(i) {
    const q = QUERIES[i % QUERIES.length], k = (WORKER ? this.who : "") + canon(q), app = this.app;
    if (app.views.has(k)) return false;
    const v = { q, answer: "loading", rows: [] }, query = app.query;
    v.close = () => {}; v.close = quiet(() => Tilia.observe(() => {
      v.answer = query.array(q);
      v.claim = v.answer?.data ? v.answer.claim : v.answer?.reason ? "nodata:" + (v.answer.reason.reason ?? JSON.stringify(v.answer.reason)) : "loading";
      v.rows = v.answer?.data ? v.answer.data.map((r) => ({ id: r.id, place: r.place, seen: r.seen, title: r.title, mark: r.mark, version: r.version })) : [];
    })) ?? v.close;
    app.views.set(k, v);
    return true;
  }
  close(i) { const vs = [...this.app.views.entries()]; if (!vs.length) return false; const [k, v] = vs[i % vs.length]; v.close(); this.app.views.delete(k); return k; }
  kill(commit, all = true) {
    const app = this.app;
    if (WORKER) { for (const m of this.writes.values()) this.repeat.add(m.mark); if (this.mail.length) this.dropped.clear(); }
    if (app.kv.jobs.length || app.kv.pending.size) this.dropped.clear(); // the drop may not have run
    for (let i = 0; i < commit && app.kv.jobs.length; i++) { const j = app.kv.jobs.shift(); if (j.writes) { app.kv.jobs.unshift(j); app.kv.step(); } }
    if (all) { for (const p of this.probes) p.close(); this.probes = []; for (const v of app.views.values()) v.close(); if (WORKER) { app.views.clear(); this.pages.forEach((p) => p.query.dispose()); this.mail = mailbox = []; } }
    app.alive = false; app.kv.alive = false; app.kv.jobs = []; app.kv.pending = new Map();
    for (const p of app.pushes) this.interrupted(p);
    for (const v of this.stored("outbox").values()) this.repeat.add(JSON.parse(v).op.value?.mark);
    this.unclear = all && app.clearing; if (WORKER && all) this.cl = false;
    app.fetches = []; app.pushes = []; for (const f of app.feeds) { f.open = false; f.out = []; }
    this.crashes++;
    for (const [id, w] of this.writes) if (!w.durable) this.writes.delete(id); // it never reached storage
    quiet(() => app.setOnline(false)); if (!WORKER) quiet(() => app.query.dispose()); // free its observers
  }
  // Two pages that write one row have no order between them.
  wrote(id) { const by = this.writers.get(id); if (by === undefined) this.writers.set(id, this.who); else if (by !== this.who) this.writers.set(id, "both"); }
  shown() { const m = new Map(); for (const v of this.app.views.values()) for (const r of v.rows) m.set(r.id, r); return [...m.values()].sort((a, b) => (a.id < b.id ? -1 : 1)); }
  setOnline(on) {
    this.online = on; const app = this.app;
    if (!on) {
      for (const f of app.feeds.filter((f) => f.open)) { f.out = []; quiet(() => f.channel.end()); }
      const ps = app.pushes; app.pushes = []; for (const p of ps) { this.interrupted(p); this.unflight(p); if (!p.done) quiet(() => p.channel.retry()); }
      const fs = app.fetches; app.fetches = []; for (const f of fs) if (f.phase === "live") quiet(() => f.channel.end()); else quiet(() => f.channel.fail("offline"));
    }
    quiet(() => app.setOnline(on));
  }
  print() { const a = this.app; return canon({ views: [...a.views.values()].map((v) => [v.q, v.claim, v.rows]), pending: a.store.status.pending, rejected: a.store.status.rejected.map((r) => [r.rejection, (r.edited ?? r.base).id]), fetches: a.fetches.length, pushes: a.pushes.map((p) => p.ops.length), disk: [...this.disk.data].filter(([k]) => !k.startsWith("none")).sort((x, y) => (x[0] < y[0] ? -1 : 1)) }); }
  refusals() { if (this.app.alive) for (const r of this.app.store.status.rejected) { const id = (r.edited ?? r.base).id; if (!this.followed.has(id)) this.server.unreadable.add(id); } }
  interrupted(p) { for (const op of p.ops0 ?? p.ops) if (op.op === "upsert") this.repeat.add(op.value.mark); }
  unflight(p) { for (const op of p.ops0 ?? p.ops) this.app.flight.delete(op.op === "remove" ? "-" + op.id : "+" + op.value.mark); }
  // ------------------------------------------------ one network step
  // Moves: the server reads a fetch, a fetch answer lands, the server takes one write, an answer lands, a feed is computed, a feed lands.
  // What a delivery of a follow named, and the writes that were refused.
  moves() {
    const app = this.app, m = [], S = this.server;
    for (let p; (p = app.pushes[0]) && (p.ops0 ??= p.ops.slice()) && (p.sent >= p.ops.length || p.stop) && !p.answers.length; ) app.pushes.shift();
    const land = (msg, name, f) => m.push([name, f, msg.n]);
    for (const f of app.fetches) {
      if (f.phase === "asked") m.push(["fetch read", () => { f.out = [this.msg(f.era === S.era ? S.select(f.query) : [])]; f.seq = S.seq; f.phase = "answered"; }]);
      else if (f.out.length) land(f.out[0], "fetch lands " + canon(f.query) + canon(f.out[0].v.map((r) => r.id + "@" + r.version)), () => {
        const rows = f.out.shift().v; const liveMode = this.opts.live && !scopeOf(f.query);
        if (liveMode) { f.phase = "live"; f.channel.live(rows); } else { app.fetches = app.fetches.filter((x) => x !== f); f.channel.fresh(rows); }
      });
      else if (f.phase === "live" && f.open && f.seq !== S.seq && f.era === S.era) m.push(["live computed", () => { f.seq = S.seq; f.out.push(this.msg(S.select(f.query))); }]);
    }
    const p = app.pushes[0];
    if (p) {
      p.ops0 ??= p.ops.slice();
      if (p.sent < p.ops.length && !p.stop) m.push(["server takes " + canon(p.ops[p.sent]), () => {
        const op = p.ops[p.sent++];
        // The session of before the clear is over: the server does not know who writes.
        const old = WORKER && !(op.op === "remove" ? op.id : op.value.id).endsWith("~" + S.era);
        if (old) this.flaky++;
        if (this.flaky > 0) { this.flaky--; p.stop = true; p.answers.push(this.msg({ kind: "retry" })); return; }
        p.answers.push(this.msg({ ...S.apply(op, p.era), op }));
      }]);
      for (const p of app.pushes) if (p.answers.length) { land(p.answers[0], "answer lands " + canon(p.answers[0].v), () => {
        const a = p.answers.shift().v; const c = p.channel;
        if (a.op) app.flight.delete(a.op.op === "remove" ? "-" + a.op.id : "+" + a.op.value.mark);
        if (a.kind === "set") c.set(a.value); else if (a.kind === "removed") c.removed(a.id);
        else if (a.kind === "conflict") c.conflict(a.value); else if (a.kind === "reject") c.reject(a.id, "no", "refused");
        else if (a.kind === "retry") { p.done = true; this.unflight(p); c.retry(); }
      }); break; }
    }
    for (const f of app.feeds) if (f.open) {
      const stampNow = S.era + ":" + S.seq;
      if (f.era === S.era && f.sent !== stampNow || f.first) m.push([`feed ${f.scope} computed`, () => {
        if (f.era !== S.era || S.lost.has(f.scope)) { f.out.push(this.msg(["lost"])); f.first = false; f.sent = stampNow; return; }
        const ids = S.members(f.scope); const [e, s] = (f.sent ?? "").split(":").map(Number);
        if (f.sent === undefined || e !== S.era || this.forget) { this.forget = false; f.out.push(this.msg(["whole", ids.map((id) => clone(S.rows.get(id))), stampNow])); }
        else if (f.sent !== stampNow) { const t = [...S.touched(f.scope, s)]; f.out.push(this.msg(["changes", t.filter((id) => S.in(f.scope, id)).map((id) => clone(S.rows.get(id))), t.filter((id) => !S.in(f.scope, id)), stampNow])); }
        if (f.first) f.out.push(this.msg(["live"])); f.first = false; f.sent = stampNow;
      }]);
      if (f.out.length) land(f.out[0], `feed ${f.scope} lands ` + canon(f.out[0].v), () => { const [k, ...a] = f.out.shift().v; if (k === "lost") this.gone(f.scope); if (k === "whole" || k === "changes") a[0].forEach((r) => this.followed.add(r.id)); f.channel[k](...a); });
    }
    if (flags.has("--wild")) return m;
    const line = (x) => (this.opts.wire ? true : x[0].startsWith("feed"));
    const first = Math.min(...m.filter((x) => x[2] && line(x)).map((x) => x[2]));
    return m.filter((x) => !x[2] || !line(x) || x[2] === first);
  }
  // With one connection, messages arrive in the order of the server.
  msg(v) { return { v, n: ++this.sent }; }
  gone(scope) { this.kept.delete(scope); const known = new Set(this.stored("in:" + scope).keys());
    for (const v of this.stored("query").values()) { const q = JSON.parse(v); if (q.query && scopeOf(q.query) === scope) q.ids.forEach((id) => known.add(id)); }
    if (this.server.lost.has(scope)) this.dropped.set(scope, known); }
  async clear() {
    const app = this.app;
    this.server.universe(this.server.era + 1); app.session = this.server.era; this.writes.clear(); this.kept.clear(); this.dropped.clear(); this.cleared++;
    app.flight.clear(); for (const p of app.pushes) p.old = true;
    for (const v of app.views.values()) v.close(); app.views.clear();
    app.clearing = true; app.known = false;
    this.attempt(app);
  }
  attempt(app) { app.store.clear().then(() => { app.clearing = false; app.known = true; this.unclear = false; }, () => (WORKER || app.alive) && this.attempt(app)); }
  // ------------------------------------------------ events
  async event([t, a, b, c]) {
    // A worker that says nothing for 15 seconds is stopped: --slow lets a live one do it.
    if (WORKER && (t === "tick" || t === "long") && !flags.has("--slow")) await this.post();
    if (WORKER) { this.who = c % 2; if (!this.app.alive) { if (t === "net" || t === "kv" || t === "crash") return; } }
    const app = this.app, S = this.server, user = app.known && !app.clearing; let said = t;
    const s = "~" + S.era;
        const write = (row) => { const mark = ++this.mark; const r = { ...row, mark }; this.writes.set(r.id, { mark, durable: false }); this.wrote(r.id); this.remembered.set(r.id, r); app.store.upsert(r); return JSON.stringify(r); };
    switch (t) {
      case "net": { const m = this.moves(); if (!m.length) return; const [n, f] = pick(m, a); said = n; f(); break; }
      case "kv": { for (let i = 0; i <= a % 4; i++) { if (!app.kv.step()) break; await turn(); } break; }
      case "drain": { while (app.kv.step()) await turn(); break; }
      case "open": if (!user) return; if (!this.open(a)) return; said += " " + canon(QUERIES[a % QUERIES.length]); break;
      case "look": { if (!user) return; const k = this.look(a, b, c); if (!k) return; said += " " + k; break; }
      // A view of the app that throws at its next run.
      case "boom": { if (!user) return; const q = pick(QUERIES, b), query = WORKER ? this.pages[this.who].query : app.query; let left = 1 + (c % 2); const read = () => { const v = answer(query.array(q)); if (left-- <= 0) { this.say("      throws"); this.booms = (this.booms ?? 0) + 1; throw new Boom("boom"); } return v; };
        if (a % 2) Tilia.observe(read); else { const box = Tilia.tilia({ v: Tilia.computed(read) }); Tilia.observe(() => box.v); } said += " " + canon(q) + (a % 2 ? "" : " computed"); break; }
      case "shut": { const k = this.shut(a); if (!k) return; said += " " + k; break; }
      case "close": { if (!user) return; const k = this.close(a); if (!k) return; said += k; break; }
      case "create": if (!user) return; said += " " + write({ id: `n${this.mark + 1}${s}`, place: pick(["a", "b", "a", "z"], a), seen: b % 2, title: c % 9 === 0 ? "bad" : "t" }); break;
      case "edit": { const rows = this.shown(); if (!user || !rows.length) return; const r = pick(rows, a); if (!r.id.endsWith(s)) fail("a row of before the clear is shown: " + r.id);
        const e = pick([{ seen: 1 - r.seen }, { title: "e" + this.mark }, { place: pick(["a", "b", "z", "c"], c) }, { title: "bad" }, { seen: 1 - r.seen }], b);
        said += " " + write({ ...r, ...e }); break; }
      case "edit old": { const rows = [...this.remembered.values()].filter((r) => r.id.endsWith(s)); if (!user || !rows.length) return; const r = pick(rows, a); said += " " + write({ ...r, title: b % 3 ? "o" + this.mark : "bad" }); break; }
      case "remove": { const rows = this.shown(); if (!user || !rows.length) return; const r = pick(rows, a); this.writes.set(r.id, { remove: true, durable: false, removes: S.removedIds.get(r.id) ?? 0 }); app.flight.delete("-" + r.id); this.wrote(r.id); app.store.remove(r.id); said += " " + r.id; break; }
      case "keep": if (!user || !app.scopes) return; { const x = pick(SCOPES, a); app.scopes.keep(x); this.kept.set(x, 1); this.dropped.delete(x); said += " " + x; } break;
      case "release": if (!user || !app.scopes) return; { const x = pick(SCOPES, a); app.scopes.release(x); this.kept.delete(x); said += " " + x; } break;
      case "drop": if (!user || !app.scopes) return; { const x = pick(SCOPES, a); for (const [k, v] of app.views) if (v.q.place === x && this.opts.tidy) { v.close(); app.views.delete(k); } if (!S.lost.has(x)) { S.lost.add(x); S.seq++; S.states.push(S.photo()); } app.scopes.drop(x); this.kept.delete(x); this.gone(x); said += " " + x; } break;
      case "clear": if (!user || !app.store.clear) return; this.clear(); break;
      case "retry": case "discard": { const xs = app.store.status.rejected; if (!user || !xs.length) return; const r = xs[a % xs.length]; const row = r.edited ?? r.base; said += " " + row.id;
        if (t === "retry") { if (r.edited) { this.repeat.add(row.mark); app.flight.delete("+" + row.mark); } else app.flight.delete("-" + row.id); }
        if (t === "discard") this.writes.delete(row.id); if (flags.has("--box")) this.say("      before retry " + canon(r) + " shown " + canon(this.shown().filter((x) => x.id === row.id)));
        this.wrote(row.id); app.store[t](r); if (t === "retry" && !r.edited) this.writes.set(row.id, { remove: true, durable: false, removes: S.removedIds.get(row.id) ?? 0 }); else if (t === "retry") { const w = this.writes.get(row.id); if (w) w.durable = false; } break; }
      case "offline": if (!this.online) return; this.setOnline(false); break;
      case "online": if (this.online) return; this.setOnline(true); break;
      case "tick": this.now += pick([1e3, 15e3, 31e3, 31e3], a); quiet(() => app.query.tick()); break;
      case "long": if (WORKER) for (const m of this.writes.values()) this.repeat.add(m.mark); // a page that slept sends again
        this.now += pick([4e5, 4 * 864e5, 31 * 864e5], a); quiet(() => app.query.tick()); break;
      case "crash": if (WORKER) { const all = b % 3 === 0; this.kill(a % 3, all); said += all ? " all" : " worker"; await turn(); if (all) this.openPages(); } else { this.kill(a % 3); await turn(); this.start(); } break;
      case "abort": app.kv.abort = 1; break;
      case "flaky": this.flaky = 1; break;
      case "whole": this.forget = true; break;
      // The other people.
      case "bob edits": { const r = pick([...S.rows.values()], a); if (!r) return; const e = pick([{ seen: 1 - r.seen }, { title: "B" + S.seq }, { place: r.place === "x" ? "x" : pick(["a", "b", "z"], c) }], b); S.put({ ...r, ...e }); said += " " + r.id + canon(e); break; }
      case "bob creates": { const id = `s${S.seq + 1}${s}`; S.put({ id, place: pick(["a", "b", "z"], a), seen: b % 2, title: "B", mark: 0 }); said += " " + id + canon(S.rows.get(id)); break; }
      case "bob deletes": { const r = pick([...S.rows.values()], a); if (!r) return; S.del(r.id); said += " " + r.id; break; }
      case "guest": { const id = "x1" + s, x = pick(SCOPES, a); if (!S.rows.has(id)) return; S.change(id, () => {}); if (S.guests[x].has(id)) S.change(id, () => S.guests[x].delete(id)); else { S.guests[x].add(id); S.change(id, () => {}); } said += " " + x; break; }
      case "lose": { const x = pick(SCOPES, a); if (S.lost.has(x)) return; S.lost.add(x); S.seq++; S.states.push(S.photo()); said += " " + x; break; }
      case "regain": { const x = pick(SCOPES, a); if (!S.lost.has(x)) return; S.lost.delete(x); this.dropped.delete(x); S.seq++; S.states.push(S.photo()); said += " " + x; break; }
      default: throw new Error(t);
    }
    this.say(said);
    await turn();
    this.refusals(); if (this.app.alive || WORKER) this.checkProbes();
    if (flags.has("--views")) for (const v of this.app.views.values()) this.say("      view " + canon(v.q) + " " + v.claim + " " + v.rows.map((r) => r.id + "@" + r.version + " seen " + r.seen).join());
    if (flags.has("--print")) console.log(t + " " + this.print());
    if (flags.has("--box")) for (const [k, v] of this.stored("outbox")) this.say("      box " + v);
    if (WORKER && a % 4) await this.post();
    if ((b % 3 === 0 || this.opts.fast) && app === this.app) while (app.kv.alive && app.kv.step()) await turn();
  }
  async calm(net = true) {
    const app = this.app;
    for (let i = 0; i < 6000; i++) {
      await turn();
      if (WORKER && this.mail.length) { quiet(this.mail.shift()); continue; }
      if (this.app.kv.step()) continue;
      if (!net) return;
      const m = this.moves(); if (!m.length) return;
      this.say("  settle: " + m[0][0]);
      quiet(m[0][1]); this.refusals(); this.checkProbes();
      if (flags.has("--box")) for (const [k, v] of this.stored("outbox")) this.say("      box " + v);
    }
    fail("never calm: " + this.moves().map((m) => m[0]).join());
  }
  // ------------------------------------------------ the end
  async settle() {
    if (WORKER) { this.who = 0; if (!this.app.alive) for (let i = 0; i < 2; i++) { this.now += 16e3; this.pages.forEach((p) => p.query.tick()); } await this.post(); }
    const app = this.app, S = this.server; app.kv.abort = 0; this.flaky = 0; this.forget = false;
    await turn();
    if (this.aborts) while (app.kv.step()) await turn();
    if (this.aborts && this.online) { this.setOnline(false); await this.calm(false); }
    if (!this.online) this.setOnline(true);
    for (let i = 0; i < 8; i++) { await this.calm(); this.now += 16e3; quiet(() => app.query.tick()); this.say("tick"); }
    await this.calm(); this.checkProbes();
    if (app.clearing) fail("clear never ends");
    this.checkStorage(true);
    const known = () => true;
    for (const v of app.views.values()) {
      if (v.claim !== "fresh") fail(`view ${canon(v.q)} claims ${v.claim} at the end`);
      const got = v.rows.filter(known).map(canon).sort(), want = S.select(v.q).filter(known).map(canon).sort();
      if (canon(got) !== canon(want)) fail(`view ${canon(v.q)} is fresh and wrong: has ${got.filter((x) => !want.includes(x))} misses ${want.filter((x) => !got.includes(x))}`);
    }
    if (app.store.status.pending !== 0) fail("writes still wait: " + app.store.status.pending);
    if (this.disk.data.size && !this.aborts && this.stored("outbox").size) fail("the stored outbox is not empty");
    const rejected = app.store.status.rejected;
    for (const [id, w] of this.writes) {
      if (this.writers.get(id) === "both") continue;
      if (w.remove) { if ((S.removedIds.get(id) ?? 0) === w.removes && S.rows.has(id) && !rejected.some((r) => (r.edited ?? r.base).id === id)) { if (!w.silent) this.silent = (this.silent ?? 0) + 1; } continue; }
      if (!this.server.accepted.has(w.mark) && !rejected.some((r) => r.edited && r.edited.mark === w.mark) && !this.aborts) fail(`lost write ${id} mark ${w.mark}`);
    }
    for (const [mark, n] of S.accepted) if (n > 1 && !this.repeat.has(mark)) fail(`write ${mark} was saved ${n} times`);
    for (let i = 0; i < 3; i++) { this.now += 4 * 864e5; quiet(() => app.query.tick()); await this.calm(); }
    if (app.scopes) {
      const kept = app.scopes.kept;
      for (const s of SCOPES) {
        const stored = this.stored("keep").has(s), shown = kept[s];
        if (shown !== undefined && shown !== "fresh") fail(`scope ${s} is ${shown} at the end`);
        if (stored !== (shown !== undefined)) { if (this.aborts) continue; fail(`scope ${s}: stored ${stored}, shown ${shown}`); }
        if (!this.aborts && !this.crashes && this.kept.has(s) !== (shown !== undefined) && !S.lost.has(s)) fail(`scope ${s}: asked ${this.kept.has(s)}, shown ${shown}`);
        if (!stored && !this.aborts && this.stored("in:" + s).size) fail(`entries of ${s} without the scope`);
      }
      // A right that was lost, and a scope that was dropped for it.
      for (const [x, known] of this.dropped) if (S.lost.has(x) && !this.aborts) for (const [id, v] of this.stored("row")) if (!SCOPES.some((o) => this.stored("in:" + o).has(id)) && known.has(id) && S.rows.get(id)?.place === x) fail(`dropped row ${id} is in storage`);
    }
    for (const [k, v] of this.disk.data) for (let e = 0; e < S.era; e++) if (k.includes("~" + e) || v.includes("~" + e)) fail("storage has something of before the clear: " + k.replace("\0", "/"));
    // The queue still answers.
    if (app.scopes) { quiet(() => app.scopes.keep("probe")); await this.calm(false); if (app.scopes.kept.probe === undefined) fail("the queue is stopped"); quiet(() => app.scopes.drop("probe")); await this.calm(false); if (app.scopes.kept.probe !== undefined) fail("the queue is stopped"); }
  }
  // A restart with no network: a complete scope answers queries that nobody asked.
  async offlineCheck(restart) {
    const S = this.server;
    this.online = false;
    if (restart) { this.kill(restart === 2 ? 1000 : 0); await turn(); WORKER ? this.openPages() : this.start(); } else { this.app.kv.abort = 0; this.setOnline(false); }
    await this.calm(false);
    const app = this.app; if (app.clearing) return;
    for (let i = 0; i < QUERIES.length; i++) this.open(i);
    await this.calm(false);
    if (flags.has("--views")) for (const v of app.views.values()) this.say("      view " + canon(v.q) + " " + v.claim + " " + v.rows.map((r) => r.id + "@" + r.version + " seen " + r.seen).join());
    const pending = new Set([...this.stored("outbox").values()].map((v) => { const { op } = JSON.parse(v); return op.op === "remove" ? op.id : op.value.id; }));
    for (const [id, w] of this.writes) if (w.remove || !S.accepted.has(w.mark)) pending.add(id);
    for (const v of app.views.values()) {
      const x = scopeOf(v.q); if (!x || S.lost.has(x)) continue;
      const keep = this.stored("keep").get(x); const stamp = keep && JSON.parse(keep).stamp;
      if (!stamp) continue;
      const [era, s] = stamp.split(":").map(Number); if (era !== S.era) continue;
      if (restart && v.claim !== "local") fail(`offline: ${canon(v.q)} claims ${v.claim}`);
      if (v.claim !== "local" && v.claim !== "fresh") continue;
      const touched = S.touched(x, s), state = S.at(s);
      for (const id of S.members(x, state)) if (!touched.has(id) && !pending.has(id) && matches(v.q, S.rows.get(id)) && !v.rows.some((r) => same(r, S.rows.get(id)))) { if (this.m9) continue; fail(`offline${restart ? " restart" : ""}: ${canon(v.q)} misses ${id}, has ${canon(v.rows.filter((r) => r.id === id))}`); }
      for (const r of v.rows) if (restart && !touched.has(r.id) && !pending.has(r.id) && !S.in(x, r.id, state)) fail(`offline${restart ? " restart" : ""}: ${canon(v.q)} shows ${r.id}, which is not in it`);
    }
    for (const [id, w] of this.writes) if (w.durable && !w.remove && this.writers.get(id) !== "both" && !this.server.accepted.has(w.mark)) {
      const inBox = [...this.stored("outbox").values()].some((v) => JSON.parse(v).op.value?.mark === w.mark);
      const inRej = [...this.stored("rejection").values()].some((v) => JSON.parse(v).rejection.edited?.mark === w.mark);
      if (!inBox && !inRej) fail(`lost write ${id} in storage`);
    }
  }
}

// ---------------------------------------------------------------- runs
const WEIGHTS = { look: 8, boom: flags.has("--boom") ? 4 : 0, shut: 2, net: 34, kv: 8, drain: 8, open: 7, close: 3, create: 4, edit: 8, "edit old": 1, remove: 3, keep: 4, release: 1, drop: 1, clear: 0.5, retry: 1, discard: 0.5, offline: 1.5, online: 3, tick: 6, long: 0.5, crash: 1, abort: 0.5, flaky: 1, whole: 0.5, "bob edits": 6, "bob creates": 2, "bob deletes": 2, guest: 1, lose: 0.5, regain: 0.5 };
const rng = (seed) => { let x = (seed * 2654435761) >>> 0 || 1; return () => { x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0; return x / 2 ** 32; }; };
export const generate = (seed, n) => {
  const r = rng(seed); for (let i = 0; i < 5; i++) r();
  const opts = { live: r() < 0.5, tidy: r() < 0.5, fast: r() < 0.3, noAbort: r() < 0.5, calmWorld: r() < 0.5, end: r() < 0.5 ? 0 : 1 + Math.floor(r() * 3), wire: r() < 0.5 };
  // With several connections, an old word of one can stay over a newer word of another (see M9).
  if (!opts.wire && !flags.has("--wild")) opts.live = false;
  const weights = { ...WEIGHTS }; if (opts.noAbort) { weights.abort = 0; }
  if (flags.has("--print")) { weights.clear = 0; weights.drop = 0; } if (opts.calmWorld) { weights.clear = 0; weights.drop = 0; weights.crash = 0; weights.lose = 0; weights.release = 0.3; weights.long = 0; }
  // Few rows and many writes: more sequences about one row.
  if (flags.has("--small")) Object.assign(weights, { create: 2, edit: 12, remove: 5, flaky: 2, keep: 5, "bob edits": 8, "bob deletes": 2, "bob creates": 1, net: 40, release: 1 });
  const total = Object.values(weights).reduce((a, b) => a + b, 0);
  const events = [["keep", 0, 0, 0], ["open", Math.floor(r() * 9), 0, 0], ["look", Math.floor(r() * 60), Math.floor(r() * 60), 0]];
  for (let i = 0; i < n; i++) { let x = r() * total, t; for (const [k, w] of Object.entries(weights)) { t = k; if ((x -= w) < 0) break; } events.push([t, Math.floor(r() * 60), Math.floor(r() * 60), Math.floor(r() * 60)]); }
  return { opts, events };
};
export const run = async ({ opts, events }, trace = false) => {
  const w = new World({ ...opts, trace, noScopes: flags.has("--no-scopes") });
  let current = "start", unhandled = null;
  const onError = (e) => { if (e instanceof Boom) return w.say("unhandled: boom" + e.stack.split("\n").filter((l) => /TiliaQuery/.test(l)).map((l) => l.trim().split(" ")[1]).join(" < ")); unhandled ??= e; };
  process.on("unhandledRejection", onError); process.on("uncaughtException", onError);
  try {
    if (WORKER) { w.name = "w" + ++worlds; w.mail = mailbox = []; w.allViews = new Map(); w.who = 0; w.cl = false; w.openPages(); await w.calm(false); } else w.start();
    await turn();
    for (const e of events) { current = e.join(); try { await w.event(e); } catch (x) { if (!(x instanceof Boom)) throw x; w.say("an error: boom at " + current + x.stack.split("\n").filter((l) => /TiliaQuery/.test(l)).map((l) => l.trim().split(" ")[1]).join(" < ")); await turn(); } if (unhandled) throw unhandled; }
    current = "end";
    if (opts.end === 1) await w.offlineCheck(1); if (opts.end === 2) await w.offlineCheck(2); if (opts.end === 3) await w.offlineCheck(0);
    current = "settle";
    if (opts.end) w.online = false;
    await w.settle();
    if (unhandled) throw unhandled;
    return { ok: true, w };
  } catch (e) { return { ok: false, message: e instanceof Failure ? e.message : "THROWN " + (e?.stack ?? e), at: current, w }; }
  finally { try { w.kill(0); } catch {} await turn(); process.off("unhandledRejection", onError); process.off("uncaughtException", onError); }
};
const kind = (m) => m.replace(/[a-z]\d+~\d+/g, "#").replace(/\d+/g, "N").replace(/\{.*?\}/g, "{}").slice(0, 60);
export const reduce = async (test, want) => {
  let { events, opts } = test;
  for (let size = Math.ceil(events.length / 2); size >= 1; size = size === 1 ? 0 : Math.ceil(size / 2)) {
    for (let again = true; again; ) { again = false;
      for (let i = 0; i < events.length; i += 0) { const cut = [...events.slice(0, i), ...events.slice(i + size)]; const r = await run({ opts, events: cut }); if (!r.ok && kind(r.message) === want) { events = cut; again = size === 1; } else i += size; } }
  }
  return { opts, events };
};
process.stderr.write = () => true; console.error = () => {};
const seeds = Number(args[0] ?? 500), first = Number(args[1] ?? 1), length = Number(args[3] ?? 80);
if (flags.has("--one")) { const r = await run(generate(first, length), true); console.log(r.ok ? "ok" : r.message, r.at ?? ""); process.exit(0); }
const found = new Map(); let bad = 0;
for (let s = first; s < first + seeds; s++) {
  if (flags.has("--print")) console.log("SEED " + s);
  const test = generate(s, length), r = await run(test);
  if (!r.ok) { bad++; const k = kind(r.message); if (!found.has(k)) found.set(k, []); found.get(k).push({ s, message: r.message, n: test }); }
}
console.log(`${seeds} seeds from ${first}, ${length} events each: ${bad} failed`);
for (const [k, xs] of [...found].sort((a, b) => b[1].length - a[1].length)) {
  console.log(`\n== ${xs.length} × ${k}   seeds ${xs.slice(0, 6).map((x) => x.s)}`);
  if (flags.has("--reduce")) {
    let best = null; for (const x of xs.slice(0, 3)) { const small = await reduce(x.n, k); if (!best || small.events.length < best.events.length) best = small; }
    console.log("  opts", JSON.stringify(best.opts)); const r = await run(best, true); console.log("  =>", r.message);
  }
}
process.exit(0);
