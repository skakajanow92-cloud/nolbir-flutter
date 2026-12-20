'use strict';
/**
 * mongo.js — nolbir için MongoDB katmanı (tek dosya, tek nokta) — neo4j.js'in karşılığı
 *
 * İLKE
 *  - Postgres tek doğruluk kaynağıdır. Uygulama Mongo'daki senkron koleksiyonlara ASLA doğrudan yazmaz
 *    (tek istisna: collections.json'daki `extra` alanları → fastify.docs.writeExtra).
 *  - Postgres'te fn_emit_sync_event() trigger'ı değişiklikleri sync_outbox'a yazar (hedef 0 = MONGODB).
 *  - Bu dosyadaki sync worker outbox'ı sırayla okur, collections.json kurallarına göre Mongo'yu günceller.
 *  - Her dokümanda syncSeq (= sync_outbox.id) ve syncedAt tutulur; yazma yalnızca daha yeni seq geldiğinde olur
 *    (tekrar oynatma ve sıra bozulmasına karşı idempotent → transaction / replica set GEREKTİRMEZ).
 *  - Worker'ın ilerleme imleci (cursor) Mongo'da `_sync_state` koleksiyonunda ({_id:'pg_outbox'}) tutulur;
 *    sync_outbox'ın status/attempt alanlarına dokunulmaz (Neo4j/Redis tüketicileriyle çakışmaz).
 *  - Koleksiyon + indeks tanımları, alan eşlemesi, exclude/conditionalExclude/computed kuralları
 *    collections.json'dan gelir (mongo_init.js'in işini de bu dosya üstlenir: ensureSchema).
 *  - Tüm Mongo sorguları bu dosyadadır; uygulamanın geri kalanı yalnızca fastify.docs.* çağırır.
 *
 * KULLANIM
 *   const mongoPlugin = require('./mongo');
 *   await app.register(mongoPlugin, { pgPool: pool, db: app.mongo.db });   // env: MONGODB_PATH, MONGO_SYNC
 *   const profile = await app.docs.read.getUserProfile(12);
 *
 * Gerekli paketler: mongodb (v5+; @fastify/mongodb zaten getirir), pg
 */

const fs = require('fs');
const path = require('path');
const { Long, Decimal128 } = require('mongodb');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  OP_INSERT: 0,
  OP_UPDATE: 1,
  OP_DELETE: 2,
  TARGET_MONGODB: 0,        // sync_routing_rules: ARRAY[0,1] = MONGODB, NEO4J
  RATING_ACTIVE: 1,         // ratings.rating_status: 0 Pending, 1 Active, 2 Hidden  (enum_maps ile eşleşmeli)
});

const STATE_COLLECTION = '_sync_state';
const DEFAULT_REGISTRY = 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/mongodb/collections.json';
const IDENT = /^[a-z_][a-z0-9_]*$/i;

/* ───────────────────────── Dönüştürücüler ───────────────────────── */

const camel = (s) => s.replace(/_([a-z0-9])/g, (_, c) => c.toUpperCase());
const clampInt = (v, min, max, def) => {
  const n = Number.isFinite(Number(v)) ? Math.trunc(Number(v)) : def;
  return Math.min(max, Math.max(min, n));
};

const L = (v) => (v === null || v === undefined ? null
  : (typeof v === 'string' ? Long.fromString(v) : Long.fromNumber(Number(v))));      // bigint → Long
const D128 = (v) => (v === null || v === undefined ? null : Decimal128.fromString(String(v)));  // numeric → Decimal128
const DT = (v) => {                                                                  // ISO → Date
  if (v === null || v === undefined || v === '') return null;
  if (v instanceof Date) return v;
  let s = String(v);
  // Saat dilimsiz "timestamp" değerleri UTC kabul edilir
  if (/^\d{4}-\d\d-\d\dT[\d:.]+$/.test(s)) s += 'Z';
  const d = new Date(s);
  return Number.isNaN(d.getTime()) ? null : d;
};
const NUM = (v) => (v === null || v === undefined ? null : Number(v));              // smallint/integer/float

// Postgres information_schema.data_type → BSON dönüştürücü (collections.json "rules" ile aynı)
// smallint/integer düz JS number olarak yazılır; sürücü bunları int32 saklar.
const CONVERTERS = {
  smallint: NUM, integer: NUM, real: NUM, 'double precision': NUM,
  bigint: L,
  numeric: D128,
  date: DT, 'timestamp with time zone': DT, 'timestamp without time zone': DT,
};
const convert = (pgType, v) => (v === null || v === undefined ? null : (CONVERTERS[pgType] ? CONVERTERS[pgType](v) : v));

// Mongo sonuçlarını düz JS'e çevirir (Long → number, Decimal128 → string, Date → ISO string, ObjectId → string)
function plain(v) {
  if (v === null || v === undefined) return v;
  if (v instanceof Long) return v.toNumber();
  if (v instanceof Decimal128) return v.toString();
  if (v instanceof Date) return v.toISOString();
  if (v._bsontype === 'ObjectId' || v._bsontype === 'ObjectID') return String(v);
  if (Array.isArray(v)) return v.map(plain);
  if (typeof v === 'object') {
    const out = {};
    for (const [k, val] of Object.entries(v)) out[k] = plain(val);
    return out;
  }
  return v;
}

/* ───────────────────────── Registry (collections.json) ───────────────────────── */

// computed alanlar: collections.json'da yalnızca açıklama metni var; hesaplama kodu burada
const COMPUTED = {
  // GeoJSON Point { type:'Point', coordinates:[longitude, latitude] }; lat/lng NULL ise alan hiç yazılmaz
  location(p) {
    if (p.latitude == null || p.longitude == null) return null;
    return { type: 'Point', coordinates: [Number(p.longitude), Number(p.latitude)] };
  },
};

function compileRegistry(raw) {
  const list = Array.isArray(raw) ? raw : raw.collections;      // mongo_init.js ile aynı: dizi veya {collections:[]}
  if (!Array.isArray(list)) throw new Error('collections.json: "collections" dizisi bulunamadı');
  return list.map((c) => {
    if (!IDENT.test(c.table)) throw new Error(`collections.json: geçersiz tablo adı: ${c.table}`);
    const keyMap = c.key || { id: 'id' };                         // pg kolonu → mongo alanı
    return {
      name: c.name,
      table: c.table,
      keyCols: Object.keys(keyMap),
      keyFields: Object.values(keyMap),
      fieldOf: (col) => keyMap[col] || camel(col),
      exclude: c.exclude || [],
      conditionalExclude: c.conditionalExclude || [],
      computed: Object.keys(c.computed || {}),
      extraKeys: new Set(Object.keys(c.extra || {})),
      indexes: c.indexes || [],
    };
  });
}

function loadRegistry(file) {
  const main = JSON.parse(fs.readFileSync(file, 'utf8'));

  // Format 1: eski tek dosya — { collections: [...] }
  if (Array.isArray(main.collections)) {
    return compileRegistry(main);
  }

  // Format 2: parçalı — { parts: ["collections/01_core.json", ...] }
  if (Array.isArray(main.parts)) {
    const dir = path.dirname(file);
    const all = [];
    const seen = new Set();
    for (const part of main.parts) {
      const partPath = path.join(dir, part);
      const partData = JSON.parse(fs.readFileSync(partPath, 'utf8'));
      const partCollections = Array.isArray(partData) ? partData : (partData.collections || []);
      for (const c of partCollections) {
        if (seen.has(c.name)) {
          throw new Error(`collections.json: koleksiyon adı birden fazla parçada: ${c.name}`);
        }
        seen.add(c.name);
        all.push(c);
      }
    }
    return compileRegistry({ collections: all });
  }

  throw new Error('collections.json: "collections" veya "parts" dizisi bulunamadı');
}

// Kullanıcı girdisinden gelebilecek tehlikeli operatörleri reddeder
const BANNED_OPS = new Set(['$where', '$function', '$accumulator', '$expr']);
function safeFilter(f) {
  if (f === null || typeof f !== 'object') return f;
  if (Array.isArray(f)) { f.forEach(safeFilter); return f; }
  for (const [k, v] of Object.entries(f)) {
    if (BANNED_OPS.has(k)) throw new Error(`Yasak sorgu operatörü: ${k}`);
    safeFilter(v);
  }
  return f;
}

/* ───────────────────────── Yazma yardımcıları (yalnızca sync kullanır) ───────────────────────── */

// Eşit/yeni seq geldiyse yazma; syncSeq alanı hiç yoksa da (elle/eski kayıt) yazılabilir
const seqNewer = (seq) => ({ syncSeq: { $not: { $gte: seq } } });

/**
 * Postgres satırı (payload) → { set, unset }.
 *  - snake_case → camelCase, tip dönüşümü information_schema'dan
 *  - NULL değerler yazılmaz, $unset edilir (sparse indeksler ve "alan yok = NULL" kuralı için)
 *  - exclude + conditionalExclude kolonları asla yazılmaz, varsa silinir
 *  - computed alanlar (location) hesaplanır
 *  - `extra` (Mongo'ya özgü) alanlara asla dokunulmaz
 */
function buildChange(def, p, colTypes) {
  const dropped = new Set(def.exclude);
  for (const rule of def.conditionalExclude) {
    if (Object.entries(rule.when).every(([k, v]) => p[k] === v)) rule.exclude.forEach((c) => dropped.add(c));
  }
  const set = {};
  const unset = {};
  for (const [col, val] of Object.entries(p)) {
    const field = def.fieldOf(col);
    if (def.extraKeys.has(field) || dropped.has(col)) continue;
    if (val === null || val === undefined) unset[field] = '';
    else set[field] = convert(colTypes.get(col), val);
  }
  for (const col of dropped) {
    const field = def.fieldOf(col);
    if (!def.extraKeys.has(field)) unset[field] = '';
  }
  for (const name of def.computed) {
    const v = COMPUTED[name] ? COMPUTED[name](p) : null;
    if (v) set[name] = v; else unset[name] = '';
  }
  for (const k of Object.keys(set)) delete unset[k];
  return { set, unset };
}

function keyFilter(def, p, colTypes) {
  const f = {};
  for (const col of def.keyCols) {
    if (p[col] === null || p[col] === undefined) throw new Error(`${def.name}: anahtar kolon eksik: ${col}`);
    f[def.fieldOf(col)] = convert(colTypes.get(col), p[col]);
  }
  return f;
}

// Upsert: yalnızca daha yeni seq ise yazar. Daha yeni doküman varsa upsert insert'e düşer → E11000 → bayat olay, yoksay.
async function upsertDoc(coll, filter, change, seq) {
  const update = { $set: { ...change.set, syncSeq: seq, syncedAt: new Date() } };
  if (Object.keys(change.unset).length > 0) update.$unset = change.unset;
  try {
    await coll.updateOne({ ...filter, ...seqNewer(seq) }, update, { upsert: true });
  } catch (e) {
    if (e && e.code === 11000) {
      const newer = await coll.findOne({ ...filter, syncSeq: { $gte: seq } }, { projection: { _id: 1 } });
      if (newer) return;                       // gerçekten bayat; başka bir unique indeks çakışmasıysa aşağıda fırlar
    }
    throw e;
  }
}

const deleteDoc = (coll, filter, seq) => coll.deleteOne({ ...filter, ...seqNewer(seq) });

/* ───────────────────────── Ana fabrika ───────────────────────── */

function createDocStore(options = {}) {
  const cfg = {
    registryPath: options.registryPath || process.env.MONGODB_PATH || DEFAULT_REGISTRY,
    uri: options.uri || process.env.MONGO_URI || '',
    dbName: options.dbName || undefined,
    pgSchema: options.pgSchema || 'nolbir_flutter',
    syncName: options.syncName || 'pg_outbox',
    batchSize: options.batchSize || 200,
    pollMs: options.pollMs || 1000,
    // Outbox satırı bu kadar ms'den geçse işlenmez (geç commit olan düşük id'li satırları kaçırmamak için)
    lagMs: options.lagMs ?? 1500,
    lockKey: options.lockKey || 7_410_002,    // pg advisory lock: tek aktif worker (neo4j'den farklı anahtar)
    listenChannel: 'sync_outbox_channel',
  };
  if (!IDENT.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;

  const defs = options.registry ? compileRegistry(options.registry) : loadRegistry(cfg.registryPath);
  const defByName = new Map(defs.map((d) => [d.name, d]));
  const defsByTable = new Map();
  for (const d of defs) defsByTable.set(d.table, [...(defsByTable.get(d.table) || []), d]);

  // Bağlantı: varsayılan olarak @fastify/mongodb'nin db'si paylaşılır; verilmediyse kendi istemcisini açar
  let ownClient = null;
  let db = options.db || null;
  if (!db) {
    if (!cfg.uri) throw new Error('mongo: options.db veya MONGO_URI gerekli');
    const { MongoClient } = require('mongodb');
    ownClient = new MongoClient(cfg.uri);
    db = ownClient.db(cfg.dbName);
  }
  const state = () => db.collection(STATE_COLLECTION);

  function col(name) {
    if (!defByName.has(name)) throw new Error(`Bilinmeyen koleksiyon: ${name}`);
    return db.collection(name);
  }

  /* ── Postgres kolon tipleri (tip dönüşümü için) ── */
  let typesPromise = null;
  function columnTypes() {
    if (!typesPromise) {
      typesPromise = (async () => {
        if (!pg) throw new Error('tip dönüşümü için pgPool gerekli');
        const r = await pg.query(
          `SELECT table_name, column_name, data_type FROM information_schema.columns
           WHERE table_schema = $1 AND table_name = ANY ($2::text[])`,
          [cfg.pgSchema, [...defsByTable.keys()]]);
        const map = new Map();
        for (const row of r.rows) {
          if (!map.has(row.table_name)) map.set(row.table_name, new Map());
          map.get(row.table_name).set(row.column_name, row.data_type);
        }
        return map;
      })().catch((e) => { typesPromise = null; throw e; });
    }
    return typesPromise;
  }
  const typesOf = async (table) => (await columnTypes()).get(table) || new Map();

  /* ───────────── OKUMA API ───────────── */
  const HIDE = { _id: 0, syncSeq: 0, syncedAt: 0 };
  const projection = (p) => (p ? { ...p, _id: 0 } : HIDE);
  const page = (o = {}) => ({ skip: clampInt(o.skip, 0, 1_000_000, 0), limit: clampInt(o.limit, 1, 500, 50) });

  async function find(name, filter = {}, o = {}) {
    const { skip, limit } = page(o);
    let cur = col(name).find(safeFilter(filter), { projection: projection(o.projection) });
    if (o.sort) cur = cur.sort(o.sort);
    return plain(await cur.skip(skip).limit(limit).toArray());
  }
  async function findOne(name, filter = {}, o = {}) {
    const d = await col(name).findOne(safeFilter(filter), { projection: projection(o.projection) });
    return d ? plain(d) : null;
  }
  // Koleksiyonun anahtar alanlarına göre getirir: getByKey('user_profiles', 12) / getByKey('approval_votes', ...)
  function getByKey(name, ...values) {
    const def = defByName.get(name);
    if (!def) throw new Error(`Bilinmeyen koleksiyon: ${name}`);
    if (values.length !== def.keyFields.length) throw new Error(`${name}: ${def.keyFields.length} anahtar değeri bekleniyor (${def.keyFields.join(', ')})`);
    const filter = {};
    def.keyFields.forEach((f, i) => { filter[f] = values[i]; });
    return findOne(name, filter);
  }

  const read = {
    find,
    findOne,
    getByKey,
    count: (name, filter = {}) => col(name).countDocuments(safeFilter(filter)),

    getUserProfile: (userId) => getByKey('user_profiles', userId),
    getInstitution: (institutionId) => getByKey('institutions', institutionId),
    getListing: (listingId) => getByKey('listings', listingId),

    /**
     * İlan arama. q verilirse text index (başlık ağırlığı 10, açıklama 1) kullanılır ve skora göre sıralanır.
     */
    searchListings(o = {}) {
      const filter = { isActive: true };
      for (const f of ['categoryCode', 'countryCode', 'currency', 'institutionId', 'sellerUserId', 'listingStatus']) {
        if (o[f] !== undefined && o[f] !== null) filter[f] = o[f];
      }
      if (o.minPrice != null || o.maxPrice != null) {
        filter.price = {};
        if (o.minPrice != null) filter.price.$gte = Number(o.minPrice);
        if (o.maxPrice != null) filter.price.$lte = Number(o.maxPrice);
      }
      if (o.q) {
        filter.$text = { $search: String(o.q) };
        return find('listings', filter, {
          ...o,
          projection: { ...HIDE, score: { $meta: 'textScore' } },
          sort: { score: { $meta: 'textScore' } },
        });
      }
      return find('listings', filter, { ...o, sort: { createdAt: -1 } });
    },

    // Bir noktaya yakın şubeler (2dsphere). Yakından uzağa sıralı döner.
    getBranchesNear(lng, lat, o = {}) {
      const filter = {
        isActive: true,
        location: {
          $nearSphere: {
            $geometry: { type: 'Point', coordinates: [Number(lng), Number(lat)] },
            $maxDistance: clampInt(o.maxMeters, 1, 200_000, 5_000),
          },
        },
      };
      if (o.institutionId != null) filter.institutionId = o.institutionId;
      return find('institution_branches', filter, o);
    },

    /**
     * Değerlendirmeler. target = { userId } veya { institutionId }. Anonim değerlendirmelerde
     * değerlendiren kimliği zaten senkronize edilmez (conditionalExclude).
     */
    getRatings(target, o = {}) {
      const filter = { ratingStatus: o.ratingStatus ?? ENUM.RATING_ACTIVE };
      if (target.userId != null) filter.targetUserId = target.userId;
      else if (target.institutionId != null) filter.targetInstitutionId = target.institutionId;
      else throw new Error('getRatings: userId veya institutionId gerekli');
      if (o.categoryCode != null) filter.categoryCode = o.categoryCode;
      return find('ratings', filter, { ...o, sort: { createdAt: -1 } });
    },

    async getRatingSummary(target, o = {}) {
      const match = { ratingStatus: o.ratingStatus ?? ENUM.RATING_ACTIVE };
      if (target.userId != null) match.targetUserId = target.userId;
      else if (target.institutionId != null) match.targetInstitutionId = target.institutionId;
      else throw new Error('getRatingSummary: userId veya institutionId gerekli');
      if (o.categoryCode != null) match.categoryCode = o.categoryCode;
      const r = await col('ratings').aggregate([
        { $match: match },
        { $group: { _id: null, ratingCount: { $sum: 1 }, avgScore: { $avg: '$score' }, avgTrustScore: { $avg: '$trustScore' } } },
        { $project: { _id: 0 } },
      ]).toArray();
      const row = plain(r[0] || { ratingCount: 0, avgScore: null, avgTrustScore: null });
      return { ratingCount: row.ratingCount, avgScore: row.avgScore == null ? null : Number(row.avgScore), avgTrustScore: row.avgTrustScore == null ? null : Number(row.avgTrustScore) };
    },

    // Cüzdanın işlemleri. direction: 'sent' | 'received' | 'any'
    getWalletTransactions(walletId, o = {}) {
      const dir = o.direction || 'any';
      const filter = dir === 'sent' ? { senderWalletId: walletId }
        : dir === 'received' ? { receiverWalletId: walletId }
          : { $or: [{ senderWalletId: walletId }, { receiverWalletId: walletId }] };
      return find('transactions', filter, { ...o, sort: { createdAt: -1 } });
    },

    // Onay + oyları (oy zamanına göre)
    async getApproval(approvalId) {
      const approval = await getByKey('approvals', approvalId);
      if (!approval) return null;
      const votes = await find('approval_votes', { approvalId }, { limit: 500, sort: { votedAt: 1 } });
      return { approval, votes };
    },

    listApprovals(o = {}) {
      const filter = {};
      for (const f of ['approvalStatus', 'approvalType', 'requesterRootId']) if (o[f] != null) filter[f] = o[f];
      return find('approvals', filter, { ...o, sort: { priorityScore: -1, createdAt: -1 } });
    },
  };

  /**
   * Uygulamanın yazmasına izin verilen TEK yol: collections.json'daki `extra` alanları (örn. user_profiles.profile).
   * Doküman sync ile oluşur; burada upsert yoktur. Başka alan verilirse reddedilir.
   */
  async function writeExtra(name, keyValues, fields) {
    const def = defByName.get(name);
    if (!def) throw new Error(`Bilinmeyen koleksiyon: ${name}`);
    const keys = Object.keys(fields || {});
    if (keys.length === 0) return { matched: 0 };
    const bad = keys.filter((k) => !def.extraKeys.has(k));
    if (bad.length > 0) throw new Error(`${name}: extra olmayan alanlar yazılamaz: ${bad.join(', ')}`);
    const filter = {};
    def.keyFields.forEach((f, i) => { filter[f] = Array.isArray(keyValues) ? keyValues[i] : keyValues; });
    const r = await col(name).updateOne(filter, { $set: fields });
    return { matched: r.matchedCount };
  }

  /* ───────────── SYNC (Postgres outbox → Mongo) ───────────── */

  const sync = (() => {
    let running = false;
    let isLeader = false;
    let leaderClient = null;
    let wake = null;
    let loopPromise = null;

    const sleep = (ms) => new Promise((resolve) => {
      const t = setTimeout(done, ms);
      wake = done;
      function done() { clearTimeout(t); wake = null; resolve(); }
    });

    async function getCursor() {
      const d = await state().findOne({ _id: cfg.syncName });
      return d && d.lastSeq != null ? Number(plain(d.lastSeq)) : 0;
    }
    const setCursor = (seq) => state().updateOne(
      { _id: cfg.syncName },
      { $set: { lastSeq: L(seq), updatedAt: new Date() } },
      { upsert: true });

    // Tek olay (idempotent): her koleksiyon tanımı için ayrı uygulanır
    async function applyEvent(ev) {
      const targets = defsByTable.get(ev.aggregate_type);
      if (!targets) return;
      const seq = L(ev.id);
      const op = Number(ev.operation);
      const colTypes = await typesOf(ev.aggregate_type);
      for (const def of targets) {
        const filter = keyFilter(def, ev.payload, colTypes);
        const coll = db.collection(def.name);
        if (op === ENUM.OP_DELETE) await deleteDoc(coll, filter, seq);
        else await upsertDoc(coll, filter, buildChange(def, ev.payload, colTypes), seq);
      }
    }

    async function fetchBatch(cursor) {
      const res = await pg.query(
        `SELECT id, aggregate_type, aggregate_id, operation, payload,
                (EXTRACT(EPOCH FROM (clock_timestamp() - created_at)) * 1000)::bigint AS age_ms
         FROM ${q('sync_outbox')}
         WHERE id > $1::bigint AND $2::smallint = ANY (target_systems) AND aggregate_type = ANY ($3::text[])
         ORDER BY id LIMIT $4`,
        [cursor, ENUM.TARGET_MONGODB, [...defsByTable.keys()], cfg.batchSize]);
      const out = [];
      for (const row of res.rows) {
        if (Number(row.age_ms) < cfg.lagMs) break;   // sırayı bozma: genç satırdan sonrası bekler
        out.push(row);
      }
      return out;
    }

    // Bir turluk işlem; işlenen olay sayısını döner.
    // Mongo'da çok-doküman transaction yok (replica set şart olmasın diye): olaylar tek tek ve idempotent uygulanır,
    // imleç yalnızca başarıyla uygulanan son olaya kadar ilerler. Hata veren olayda durulur (sessizce atlanmaz).
    async function tick() {
      const cursor = await getCursor();
      const batch = await fetchBatch(cursor);
      if (batch.length === 0) return 0;
      let lastOk = null;
      let current = null;
      try {
        for (const ev of batch) { current = ev; await applyEvent(ev); lastOk = ev.id; }
      } catch (err) {
        log.error?.({ outboxId: current && current.id, table: current && current.aggregate_type, err: err.message }, 'mongo olayı uygulanamadı');
        if (lastOk !== null) await setCursor(lastOk).catch(() => { });
        throw err;
      }
      await setCursor(lastOk);
      return batch.length;
    }

    async function connectLeader() {
      if (!pg) return;
      try {
        const c = await pg.connect();
        const got = (await c.query('SELECT pg_try_advisory_lock($1) AS ok', [cfg.lockKey])).rows[0].ok;
        if (!got) { c.release(); return; }               // başka örnek lider
        c.on('notification', () => wake && wake());
        c.on('error', () => dropLeader(c, true));
        c.on('end', () => dropLeader(c, false));
        await c.query(`LISTEN ${cfg.listenChannel}`);
        leaderClient = c;
        isLeader = true;
        log.info?.('mongo sync lideri olundu');
      } catch (e) {
        log.error?.({ err: e.message }, 'mongo sync lider bağlantısı kurulamadı');
      }
    }
    function dropLeader(c, destroy) {
      if (leaderClient !== c) return;
      isLeader = false; leaderClient = null;
      try { c.release(destroy); } catch (_) { /* yoksay */ }
    }

    async function loop() {
      let backoff = 1000;
      while (running) {
        try {
          if (!isLeader) { await connectLeader(); if (!isLeader) { await sleep(5000); continue; } }
          const n = await tick();
          backoff = 1000;
          if (n < cfg.batchSize) await sleep(cfg.pollMs);
        } catch (e) {
          log.error?.({ err: e.message }, 'mongo sync döngüsü hata verdi');
          await sleep(backoff);
          backoff = Math.min(backoff * 2, 30_000);
        }
      }
    }

    return {
      start() {
        if (!pg) throw new Error('sync için pgPool gerekli');
        if (running) return;
        running = true;
        loopPromise = loop();
      },
      async stop() {
        running = false;
        wake && wake();
        await loopPromise;
        if (leaderClient) {
          try { await leaderClient.query('SELECT pg_advisory_unlock($1)', [cfg.lockKey]); } catch (_) { /* yoksay */ }
          dropLeader(leaderClient, false);
        }
      },
      tick,
      applyEvent,

      async status() {
        const cursor = await getCursor();
        const r = await pg.query(`SELECT COALESCE(max(id), 0)::bigint AS max_id FROM ${q('sync_outbox')}`);
        const pgMaxId = Number(r.rows[0].max_id);
        return { cursor, pgMaxId, lag: Math.max(0, pgMaxId - cursor), isLeader, running };
      },

      /**
       * Postgres'ten koleksiyonları baştan kurar/onarır (tek doğruluk kaynağı = Postgres).
       * REPEATABLE READ anlık görüntüsü alınır; seq = o andaki max(outbox.id). Anlık görüntüde olmayan
       * (Mongo'da kalmış) dokümanlar silinir. `extra` alanlara dokunulmaz. Düşük trafikte çalıştırılması önerilir.
       * Hassas kolonlar trigger ile aynı kaynaktan (fn_sync_excluded_columns) + collections.json exclude ile çıkarılır.
       */
      async resync() {
        if (!pg) throw new Error('resync için pgPool gerekli');
        const wasRunning = running;
        if (wasRunning) await this.stop();
        const c = await pg.connect();
        try {
          await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
          const snap = Number((await c.query(`SELECT COALESCE(max(id), 0)::bigint AS m FROM ${q('sync_outbox')}`)).rows[0].m);
          const seq = L(snap);
          const counts = {};
          for (const def of defs) {
            const colTypes = await typesOf(def.table);
            const lit = def.table.replace(/'/g, "''");
            await c.query(`DECLARE rs_cur NO SCROLL CURSOR FOR
              SELECT to_jsonb(t) - "${cfg.pgSchema}".fn_sync_excluded_columns('${lit}') AS p FROM ${q(def.table)} t`);
            counts[def.name] = 0;
            for (; ;) {
              const { rows } = await c.query('FETCH 1000 FROM rs_cur');
              if (rows.length === 0) break;
              for (const row of rows) {
                await upsertDoc(db.collection(def.name), keyFilter(def, row.p, colTypes), buildChange(def, row.p, colTypes), seq);
              }
              counts[def.name] += rows.length;
            }
            await c.query('CLOSE rs_cur');
          }
          await c.query('COMMIT');

          // Temizlik: anlık görüntüden eski kalan dokümanlar Postgres'te artık yok demektir
          const removed = {};
          const unsynced = {};
          for (const def of defs) {
            const coll = db.collection(def.name);
            removed[def.name] = (await coll.deleteMany({ syncSeq: { $lt: seq } })).deletedCount;
            const orphan = await coll.countDocuments({ syncSeq: { $exists: false } });
            if (orphan > 0) unsynced[def.name] = orphan;     // syncSeq'siz dokümanlar silinmez, rapor edilir
          }
          await setCursor(snap);
          return { snapshotSeq: snap, counts, removed, unsynced };
        } catch (e) {
          try { await c.query('ROLLBACK'); } catch (_) { /* yoksay */ }
          throw e;
        } finally {
          c.release();
          if (wasRunning) this.start();
        }
      },
    };
  })();

  /* ───────────── Yaşam döngüsü ───────────── */

  // collections.json → koleksiyonlar + indeksler (mongo_init.js'in yerini alır; idempotent)
  async function ensureSchema() {
    const existing = new Set((await db.listCollections({}, { nameOnly: true }).toArray()).map((c) => c.name));
    for (const def of defs) {
      if (!existing.has(def.name)) {
        try { await db.createCollection(def.name); } catch (e) { if (e.code !== 48) throw e; }   // 48 = zaten var
      }
      const coll = db.collection(def.name);
      let current = [];
      try { current = await coll.indexes(); } catch (_) { /* koleksiyon boş/yeni */ }

      for (const idx of def.indexes) {
        const { key, name, ...rest } = idx;
        const opts = name ? { name, ...rest } : rest;
        const isText = Object.values(key).includes('text');
        try {
          // Aynı anahtar, farklı isimle duran eski indeks → önce düşür (text indekslerde anahtar karşılaştırılamaz)
          if (!isText) {
            const sig = JSON.stringify(Object.entries(key));
            const clash = current.find((i) => i.name !== '_id_' && i.name !== name && JSON.stringify(Object.entries(i.key)) === sig);
            if (clash) { await coll.dropIndex(clash.name); log.warn?.({ collection: def.name, dropped: clash.name }, 'mongo: eski adlı indeks düşürüldü'); }
          }
          await coll.createIndex(key, opts);
        } catch (e) {
          if ((e.code === 85 || e.code === 86) && name) {            // aynı isim, farklı seçenek/spec → yenile
            try {
              await coll.dropIndex(name).catch(() => { });
              await coll.createIndex(key, opts);
              continue;
            } catch (e2) { e = e2; }
          }
          // Örn. unique indekste mevcut mükerrer veri varsa: uyar, devam et
          log.warn?.({ collection: def.name, index: name, err: e.message }, 'mongo indeksi oluşturulamadı');
        }
      }
    }
  }

  async function init() {
    if (ownClient) await ownClient.connect();
    await db.command({ ping: 1 });
    if (options.ensureSchema !== false) await ensureSchema();
    if (pg) await columnTypes().catch((e) => log.warn?.({ err: e.message }, 'mongo: kolon tipleri şimdilik okunamadı, ilk olayda tekrar denenecek'));
  }

  async function health() {
    await db.command({ ping: 1 });
    return pg ? sync.status() : { ok: true };
  }

  async function close() {
    await sync.stop().catch(() => { });
    if (ownClient) await ownClient.close();      // paylaşılan db'yi (@fastify/mongodb) biz kapatmayız
  }

  return { read, writeExtra, sync, init, ensureSchema, health, close, db, defs, ENUM };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function mongoPlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const db = opts.db || (fastify.mongo && fastify.mongo.db) || null;
  const docs = createDocStore({ ...opts, db, pgPool, logger: fastify.log });
  await docs.init();
  if (pgPool && opts.sync !== false) docs.sync.start();
  fastify.decorate('docs', docs);               // not: fastify.mongo zaten @fastify/mongodb'ye ait
  fastify.addHook('onClose', async () => { await docs.close(); });
}
mongoPlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = mongoPlugin;
module.exports.createDocStore = createDocStore;
module.exports.loadRegistry = loadRegistry;
module.exports.ENUM = ENUM;
