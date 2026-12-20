'use strict';
/**
 * redis.js — nolbir için Redis katmanı (tek dosya, tek nokta) — neo4j.js / mongo.js'in karşılığı
 *
 * İLKE (keys.json "rules")
 *  - Postgres tek doğruluk kaynağıdır. Redis yalnızca gösterim / hızlı okuma içindir; askıya alma, lisans tekilliği,
 *    para hareketi, kill-switch gibi kararlar ASLA Redis'ten verilmez.
 *  - Her anahtarın TTL'i vardır; TTL'siz anahtar yasak (registry yüklenirken doğrulanır, tüm yazmalar EX ile yapılır).
 *  - Referans/önbellek anahtarlarında sync worker DEĞER YAZMAZ, anahtarı SİLER (UNLINK); değeri okuyucu
 *    (cache.get + loader) Mongo/Postgres'ten yeniden kurar.
 *  - Tek istisna oturumlar: auth_sessions yalnızca Redis'e yönlenir (sess:{sid}, user:sessions:{userId}).
 *    Worker bunları yazar/siler; middleware her istekte tokenJti + isActive=true değerini session.validate ile doğrular.
 *  - Kimlik/parola alanları (password_hash, digital_pin) Redis'e asla yazılmaz: oturum alanları beyaz listeyle yazılır,
 *    diğer tablolarda hiç değer yazılmaz (yalnızca DEL).
 *  - Postgres'te fn_emit_sync_event() trigger'ı değişiklikleri sync_outbox'a yazar (hedef 3 = REDIS). Worker outbox'ı sırayla
 *    okur; imleç (cursor) Redis'te `sync:state:pg_outbox` hash'inde (TTL'li, her turda yenilenir) tutulur. sync_outbox'ın
 *    status/attempt alanlarına dokunulmaz (Mongo/Neo4j tüketicileriyle çakışmaz).
 *  - Silmeler idempotenttir; oturum yazması Lua + syncSeq (= sync_outbox.id) ile bayat olaya karşı korunur.
 *
 * KULLANIM
 *   const redisPlugin = require('./redis');
 *   await app.register(redisPlugin, { pgPool: pool, redis: app.redis, loaders: { 'ref:currencies': async () => ... } });
 *   const cur = await app.cache.get('ref:currencies');                    // read-through
 *   const ok  = await app.cache.session.validate(sid, tokenJti);           // middleware
 *
 * Gerekli paketler: ioredis (@fastify/redis zaten getirir), pg
 */

const fs = require('fs');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  OP_INSERT: 0,
  OP_UPDATE: 1,
  OP_DELETE: 2,
  TARGET_REDIS: 3,          // sync_routing_rules: ARRAY[0,3] = MONGODB, REDIS
});

const IDENT = /^[a-z_][a-z0-9_]*$/i;
const DEFAULT_KEYS_PATH = 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/redis/keys.json';
const CURSOR_TTL_S = 90 * 24 * 3600;

// Kodun kullandığı anahtar kalıpları (keys.json ile birebir; başlangıçta doğrulanır)
const P = Object.freeze({
  currencies: 'ref:currencies',
  tax: 'ref:tax:{countryCode}',
  user: 'cache:user:{userId}',
  sess: 'sess:{sid}',
  userSessions: 'user:sessions:{userId}',
  institution: 'cache:institution:{institutionId}',
  licenses: 'cache:licenses:{institutionId}',
  jurisdiction: 'ref:jurisdiction:{countryCode}',
  verifReq: 'ref:verification:requirements',
  verification: 'cache:verification:{userId}',
  privileges: 'cache:privileges:{institutionId}',
  commissions: 'ref:commissions',
  flags: 'ref:feature_flags',
  fx: 'ref:fx:{baseCurrency}:{targetCurrency}',
  commissionRules: 'ref:commission_rules',
  repUser: 'cache:reputation:user:{userId}',
  repWorker: 'cache:reputation:worker:{userId}',
  repInst: 'cache:reputation:institution:{institutionId}',
  categoryRules: 'ref:category_rules:{categoryCode}',
  betting: 'cache:betting:market:{listingId}',
  contracts: 'ref:contracts:{contractType}',
  contentAccess: 'cache:content_access:{userId}:{listingId}',
  saasUser: 'cache:saas:sub:user:{userId}',
  saasInst: 'cache:saas:sub:institution:{institutionId}',
  saasSeats: 'cache:saas:seats:{userId}',
  socialPost: 'cache:social:post:{postId}',
  socialStoryUser: 'cache:social:story:user:{userId}',
  socialProfilePhoto: 'cache:social:profile_photo:{userId}',
  socialSecondHand: 'cache:social:second_hand:{listingId}',
});

// Oturum yazma (atomik): HSET + TTL(=expiresAt) + ZADD + zset TTL'ini uzatma. Bayat seq ise yazmaz.
// KEYS: [sess, userSessions]  ARGV: [seq, nowMs, expMs, issuedMs, sid, lastSeenAt, field, value, ...]
const LUA_SESS_UPSERT = `
local cur = redis.call('HGET', KEYS[1], 'syncSeq')
if cur and tonumber(cur) >= tonumber(ARGV[1]) then return 0 end
local nowMs = tonumber(ARGV[2]); local expMs = tonumber(ARGV[3])
if expMs <= nowMs then return -1 end
local fv = {}
for i = 7, #ARGV do fv[#fv + 1] = ARGV[i] end
fv[#fv + 1] = 'syncSeq'; fv[#fv + 1] = ARGV[1]
redis.call('HSET', KEYS[1], unpack(fv))
redis.call('HSETNX', KEYS[1], 'lastSeenAt', ARGV[6])
redis.call('PEXPIREAT', KEYS[1], expMs)
redis.call('ZADD', KEYS[2], ARGV[4], ARGV[5])
local want = expMs - nowMs
if redis.call('PTTL', KEYS[2]) < want then redis.call('PEXPIRE', KEYS[2], want) end
return 1`;

// lastSeenAt güncellemesi (olay üretmez): yalnızca oturum varsa
const LUA_SESS_TOUCH = `
if redis.call('EXISTS', KEYS[1]) == 1 then redis.call('HSET', KEYS[1], 'lastSeenAt', ARGV[1]) return 1 end
return 0`;

/* ───────────────────────── Yardımcılar ───────────────────────── */

const iso = (v) => {
  if (v === null || v === undefined || v === '') return null;
  const d = v instanceof Date ? v : new Date(v);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
};
const jitter = (s) => Math.max(1, Math.round(s * (0.9 + Math.random() * 0.2)));   // aynı anda toplu süre dolumunu önler

function parseTtl(t) {
  const m = /^(\d+)\s*(s|m|h|d)$/i.exec(String(t || '').trim());
  if (!m) return null;
  return Number(m[1]) * { s: 1, m: 60, h: 3600, d: 86400 }[m[2].toLowerCase()];
}

/* ───────────────────────── Registry (keys.json) ───────────────────────── */

function compileKeys(raw) {
  const list = Array.isArray(raw) ? raw : raw.keys;
  if (!Array.isArray(list)) throw new Error('keys.json: "keys" dizisi bulunamadı');
  const byPattern = new Map();
  for (const k of list) {
    const params = [...k.pattern.matchAll(/\{(\w+)\}/g)].map((m) => m[1]);
    const ttlSeconds = parseTtl(k.ttl);
    // zset oturum TTL'ini izler (kendi sabit TTL'i yoktur); diğer her anahtar için TTL zorunlu
    if (ttlSeconds === null && k.type !== 'zset') throw new Error(`keys.json: TTL'siz anahtar yasak: ${k.pattern}`);
    const cut = k.pattern.indexOf('{');
    byPattern.set(k.pattern, {
      pattern: k.pattern,
      type: k.type,
      ttlSeconds,
      params,
      prefix: cut === -1 ? k.pattern : k.pattern.slice(0, cut),
      hasParams: params.length > 0,
      // fields metin ise "<alan> -> JSON {...}" (değerler JSON), dizi ise düz skaler alanlar
      valueMode: typeof k.fields === 'string' ? 'json' : 'scalar',
      source: k.source,
    });
  }
  const missing = Object.values(P).filter((p) => !byPattern.has(p));
  if (missing.length > 0) throw new Error(`keys.json'da eksik anahtar kalıpları: ${missing.join(', ')}`);
  return byPattern;
}

function loadKeys(file) {
  return compileKeys(JSON.parse(fs.readFileSync(file, 'utf8')));
}

// {param} değerlerini doldurur; glob/boşluk karakterlerini reddeder (anahtar enjeksiyonuna karşı)
function fill(def, params = {}) {
  return def.pattern.replace(/\{(\w+)\}/g, (_, name) => {
    const v = params[name];
    if (v === null || v === undefined || v === '') throw new Error(`${def.pattern}: "${name}" parametresi eksik`);
    const s = String(v);
    if (/[\s*?[\]\\]/.test(s)) throw new Error(`${def.pattern}: "${name}" geçersiz karakter içeriyor`);
    return s;
  });
}

/* ───────────────────────── Ana fabrika ───────────────────────── */

function createCache(options = {}) {
  const cfg = {
    keysPath: options.keysPath || process.env.REDIS_KEYS_PATH || DEFAULT_KEYS_PATH,
    pgSchema: options.pgSchema || 'nolbir_flutter',
    syncName: options.syncName || 'pg_outbox',
    batchSize: options.batchSize || 200,
    pollMs: options.pollMs || 1000,
    // Outbox satırı bu kadar ms'den gençse işlenmez (geç commit olan düşük id'li satırları kaçırmamak için)
    lagMs: options.lagMs ?? 1500,
    lockKey: options.lockKey || 7_410_003,    // pg advisory lock: tek aktif worker (neo4j/mongo'dan farklı anahtar)
    listenChannel: 'sync_outbox_channel',
  };
  if (!IDENT.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const redis = options.redis || null;
  if (!redis || typeof redis.defineCommand !== 'function') throw new Error('redis: ioredis istemcisi gerekli (options.redis)');
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;

  const keys = options.registry ? compileKeys(options.registry) : loadKeys(cfg.keysPath);
  const loaders = options.loaders || {};
  const stateKey = `sync:state:${cfg.syncName}`;

  const defOf = (pattern) => {
    const d = keys.get(pattern);
    if (!d) throw new Error(`Bilinmeyen anahtar kalıbı: ${pattern}`);
    return d;
  };
  const K = (pattern, params) => fill(defOf(pattern), params);

  if (!redis.nolbirSessUpsert) redis.defineCommand('nolbirSessUpsert', { numberOfKeys: 2, lua: LUA_SESS_UPSERT });
  if (!redis.nolbirSessTouch) redis.defineCommand('nolbirSessTouch', { numberOfKeys: 1, lua: LUA_SESS_TOUCH });

  /* ───────────── OKUMA / ÖNBELLEK API (read-through, single-flight) ───────────── */

  const inflight = new Map();

  async function readKey(def, key) {
    if (def.type === 'string(json)') {
      const s = await redis.get(key);
      if (s === null) return undefined;
      try { return JSON.parse(s); } catch (_) { await redis.unlink(key); return undefined; }   // bozuk değer → at
    }
    if (def.type === 'hash') {
      const h = await redis.hgetall(key);
      if (!h || Object.keys(h).length === 0) return undefined;
      if (def.valueMode === 'scalar') return h;
      const out = {};
      for (const [f, v] of Object.entries(h)) { try { out[f] = JSON.parse(v); } catch (_) { out[f] = v; } }
      return out;
    }
    throw new Error(`${def.pattern}: bu tip cache.get ile okunmaz (oturumlar için cache.session.*)`);
  }

  async function writeKey(def, key, value) {
    const ttl = jitter(def.ttlSeconds);
    if (def.type === 'string(json)') {
      await redis.set(key, JSON.stringify(value), 'EX', ttl);
      return;
    }
    const flat = {};
    for (const [f, v] of Object.entries(value)) {
      if (v === null || v === undefined) continue;                               // hash'te NULL tutulmaz
      if (def.valueMode === 'json') flat[f] = JSON.stringify(v);
      else flat[f] = v instanceof Date ? v.toISOString() : (typeof v === 'object' ? JSON.stringify(v) : String(v));
    }
    if (Object.keys(flat).length === 0) return;                                  // boş hash Redis'te var olamaz
    await redis.multi().unlink(key).hset(key, flat).expire(key, ttl).exec();     // eski alanlar kalmasın
  }

  /**
   * Read-through: önce Redis; yoksa loader (Mongo/Postgres'ten kurar) ve TTL ile yazar.
   * loader verilmezse options.loaders[pattern] kullanılır. loader null/undefined dönerse önbelleğe yazılmaz.
   * Not: değer yalnızca gösterim içindir; karar gerektiren yerlerde Postgres'e gidin.
   */
  async function get(pattern, params = {}, loader) {
    const def = defOf(pattern);
    const key = fill(def, params);
    const hit = await readKey(def, key);
    if (hit !== undefined) return hit;
    const load = loader || loaders[pattern];
    if (!load) return null;
    if (inflight.has(key)) return inflight.get(key);
    const pr = (async () => {
      const v = await load(params);
      if (v === null || v === undefined) return null;
      await writeKey(def, key, v);
      return v;
    })().finally(() => inflight.delete(key));
    inflight.set(key, pr);
    return pr;
  }

  // Elle geçersiz kılma (sync worker dışında, örn. aynı istekte yazıp hemen okuyan kod için)
  const del = (pattern, params) => redis.unlink(K(pattern, params));

  /* ───────────── OTURUM API (auth_sessions yalnızca Redis) ───────────── */

  // Postgres satırı (snake_case payload veya pg satırı) / camelCase nesne → oturum alanları (beyaz liste)
  function toSession(r) {
    const pick = (a, b) => (r[a] !== undefined ? r[a] : r[b]);
    return {
      sid: String(pick('id', 'sid')),
      userId: pick('user_id', 'userId'),
      tokenJti: pick('token_jti', 'tokenJti'),
      deviceInfo: pick('device_info', 'deviceInfo'),
      ipAddress: pick('ip_address', 'ipAddress'),
      issuedAt: iso(pick('issued_at', 'issuedAt')),
      expiresAt: iso(pick('expires_at', 'expiresAt')),
      lastSeenAt: iso(pick('last_seen_at', 'lastSeenAt')),
      isActive: pick('is_active', 'isActive') !== false,
    };
  }

  // Lua çağrısı için argümanlar; geçersiz/süresi dolmuş oturumda null döner
  function sessArgs(s, seq) {
    if (!s.expiresAt || !s.tokenJti || s.userId == null) return null;
    const nowMs = Date.now();
    const issuedMs = s.issuedAt ? new Date(s.issuedAt).getTime() : nowMs;
    const fv = ['userId', String(s.userId), 'tokenJti', String(s.tokenJti), 'issuedAt', s.issuedAt || new Date(issuedMs).toISOString(),
      'expiresAt', s.expiresAt, 'isActive', s.isActive ? 'true' : 'false'];
    if (s.deviceInfo != null) fv.push('deviceInfo', String(s.deviceInfo));
    if (s.ipAddress != null) fv.push('ipAddress', String(s.ipAddress));
    return [
      K(P.sess, { sid: s.sid }), K(P.userSessions, { userId: s.userId }),
      String(seq), nowMs, new Date(s.expiresAt).getTime(), issuedMs, s.sid, s.lastSeenAt || new Date(nowMs).toISOString(), ...fv,
    ];
  }

  const session = {
    // Girişten hemen sonra çağrılır (worker gecikmesi ~lagMs olduğundan middleware beklememeli). Idempotent: event sonradan aynısını yazar.
    async put(row) {
      const s = toSession(row);
      if (!s.isActive) return 0;
      const a = sessArgs(s, 0);
      return a ? redis.nolbirSessUpsert(...a) : 0;
    },

    // Middleware: JWT tek başına yeterli değildir. Geçerliyse { userId, expiresAt }, değilse null.
    async validate(sid, tokenJti) {
      const [jti, active, userId, expiresAt] = await redis.hmget(K(P.sess, { sid }), 'tokenJti', 'isActive', 'userId', 'expiresAt');
      if (!jti || jti !== String(tokenJti) || active !== 'true') return null;
      return { userId: Number(userId), expiresAt };
    },

    touch: (sid) => redis.nolbirSessTouch(K(P.sess, { sid }), new Date().toISOString()),

    // İptalde anında DEL + ZREM. userId verilmezse oturumdan okunur.
    async revoke(sid, userId) {
      const sk = K(P.sess, { sid });
      const uid = userId ?? await redis.hget(sk, 'userId');
      const m = redis.multi().unlink(sk);
      if (uid != null) m.zrem(K(P.userSessions, { userId: uid }), String(sid));
      await m.exec();
    },

    // Tüm oturumları kapatır (kullanıcı pasifleşince / toplu çıkış). Kapatılan sid'leri döner (Postgres'i güncellemek için).
    async revokeAllForUser(userId) {
      const zk = K(P.userSessions, { userId });
      const sids = await redis.zrange(zk, 0, -1);
      if (sids.length > 0) {
        const m = redis.multi();
        for (const sid of sids) m.unlink(K(P.sess, { sid }));
        m.unlink(zk);
        await m.exec();
      }
      return sids;
    },

    // Kullanıcının canlı oturumları (yeniden eskiye); süresi dolmuş üyeler ayıklanır
    async listUser(userId) {
      const zk = K(P.userSessions, { userId });
      const flat = await redis.zrevrange(zk, 0, -1, 'WITHSCORES');
      const pairs = [];
      for (let i = 0; i < flat.length; i += 2) pairs.push({ sid: flat[i], issuedAtMs: Number(flat[i + 1]) });
      if (pairs.length === 0) return [];
      const p = redis.pipeline();
      pairs.forEach((x) => p.exists(K(P.sess, { sid: x.sid })));
      const ex = await p.exec();
      const alive = pairs.filter((_, i) => ex[i][1] === 1);
      const dead = pairs.filter((_, i) => ex[i][1] !== 1);
      if (dead.length > 0) await redis.zrem(zk, ...dead.map((x) => x.sid));
      return alive;
    },

    // Cihaz limiti: en eski oturumları kapatır, kapatılan sid'leri döner (çağıran Postgres'te de iptal eder)
    async enforceDeviceLimit(userId, max) {
      const live = await session.listUser(userId);
      if (live.length <= max) return [];
      const victims = live.slice(max).map((x) => x.sid);       // listUser yeniden eskiye sıralı
      for (const sid of victims) await session.revoke(sid, userId);
      return victims;
    },
  };

  /* ───────────── SYNC (Postgres outbox → Redis) ───────────── */

  const newBatch = () => {
    const pipe = redis.pipeline();
    return { pipe, n: 0, del(pattern, params) { pipe.unlink(K(pattern, params)); this.n++; } };
  };
  async function flush(b) {
    if (b.n === 0) return;
    const res = await b.pipe.exec();
    for (const [err] of res) if (err) throw err;
  }

  // Kullanıcının tüm oturumlarını kapatma komutlarını kuyruğa alır
  async function queueCloseSessions(b, userId) {
    const zk = K(P.userSessions, { userId });
    const sids = await redis.zrange(zk, 0, -1);
    for (const sid of sids) { b.pipe.unlink(K(P.sess, { sid })); b.n++; }
    b.pipe.unlink(zk); b.n++;
  }

  /* Olay işleyicileri (Postgres satırı → Redis). ev = { op, p (payload), seq }
   * Kural: referans/önbellekte değer yazılmaz, anahtar silinir; oturumlar tek istisnadır. */
  const HANDLERS = {
    supported_currencies: (b) => b.del(P.currencies),
    tax_rates_and_rules: (b, { p }) => b.del(P.tax, { countryCode: p.country_code }),

    async users(b, { op, p }) {
      b.del(P.user, { userId: p.id });
      if (op === ENUM.OP_DELETE || p.is_active === false) await queueCloseSessions(b, p.id);   // pasif kullanıcının tüm oturumları kapanır
    },

    async auth_sessions(b, { op, p, seq }) {
      const s = toSession(p);
      const live = op !== ENUM.OP_DELETE && s.isActive && !p.revoked_at && s.expiresAt && new Date(s.expiresAt) > new Date();
      if (live) {
        const a = sessArgs(s, seq);
        if (a) { b.pipe.nolbirSessUpsert(...a); b.n++; }
        return;
      }
      b.pipe.unlink(K(P.sess, { sid: s.sid })); b.n++;                                          // iptal → anında DEL
      b.pipe.zrem(K(P.userSessions, { userId: s.userId }), s.sid); b.n++;                       // ve zset'ten çıkar
    },

    institutions: (b, { p }) => b.del(P.institution, { institutionId: p.id }),
    institution_licenses: (b, { p }) => b.del(P.licenses, { institutionId: p.institution_id }),
    jurisdiction_rules: (b, { p }) => b.del(P.jurisdiction, { countryCode: p.country_code }),
    verification_requirements: (b) => b.del(P.verifReq),
    user_verification_levels: (b, { p }) => b.del(P.verification, { userId: p.user_id }),
    institution_privilege_grants: (b, { p }) => b.del(P.privileges, { institutionId: p.institution_id }),
    system_commissions: (b) => b.del(P.commissions),
    system_feature_flags: (b) => b.del(P.flags),
    commission_rules: (b) => b.del(P.commissionRules),
    user_domain_reputations: (b, { p }) => b.del(P.repUser, { userId: p.user_id }),
    worker_domain_reputations: (b, { p }) => b.del(P.repWorker, { userId: p.user_id }),
    institution_domain_reputations: (b, { p }) => b.del(P.repInst, { institutionId: p.institution_id }),
    category_country_rules: (b, { p }) => b.del(P.categoryRules, { categoryCode: p.category_code }),
    betting_market_details: (b, { p }) => b.del(P.betting, { listingId: p.listing_id }),
    digital_contracts: (b, { p }) => b.del(P.contracts, { contractType: p.contract_type }),
    content_view_licenses: (b, { p }) => b.del(P.contentAccess, { userId: p.user_id, listingId: p.listing_id }),

    // Kur: yalnızca INSERT olayında ilgili çiftin anahtarı silinir
    currency_exchange_rates(b, { op, p }) {
      if (op === ENUM.OP_INSERT) b.del(P.fx, { baseCurrency: p.base_currency, targetCurrency: p.target_currency });
    },

    async saas_active_subscriptions(b, { p }) {
      if (p.subscriber_user_id != null) b.del(P.saasUser, { userId: p.subscriber_user_id });
      if (p.subscriber_institution_id != null) b.del(P.saasInst, { institutionId: p.subscriber_institution_id });
      // Aktif koltuk sahipleri Postgres'ten bulunur
      if (pg) {
        const r = await pg.query(
          `SELECT user_id FROM ${q('saas_subscription_seats')} WHERE subscription_id = $1 AND revoked_at IS NULL`, [p.id]);
        for (const row of r.rows) b.del(P.saasSeats, { userId: row.user_id });
      }
    },
    saas_subscription_seats: (b, { p }) => b.del(P.saasSeats, { userId: p.user_id }),
    // ============================================================
    // SOSYAL MEDYA (post, story, ikinci el, profil fotoğrafı)
    // ============================================================
    social_posts: (b, { p }) => b.del(P.socialPost, { postId: p.id }),

    // Post medya değişince parent post cache'i patlat
    async social_post_media(b, { p }) {
      b.del(P.socialPost, { postId: p.post_id });
    },

    social_stories: (b, { p }) => b.del(P.socialStoryUser, { userId: p.author_user_id }),

    // Story silinince (INSERT/UPDATE/DELETE) yazarın story cache'ini patlat
    // NOT: sosyal_story_views handler'ı yok — view_count Postgres trigger ile artıyor,
    // view cache'i ayrıca invalidate etmeye gerek yok (story cache zaten 30dk TTL).

    // Profil fotoğrafı değişince kullanıcının profil fotoğrafı cache'i patlat
    media_assets(b, { p }) {
      // category=23 (PROFILE_PHOTO) ise sahibin profil fotoğrafı cache'i silinir
      if (Number(p.category) === 23) {
        b.del(P.socialProfilePhoto, { userId: p.owner_user_id });
      }
      // Diğer kategoriler: post/story cache'lerini etkilemez (media_assets entity_id taşır)
    },

    // Profil fotoğrafı doğrulaması sonuçlanınca kullanıcının cache'i patlar
    user_profile_photo_verifications: (b, { p }) => b.del(P.socialProfilePhoto, { userId: p.user_id }),

    second_hand_listings: (b, { p }) => b.del(P.socialSecondHand, { listingId: p.id }),

    async second_hand_listing_media(b, { p }) {
      b.del(P.socialSecondHand, { listingId: p.listing_id });
    },
  };

  const SYNC_TABLES = Object.keys(HANDLERS);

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

    // İmleç yoksa null (soğuk başlangıç → rebuild)
    async function getCursor() {
      const v = await redis.hget(stateKey, 'lastSeq');
      return v === null ? null : Number(v);
    }
    const setCursor = (seq) => redis.multi()
      .hset(stateKey, { lastSeq: String(seq), updatedAt: new Date().toISOString() })
      .expire(stateKey, CURSOR_TTL_S)       // "TTL'siz anahtar yasak": her turda yenilenir
      .exec();

    async function run(ev, b) {
      const handler = HANDLERS[ev.aggregate_type];
      if (!handler) return;
      await handler(b, { op: Number(ev.operation), p: ev.payload, seq: String(ev.id) });
    }

    async function fetchBatch(cursor) {
      const res = await pg.query(
        `SELECT id, aggregate_type, aggregate_id, operation, payload,
                (EXTRACT(EPOCH FROM (clock_timestamp() - created_at)) * 1000)::bigint AS age_ms
         FROM ${q('sync_outbox')}
         WHERE id > $1::bigint AND $2::smallint = ANY (target_systems) AND aggregate_type = ANY ($3::text[])
         ORDER BY id LIMIT $4`,
        [cursor, ENUM.TARGET_REDIS, SYNC_TABLES, cfg.batchSize]);
      const out = [];
      for (const row of res.rows) {
        if (Number(row.age_ms) < cfg.lagMs) break;   // sırayı bozma: genç satırdan sonrası bekler
        out.push(row);
      }
      return out;
    }

    // Bir turluk işlem; işlenen olay sayısını döner. Komutlar idempotent olduğundan batch tek pipeline'dır;
    // imleç yalnızca başarıyla uygulanan son olaya kadar ilerler. Hata veren olayda durulur (sessizce atlanmaz).
    async function tick() {
      const cursor = await getCursor();
      if (cursor === null) { await rebuild(); return 0; }
      const batch = await fetchBatch(cursor);
      if (batch.length === 0) return 0;
      const b = newBatch();
      let lastOk = null;
      let current = null;
      try {
        for (const ev of batch) { current = ev; await run(ev, b); lastOk = ev.id; }
      } catch (err) {
        log.error?.({ outboxId: current && current.id, table: current && current.aggregate_type, err: err.message }, 'redis olayı uygulanamadı');
        if (lastOk !== null) { await flush(b).catch(() => { }); await setCursor(lastOk).catch(() => { }); }
        throw err;
      }
      await flush(b);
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
        log.info?.('redis sync lideri olundu');
      } catch (e) {
        log.error?.({ err: e.message }, 'redis sync lider bağlantısı kurulamadı');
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
          log.error?.({ err: e.message }, 'redis sync döngüsü hata verdi');
          await sleep(backoff);
          backoff = Math.min(backoff * 2, 30_000);
        }
      }
    }

    async function* scan(match) {
      for await (const batchKeys of redis.scanStream({ match, count: 500 })) yield batchKeys;
    }

    /**
     * Redis'i Postgres'ten baştan kurar (Redis boşaltıldıysa / imleç kaybolduysa; ilk açılışta otomatik çalışır):
     *  1) REPEATABLE READ anlık görüntüsünde aktif oturumları yeniden yazar (seq = o andaki max(outbox.id))
     *  2) tüm referans/önbellek anahtarlarını siler (değerler okuyucu tarafından tembel kurulur)
     *  3) anlık görüntüden eski syncSeq'li (iptal edilmiş) oturumları ve ölü zset üyelerini ayıklar
     *  4) imleci anlık görüntüye çeker
     * syncSeq'siz oturumlar (session.put ile yazılanlar) silinmez; olayı geldiğinde zaten üzerine yazılır.
     */
    async function rebuild() {
      if (!pg) throw new Error('rebuild için pgPool gerekli');
      const c = await pg.connect();
      try {
        await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
        const snap = Number((await c.query(`SELECT COALESCE(max(id), 0)::bigint AS m FROM ${q('sync_outbox')}`)).rows[0].m);
        await c.query(`DECLARE ss_cur NO SCROLL CURSOR FOR
          SELECT s.id, s.user_id, s.token_jti, s.device_info, s.ip_address, s.issued_at, s.expires_at, s.last_seen_at, s.is_active
          FROM ${q('auth_sessions')} s
          WHERE s.is_active AND s.revoked_at IS NULL AND s.expires_at > now()
            AND EXISTS (SELECT 1 FROM ${q('users')} u WHERE u.id = s.user_id AND u.is_active)
          ORDER BY s.id`);
        let sessions = 0;
        for (; ;) {
          const { rows } = await c.query('FETCH 1000 FROM ss_cur');
          if (rows.length === 0) break;
          const pipe = redis.pipeline();
          for (const r of rows) { const a = sessArgs(toSession(r), snap); if (a) pipe.nolbirSessUpsert(...a); }
          for (const [err] of await pipe.exec()) if (err) throw err;
          sessions += rows.length;
        }
        await c.query('CLOSE ss_cur');
        await c.query('COMMIT');

        // 2) referans/önbellek anahtarları (oturum anahtarları hariç)
        let purged = 0;
        for (const def of keys.values()) {
          if (def.pattern === P.sess || def.pattern === P.userSessions) continue;
          const match = def.hasParams ? `${def.prefix}*` : def.prefix;
          for await (const ks of scan(match)) {
            if (ks.length === 0) continue;
            await redis.unlink(...ks);
            purged += ks.length;
          }
        }

        // 3) iptal edilmiş (anlık görüntüden eski) oturumlar + ölü zset üyeleri
        let staleSessions = 0;
        for await (const ks of scan(`${defOf(P.sess).prefix}*`)) {
          if (ks.length === 0) continue;
          const p1 = redis.pipeline();
          ks.forEach((k) => p1.hmget(k, 'syncSeq', 'userId'));
          const rs = await p1.exec();
          const p2 = redis.pipeline();
          ks.forEach((k, i) => {
            const [seq, userId] = rs[i][1] || [];
            if (seq !== null && seq !== undefined && Number(seq) < snap) {
              p2.unlink(k);
              if (userId) p2.zrem(K(P.userSessions, { userId }), k.slice(defOf(P.sess).prefix.length));
              staleSessions++;
            }
          });
          await p2.exec();
        }
        for await (const zks of scan(`${defOf(P.userSessions).prefix}*`)) {
          for (const zk of zks) {
            const members = await redis.zrange(zk, 0, -1);
            if (members.length === 0) continue;
            const pe = redis.pipeline();
            members.forEach((sid) => pe.exists(K(P.sess, { sid })));
            const ex = await pe.exec();
            const dead = members.filter((_, i) => ex[i][1] !== 1);
            if (dead.length > 0) await redis.zrem(zk, ...dead);
          }
        }

        await setCursor(snap);
        return { snapshotSeq: snap, sessions, purged, staleSessions };
      } catch (e) {
        try { await c.query('ROLLBACK'); } catch (_) { /* yoksay */ }
        throw e;
      } finally {
        c.release();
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
      applyEvent: async (ev) => { const b = newBatch(); await run(ev, b); await flush(b); },

      async status() {
        const cursor = await getCursor();
        const r = await pg.query(`SELECT COALESCE(max(id), 0)::bigint AS max_id FROM ${q('sync_outbox')}`);
        const pgMaxId = Number(r.rows[0].max_id);
        return { cursor, pgMaxId, lag: Math.max(0, pgMaxId - (cursor || 0)), isLeader, running };
      },

      // Düşük trafikte çalıştırılması önerilir (tüm önbellek soğur)
      async resync() {
        if (!pg) throw new Error('resync için pgPool gerekli');
        const wasRunning = running;
        if (wasRunning) await this.stop();
        try {
          return await rebuild();
        } finally {
          if (wasRunning) this.start();
        }
      },
    };
  })();

  /* ───────────── Yaşam döngüsü ───────────── */

  async function init() {
    await redis.ping();
  }

  async function health() {
    await redis.ping();
    return pg ? sync.status() : { ok: true };
  }

  async function close() {
    await sync.stop().catch(() => { });         // paylaşılan istemciyi (@fastify/redis) biz kapatmayız
  }

  return { get, del, session, sync, init, health, close, keys, P, ENUM };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function redisCachePlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const redis = opts.redis || fastify.redis || null;
  const cache = createCache({ ...opts, redis, pgPool, logger: fastify.log });
  await cache.init();
  if (pgPool && opts.sync !== false) cache.sync.start();
  fastify.decorate('cache', cache);             // not: fastify.redis zaten @fastify/redis'e ait
  fastify.addHook('onClose', async () => { await cache.close(); });
}
redisCachePlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = redisCachePlugin;
module.exports.createCache = createCache;
module.exports.loadKeys = loadKeys;
module.exports.ENUM = ENUM;
module.exports.P = P;
