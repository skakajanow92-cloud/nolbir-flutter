'use strict';
/**
 * influx.js — nolbir için InfluxDB katmanı (tek dosya, tek nokta) — neo4j.js / mongo.js / redis.js'in karşılığı
 *
 * İLKE (buckets.json "rules")
 *  - Influx yalnızca analitik/gösterge içindir (Grafana). Tutarlar float'tır; kuruşu kuruşuna doğruluk için Postgres defteri esastır.
 *    Uygulama Influx'a ASLA doğrudan yazmaz.
 *  - Postgres'te fn_emit_sync_event() trigger'ı değişiklikleri sync_outbox'a yazar (hedef 2 = INFLUXDB). Bu dosyadaki sync worker
 *    outbox'ı sırayla okur ve buckets.json'daki ölçüm tanımlarına göre line protocol noktalarına çevirip yazar.
 *  - Kategorik etiketler enum_maps.json'daki sayısal kodun string hâlidir (tag değeri her zaman string).
 *  - Tekrar teslim güvenliği: zaman damgası deterministiktir (created_at µs * 1000 + outboxId % 1000 ns); aynı olay tekrar
 *    gelirse aynı noktanın üstüne yazar. Bu yüzden seq koruması / transaction gerekmez.
 *  - Worker'ın ilerleme imleci (cursor) Influx'ta `sync_state` bucket'ında (sync_cursor ölçümü, sabit zaman damgası) tutulur;
 *    sync_outbox'ın status/attempt alanlarına dokunulmaz (Mongo/Neo4j/Redis tüketicileriyle çakışmaz).
 *  - Alan/etiket adları ve alan tipleri (float/int/bool/string) buckets.json'dan gelir; tanımsız etiket/alan yazılamaz ve sorgulanamaz.
 *  - Okuma: tüm Flux sorguları bu dosyadadır. Değerler Flux string literaline çevrilirken kaçışlanır, süreler/fonksiyonlar
 *    beyaz listeyle doğrulanır; uygulamanın geri kalanı yalnızca fastify.tsdb.* çağırır.
 *
 * KULLANIM
 *   const influxPlugin = require('./influx');
 *   await app.register(influxPlugin, { pgPool: pool });   // env: INFLUX_URL, INFLUX_TOKEN, INFLUX_ORG, INFLUX_BUCKETS_PATH
 *   const rows = await app.tsdb.read.fxRates(1, 3, { start: '-7d', every: '1h' });
 *
 * Gerekli paketler: @influxdata/influxdb-client (okuma için; yazma/bucket yönetimi Node 18+ fetch ile), pg
 */

const fs = require('fs');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  OP_INSERT: 0,
  OP_UPDATE: 1,
  OP_DELETE: 2,
  TARGET_INFLUXDB: 2,       // sync_routing_rules: ARRAY[0,2] = MONGODB, INFLUXDB
});

const DEFAULT_BUCKETS_PATH = 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/influxdb/buckets.json';
const STATE_BUCKET = 'sync_state';
const CURSOR_TS = '1000000000';            // sabit zaman damgası (ns): imleç noktası hep aynı noktanın üstüne yazılır
const WRITE_CHUNK = 5000;
const FLUX_FNS = new Set(['mean', 'sum', 'min', 'max', 'last', 'first', 'count', 'median']);

// Kodun kullandığı ölçümler (buckets.json ile birebir; başlangıçta doğrulanır)
const MEAS = Object.freeze({
  ledger: 'ledger_movements',
  sla: 'sla_measurements',
  reserve: 'reserve_reconciliation',
  fx: 'exchange_rates',
  stock: 'stock_movements',
  distStock: 'distributor_stock',
  betting: 'betting_odds',
  iot: 'iot_telemetry',
});

/* ───────────────────────── Registry (buckets.json) ───────────────────────── */

// "float: ...", "int (…)", "bool (…)", "string(json): ..." → tip
const fieldType = (desc) => {
  const m = /^\s*(float|int|bool|string)/i.exec(String(desc || ''));
  return m ? m[1].toLowerCase() : 'float';
};

function compileBuckets(raw) {
  const buckets = new Map();
  for (const b of raw.buckets || []) buckets.set(b.name, { name: b.name, retentionSeconds: Number(b.retentionSeconds) || 0, description: b.description || '' });
  if (!buckets.has(STATE_BUCKET)) buckets.set(STATE_BUCKET, { name: STATE_BUCKET, retentionSeconds: 0, description: 'Sync worker imleci (kod tarafından yönetilir).' });

  const measurements = new Map();
  for (const m of raw.measurements || []) {
    if (!buckets.has(m.bucket)) throw new Error(`buckets.json: "${m.name}" ölçümünün bucket'ı tanımsız: ${m.bucket}`);
    measurements.set(m.name, {
      name: m.name,
      bucket: m.bucket,
      tags: new Set(Object.keys(m.tags || {})),
      fields: new Map(Object.entries(m.fields || {}).map(([k, v]) => [k, fieldType(v)])),
    });
  }
  const missing = Object.values(MEAS).filter((n) => !measurements.has(n));
  if (missing.length > 0) throw new Error(`buckets.json'da eksik ölçümler: ${missing.join(', ')}`);
  return { buckets, measurements };
}

function loadBuckets(file) {
  return compileBuckets(JSON.parse(fs.readFileSync(file, 'utf8')));
}

/* ───────────────────────── Zaman damgası ───────────────────────── */

// ISO / "YYYY-MM-DD" → epoch µs (BigInt). Postgres to_jsonb çıktısındaki µs hassasiyeti korunur. Saat dilimsiz değer UTC kabul edilir.
function isoToMicros(v) {
  if (v instanceof Date) return BigInt(v.getTime()) * 1000n;
  const m = /^(\d{4}-\d\d-\d\d)(?:[T ](\d\d:\d\d:\d\d)(?:\.(\d+))?\s*(Z|[+-]\d\d(?::?\d\d)?)?)?$/.exec(String(v).trim());
  if (!m) throw new Error(`Geçersiz zaman damgası: ${v}`);
  let tz = m[4] || 'Z';
  if (tz !== 'Z') {
    const d = tz.replace(':', '');
    tz = d.length === 3 ? `${d}:00` : `${d.slice(0, 3)}:${d.slice(3)}`;
  }
  const ms = Date.parse(`${m[1]}T${m[2] || '00:00:00'}${tz}`);
  if (Number.isNaN(ms)) throw new Error(`Geçersiz zaman damgası: ${v}`);
  return BigInt(ms / 1000) * 1000000n + BigInt((m[3] || '').padEnd(6, '0').slice(0, 6));
}

/** µs * 1000 (+ outboxId % 1000 ns). Dönüş: ns (BigInt) */
const tsNs = (v, outboxId, withSuffix) => isoToMicros(v) * 1000n + (withSuffix ? BigInt(outboxId ?? 0) % 1000n : 0n);

/* ───────────────────────── Line protocol ───────────────────────── */

const escM = (s) => String(s).replace(/[, ]/g, '\\$&');
const escK = (s) => String(s).replace(/[,= ]/g, '\\$&').replace(/[\r\n]/g, ' ');
const escStr = (s) => `"${String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`;

function encodeField(type, v) {
  if (v === null || v === undefined) return null;
  if (type === 'bool') return v ? 'true' : 'false';
  if (type === 'string') return escStr(typeof v === 'string' ? v : JSON.stringify(v));
  const n = Number(v);
  if (!Number.isFinite(n)) return null;                    // NaN/Inf yazılmaz
  return type === 'int' ? `${Math.trunc(n)}i` : String(n);
}

/**
 * Tek nokta. Etiket/alan adları ve alan tipleri registry'den doğrulanır. NULL etiket/alanlar atlanır;
 * hiç alan kalmazsa null döner (yazılacak nokta yok).
 */
function makeLine(def, tags, fields, ns) {
  const t = [];
  for (const [k, v] of Object.entries(tags)) {
    if (!def.tags.has(k)) throw new Error(`${def.name}: tanımsız etiket: ${k}`);
    if (v === null || v === undefined || v === '') continue;
    t.push([escK(k), escK(v)]);
  }
  t.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));        // Influx etiketleri anahtar sırasıyla önerir
  const f = [];
  for (const [k, v] of Object.entries(fields)) {
    const type = def.fields.get(k);
    if (!type) throw new Error(`${def.name}: tanımsız alan: ${k}`);
    const enc = encodeField(type, v);
    if (enc !== null) f.push(`${escK(k)}=${enc}`);
  }
  if (f.length === 0) return null;
  return `${escM(def.name)}${t.map(([k, v]) => `,${k}=${v}`).join('')} ${f.join(',')} ${ns}`;
}

/* ───────────────────────── Flux yardımcıları (yalnızca bu dosya sorgu üretir) ───────────────────────── */

// Flux string literal: \, " ve ${ kaçışlanır
const lit = (v) => `"${String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\$\{/g, '\\${')}"`;

const DURATION = /^(\d+(ns|us|µs|ms|s|m|h|d|w|mo|y))+$/;
function duration(v, name, allowNegative) {
  const s = String(v).trim();
  const neg = s.startsWith('-');
  if (neg && !allowNegative) throw new Error(`${name}: negatif süre olamaz`);
  if (!DURATION.test(neg ? s.slice(1) : s)) throw new Error(`${name}: geçersiz süre: ${v}`);
  return s;
}

// range başlangıç/bitiş: göreli süre ('-24h'), ISO zaman, Date veya unix saniye
function rangeArg(v, name) {
  if (v instanceof Date) return v.toISOString();
  if (typeof v === 'number' && Number.isFinite(v)) return String(Math.trunc(v));
  const s = String(v).trim();
  if (/^-?\d+(ns|us|µs|ms|s|m|h|d|w|mo|y)+$/.test(s)) return duration(s, name, true);
  if (/^\d{4}-\d\d-\d\d$/.test(s)) return `${s}T00:00:00Z`;
  if (/^\d{4}-\d\d-\d\dT[\d:.]+(Z|[+-]\d\d:\d\d)$/.test(s)) return s;
  throw new Error(`${name}: geçersiz zaman: ${v}`);
}

const clampInt = (v, min, max, def) => {
  const n = Number.isFinite(Number(v)) ? Math.trunc(Number(v)) : def;
  return Math.min(max, Math.max(min, n));
};

/**
 * Ölçüm sorgusu üretir (saf fonksiyon; test/inceleme için dışa açık).
 * o = { start, stop, tags:{k:v|[v]}, fields:[...], groupBy:[tag], every, fn, last, desc, limit, pivot }
 *  - every + fn: aggregateWindow (varsayılan fn: mean). groupBy verilirse seriler o etiketlere göre birleştirilir.
 *  - last: yalnızca son nokta.  pivot (varsayılan true): alanları sütuna çevirir.
 */
function buildQuery(def, o = {}) {
  const parts = [`from(bucket: ${lit(def.bucket)})`];
  parts.push(`|> range(start: ${rangeArg(o.start ?? '-24h', 'start')}${o.stop ? `, stop: ${rangeArg(o.stop, 'stop')}` : ''})`);
  parts.push(`|> filter(fn: (r) => r["_measurement"] == ${lit(def.name)})`);

  if (o.fields && o.fields.length > 0) {
    for (const f of o.fields) if (!def.fields.has(f)) throw new Error(`${def.name}: tanımsız alan: ${f}`);
    parts.push(`|> filter(fn: (r) => ${o.fields.map((f) => `r["_field"] == ${lit(f)}`).join(' or ')})`);
  }

  const tagKeys = [];
  for (const [k, v] of Object.entries(o.tags || {})) {
    if (!def.tags.has(k)) throw new Error(`${def.name}: tanımsız etiket: ${k}`);
    if (v === null || v === undefined) continue;
    const vals = Array.isArray(v) ? v : [v];
    if (vals.length === 0) continue;
    parts.push(`|> filter(fn: (r) => ${vals.map((x) => `r[${lit(k)}] == ${lit(x)}`).join(' or ')})`);
    tagKeys.push(k);
  }

  let groupBy = null;
  if (o.groupBy) {
    for (const g of o.groupBy) if (!def.tags.has(g)) throw new Error(`${def.name}: tanımsız etiket: ${g}`);
    groupBy = o.groupBy;
    parts.push(`|> group(columns: [${['_field', ...groupBy].map(lit).join(', ')}])`);
  }

  if (o.every) {
    const fn = o.fn || 'mean';
    if (!FLUX_FNS.has(fn)) throw new Error(`Geçersiz Flux fonksiyonu: ${fn}`);
    parts.push(`|> aggregateWindow(every: ${duration(o.every, 'every', false)}, fn: ${fn}, createEmpty: false)`);
  } else if (o.last) {
    parts.push('|> last()');
  }

  if (o.pivot !== false) {
    const rowKey = ['_time', ...(groupBy || tagKeys)];
    parts.push(`|> pivot(rowKey: [${rowKey.map(lit).join(', ')}], columnKey: ["_field"], valueColumn: "_value")`);
  }
  parts.push(`|> sort(columns: ["_time"], desc: ${o.desc === false ? 'false' : 'true'})`);
  parts.push(`|> limit(n: ${clampInt(o.limit, 1, 10_000, 1000)})`);
  return parts.join('\n  ');
}

/* ───────────────────────── Ana fabrika ───────────────────────── */

function createTsdb(options = {}) {
  const cfg = {
    registryPath: options.registryPath || process.env.INFLUX_BUCKETS_PATH || DEFAULT_BUCKETS_PATH,
    url: String(options.url || process.env.INFLUX_URL || 'http://localhost:8086').replace(/\/+$/, ''),
    token: options.token || process.env.INFLUX_TOKEN || '',
    org: options.org || process.env.INFLUX_ORG || '',
    pgSchema: options.pgSchema || 'nolbir_flutter',
    syncName: options.syncName || 'pg_outbox',
    batchSize: options.batchSize || 500,
    pollMs: options.pollMs || 1000,
    // Outbox satırı bu kadar ms'den gençse işlenmez (geç commit olan düşük id'li satırları kaçırmamak için)
    lagMs: options.lagMs ?? 1500,
    lockKey: options.lockKey || 7_410_004,    // pg advisory lock: tek aktif worker (diğer katmanlardan farklı anahtar)
    listenChannel: 'sync_outbox_channel',
    // iot_telemetry_staging → sensor_data aktarımı (buckets.json: şimdilik Python worker yapıyor; ikisi aynı anda açılırsa
    // noktalar aynı olduğundan çift kayıt oluşmaz, yine de birini kapalı tutun)
    iotExport: options.iotExport ?? (process.env.INFLUX_IOT_EXPORT === 'true'),
    iotBatch: options.iotBatch || 1000,
  };
  if (!/^[a-z_][a-z0-9_]*$/i.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');
  if (!cfg.org) throw new Error('influx: INFLUX_ORG gerekli');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;
  const doFetch = options.fetch || globalThis.fetch;
  if (typeof doFetch !== 'function') throw new Error('influx: Node 18+ (global fetch) veya options.fetch gerekli');

  const { buckets, measurements } = options.registry ? compileBuckets(options.registry) : loadBuckets(cfg.registryPath);
  const def = (name) => {
    const d = measurements.get(name);
    if (!d) throw new Error(`Bilinmeyen ölçüm: ${name}`);
    return d;
  };

  // Okuma için resmi istemci (fastify.influx); yoksa url/token ile kurulur
  let client = options.client || null;
  const queryApi = () => {
    if (!client) {
      const { InfluxDB } = require('@influxdata/influxdb-client');
      client = new InfluxDB({ url: cfg.url, token: cfg.token });
    }
    return client.getQueryApi(cfg.org);
  };

  /* ── düşük seviye HTTP (yazma + bucket yönetimi) ── */
  async function http(path, init = {}, okStatuses = []) {
    const res = await doFetch(`${cfg.url}${path}`, {
      ...init,
      headers: { Authorization: `Token ${cfg.token}`, ...(init.headers || {}) },
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok && !okStatuses.includes(res.status)) {
      let body = '';
      try { body = await res.text(); } catch (_) { /* yoksay */ }
      throw new Error(`Influx ${init.method || 'GET'} ${path.split('?')[0]} → ${res.status} ${body.slice(0, 300)}`);
    }
    return res;
  }

  // Satırları bucket'a yazar (ns hassasiyet). Başarısızlıkta fırlatır; çağıran imleci ilerletmez, tekrar teslim aynı noktaları üretir.
  async function writeLines(bucket, lines) {
    for (let i = 0; i < lines.length; i += WRITE_CHUNK) {
      const body = lines.slice(i, i + WRITE_CHUNK).join('\n');
      await http(`/api/v2/write?org=${encodeURIComponent(cfg.org)}&bucket=${encodeURIComponent(bucket)}&precision=ns`,
        { method: 'POST', headers: { 'Content-Type': 'text/plain; charset=utf-8' }, body });
    }
  }

  async function runFlux(flux) {
    const rows = await queryApi().collectRows(flux);
    return rows.map((r) => { const { result, table, ...rest } = r; return rest; });   // eslint-disable-line no-unused-vars
  }

  /* ───────────── OKUMA API (Flux) ───────────── */

  const series = (measurement, o = {}) => runFlux(buildQuery(def(measurement), o));
  const lastOf = (measurement, o) => series(measurement, { ...o, last: true, every: undefined, limit: o.limit ?? 1 });

  const read = {
    series,
    query: (measurement, o = {}) => buildQuery(def(measurement), o),     // sorguyu çalıştırmadan metin olarak döner
    /** Escape hatch: serbest Flux. Parametreleri çağıran kaçışlamalıdır; kullanıcı girdisiyle KULLANMAYIN. */
    flux: runFlux,

    // Defter hacmi (kurum bazlı). Varsayılan: günlük toplam, para birimi ve yöne göre
    ledgerVolume: (institutionId, o = {}) => series(MEAS.ledger, {
      start: o.start ?? '-30d', stop: o.stop, every: o.every ?? '1d', fn: o.fn ?? 'sum',
      tags: { institution_id: String(institutionId), account_id: o.accountId, currency: o.currency, side: o.side },
      fields: ['amount'], groupBy: o.groupBy ?? ['currency', 'side'], limit: o.limit,
    }),

    slaMeasurements: (institutionId, o = {}) => series(MEAS.sla, {
      start: o.start ?? '-30d', stop: o.stop, every: o.every, fn: o.fn,
      tags: { institution_id: String(institutionId), metric_type: o.metricType }, groupBy: o.groupBy, limit: o.limit,
    }),

    // Kurumun ihlal sayısı (violated=true) pencere bazında
    async slaViolationCount(institutionId, o = {}) {
      const d = def(MEAS.sla);
      const flux = `${buildQuery(d, {
        start: o.start ?? '-30d', stop: o.stop, fields: ['violated'], pivot: false,
        tags: { institution_id: String(institutionId), metric_type: o.metricType }, limit: 10_000,
      })}\n  |> filter(fn: (r) => r["_value"] == true)\n  |> group()\n  |> count()`;
      const rows = await runFlux(flux);
      return rows.length > 0 ? Number(rows[0]._value) : 0;
    },

    reserveReconciliation: (realWorldAccountId, o = {}) => series(MEAS.reserve, {
      start: o.start ?? '-90d', stop: o.stop, every: o.every, fn: o.fn ?? 'last',
      tags: { real_world_account_id: String(realWorldAccountId) }, limit: o.limit,
    }),

    fxRates: (base, target, o = {}) => series(MEAS.fx, {
      start: o.start ?? '-24h', stop: o.stop, every: o.every, fn: o.fn ?? 'mean',
      tags: { base_currency: String(base), target_currency: String(target), source_id: o.sourceId },
      groupBy: o.groupBy ?? (o.sourceId == null ? ['source_id'] : undefined), limit: o.limit,
    }),

    // Çiftin kaynak bazında en güncel kuru
    fxLatest: (base, target, o = {}) => lastOf(MEAS.fx, {
      start: o.start ?? '-7d',
      tags: { base_currency: String(base), target_currency: String(target), source_id: o.sourceId },
      groupBy: ['source_id'], limit: o.limit ?? 50,
    }),

    stockMovements: (o = {}) => series(MEAS.stock, {
      start: o.start ?? '-30d', stop: o.stop, every: o.every ?? '1d', fn: o.fn ?? 'sum',
      tags: { institution_id: o.institutionId == null ? undefined : String(o.institutionId), branch_id: o.branchId, listing_id: o.listingId, movement_type: o.movementType },
      fields: ['quantity_delta'], groupBy: o.groupBy ?? ['movement_type'], limit: o.limit,
    }),

    distributorStock: (listingId, o = {}) => series(MEAS.distStock, {
      start: o.start ?? '-30d', stop: o.stop, every: o.every, fn: o.fn ?? 'last',
      tags: { listing_id: String(listingId), manufacturer_institution_id: o.manufacturerInstitutionId == null ? undefined : String(o.manufacturerInstitutionId), distributor_relationship_id: o.distributorRelationshipId },
      groupBy: o.groupBy ?? ['distributor_relationship_id'], limit: o.limit,
    }),

    bettingOdds: (listingId, o = {}) => series(MEAS.betting, {
      start: o.start ?? '-24h', stop: o.stop, every: o.every, fn: o.fn ?? 'last',
      tags: { listing_id: String(listingId) }, limit: o.limit,
    }),
    bettingOddsLatest: (listingId) => lastOf(MEAS.betting, { start: '-30d', tags: { listing_id: String(listingId) } }),

    iotTelemetry: (deviceReference, metricName, o = {}) => series(MEAS.iot, {
      start: o.start ?? '-1h', stop: o.stop, every: o.every, fn: o.fn ?? 'mean',
      tags: { device_reference: String(deviceReference), metric_name: metricName == null ? undefined : String(metricName) },
      fields: o.fields ?? ['value'], limit: o.limit,
    }),
  };

  /* ───────────── SYNC (Postgres outbox → Influx) ───────────── */

  // ev = { op, p (payload), seq (outbox id, BigInt|null) } → [{ bucket, line }] (boş olabilir)
  const point = (name, tags, fields, ns) => {
    const d = def(name);
    const line = makeLine(d, tags, fields, ns);
    return line ? [{ bucket: d.bucket, line }] : [];
  };
  const INSERT_ONLY = (fn) => (ev) => (ev.op === ENUM.OP_INSERT ? fn(ev) : []);

  const HANDLERS = {
    journal_entry_lines: INSERT_ONLY(({ p, seq }) => {
      const debit = Number(p.debit_amount || 0);
      return point(MEAS.ledger,
        { institution_id: p.institution_id, account_id: p.account_id, currency: p.currency, side: debit > 0 ? 0 : 1 },   // ledger_side: debit>0 → 0
        { amount: debit > 0 ? debit : Number(p.credit_amount || 0) },
        tsNs(p.created_at, seq, true));
    }),

    institution_sla_metrics: INSERT_ONLY(({ p, seq }) => point(MEAS.sla,
      { institution_id: p.institution_id, metric_type: p.metric_type, unit: p.unit_of_measure, penalty_currency: p.penalty_currency },
      { target: p.target_value, actual: p.actual_value, violated: p.is_violated === true, penalty: p.penalty_amount },
      tsNs(p.measured_at, seq, true))),

    // INSERT ve UPDATE: (hesap, tarih) tekil olduğundan outboxId eki YOK → UPDATE aynı noktanın üstüne yazar
    reserve_reconciliations: ({ op, p }) => {
      if (op === ENUM.OP_DELETE) return [];
      const diff = p.difference ?? (Number(p.bank_reported_balance) - Number(p.ledger_balance));
      return point(MEAS.reserve,
        { real_world_account_id: p.real_world_account_id },
        { bank_balance: p.bank_reported_balance, ledger_balance: p.ledger_balance, difference: diff, status: p.reconciliation_status },
        tsNs(p.as_of_date, null, false));
    },

    // (kaynak, çift, fetched_at) tekil → outboxId eki yok
    currency_exchange_rates: INSERT_ONLY(({ p }) => point(MEAS.fx,
      { source_id: p.source_id, base_currency: p.base_currency, target_currency: p.target_currency },
      { buy_rate: p.buy_rate, sell_rate: p.sell_rate },
      tsNs(p.fetched_at, null, false))),

    stock_movements: INSERT_ONLY(({ p, seq }) => point(MEAS.stock,
      { institution_id: p.institution_id, branch_id: p.branch_id, listing_id: p.listing_id, movement_type: p.movement_type },
      { quantity_delta: p.quantity_delta },
      tsNs(p.created_at, seq, true))),

    distributor_stock_sync_log: INSERT_ONLY(({ p, seq }) => point(MEAS.distStock,
      { manufacturer_institution_id: p.manufacturer_institution_id, distributor_relationship_id: p.distributor_relationship_id, listing_id: p.listing_id, sync_source: p.sync_source },
      { reported_stock: p.reported_stock_quantity },
      tsNs(p.synced_at, seq, true))),

    betting_odds_history: INSERT_ONLY(({ p, seq }) => point(MEAS.betting,
      { listing_id: p.listing_id },
      { odds: p.odds, locked: p.odds_locked === true },
      tsNs(p.recorded_at, seq, true))),
  };

  const SYNC_TABLES = Object.keys(HANDLERS);

  const sync = (() => {
    let running = false;
    let isLeader = false;
    let leaderClient = null;
    let wake = null;
    let loopPromise = null;
    let lastCursor = null;         // yazma→okuma gecikmesine karşı bellek kopyası (lider)

    const sleep = (ms) => new Promise((resolve) => {
      const t = setTimeout(done, ms);
      wake = done;
      function done() { clearTimeout(t); wake = null; resolve(); }
    });

    async function getCursor() {
      if (lastCursor !== null) return lastCursor;
      const rows = await runFlux(
        `from(bucket: ${lit(STATE_BUCKET)})
  |> range(start: 1970-01-01T00:00:00Z)
  |> filter(fn: (r) => r["_measurement"] == "sync_cursor" and r["name"] == ${lit(cfg.syncName)} and r["_field"] == "lastSeq")
  |> last()`);
      return rows.length > 0 ? Number(rows[0]._value) : 0;
    }
    async function setCursor(seq) {
      const n = Number(seq);
      await writeLines(STATE_BUCKET, [`sync_cursor,name=${escK(cfg.syncName)} lastSeq=${n}i,updatedAt=${escStr(new Date().toISOString())} ${CURSOR_TS}`]);
      lastCursor = n;
    }

    // Olay → satırlar (bucket'a göre gruplanır)
    function collect(ev, out) {
      const handler = HANDLERS[ev.aggregate_type];
      if (!handler) return;
      const items = handler({ op: Number(ev.operation), p: ev.payload, seq: BigInt(ev.id) });
      for (const { bucket, line } of items) {
        if (!out.has(bucket)) out.set(bucket, []);
        out.get(bucket).push(line);
      }
    }
    async function flushLines(out) {
      for (const [bucket, lines] of out) await writeLines(bucket, lines);
    }

    async function fetchBatch(cursor) {
      const res = await pg.query(
        `SELECT id, aggregate_type, aggregate_id, operation, payload,
                (EXTRACT(EPOCH FROM (clock_timestamp() - created_at)) * 1000)::bigint AS age_ms
         FROM ${q('sync_outbox')}
         WHERE id > $1::bigint AND $2::smallint = ANY (target_systems) AND aggregate_type = ANY ($3::text[])
         ORDER BY id LIMIT $4`,
        [cursor, ENUM.TARGET_INFLUXDB, SYNC_TABLES, cfg.batchSize]);
      const out = [];
      for (const row of res.rows) {
        if (Number(row.age_ms) < cfg.lagMs) break;   // sırayı bozma: genç satırdan sonrası bekler
        out.push(row);
      }
      return out;
    }

    // Bir turluk işlem; işlenen olay sayısını döner. Noktalar deterministik olduğundan tekrar teslim zararsızdır;
    // imleç yalnızca yazma başarılı olunca ilerler. Dönüştürülemeyen (zehirli) olayda önceki olaylar yazılır ve durulur.
    async function tick() {
      const cursor = await getCursor();
      const batch = await fetchBatch(cursor);
      if (batch.length === 0) return 0;
      const out = new Map();
      let lastOk = null;
      let current = null;
      try {
        for (const ev of batch) { current = ev; collect(ev, out); lastOk = ev.id; }
      } catch (err) {
        log.error?.({ outboxId: current && current.id, table: current && current.aggregate_type, err: err.message }, 'influx olayı dönüştürülemedi');
        if (lastOk !== null) { await flushLines(out).catch(() => { }); await setCursor(lastOk).catch(() => { }); }
        throw err;
      }
      await flushLines(out);
      await setCursor(lastOk);
      return batch.length;
    }

    /** iot_telemetry_staging → sensor_data. Başarılı aktarımda exported_to_influx=true, exported_at=now() */
    async function exportIot() {
      const d = def(MEAS.iot);
      const res = await pg.query(
        `SELECT id, device_reference, metric_name, metric_value, metric_payload,
                (EXTRACT(EPOCH FROM received_at) * 1000000)::bigint AS received_us
         FROM ${q('iot_telemetry_staging')} WHERE exported_to_influx = false ORDER BY id LIMIT $1`, [cfg.iotBatch]);
      if (res.rows.length === 0) return 0;
      const lines = [];
      for (const r of res.rows) {
        const ns = BigInt(r.received_us) * 1000n + (BigInt(r.id) % 1000n);
        const line = makeLine(d, { device_reference: r.device_reference, metric_name: r.metric_name },
          { value: r.metric_value, payload: r.metric_payload }, ns);       // NULL value yazılmaz; payload varsa JSON string
        if (line) lines.push(line);
      }
      if (lines.length > 0) await writeLines(d.bucket, lines);
      await pg.query(
        `UPDATE ${q('iot_telemetry_staging')} SET exported_to_influx = true, exported_at = CURRENT_TIMESTAMP WHERE id = ANY ($1::bigint[])`,
        [res.rows.map((r) => r.id)]);
      return res.rows.length;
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
        lastCursor = null;
        log.info?.('influx sync lideri olundu');
      } catch (e) {
        log.error?.({ err: e.message }, 'influx sync lider bağlantısı kurulamadı');
      }
    }
    function dropLeader(c, destroy) {
      if (leaderClient !== c) return;
      isLeader = false; leaderClient = null; lastCursor = null;
      try { c.release(destroy); } catch (_) { /* yoksay */ }
    }

    async function loop() {
      let backoff = 1000;
      while (running) {
        try {
          if (!isLeader) { await connectLeader(); if (!isLeader) { await sleep(5000); continue; } }
          const n = await tick();
          const m = cfg.iotExport ? await exportIot() : 0;
          backoff = 1000;
          if (n < cfg.batchSize && m < cfg.iotBatch) await sleep(cfg.pollMs);
        } catch (e) {
          log.error?.({ err: e.message }, 'influx sync döngüsü hata verdi');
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
      exportIot,
      applyEvent: async (ev) => { const out = new Map(); collect(ev, out); await flushLines(out); },

      async status() {
        const cursor = await getCursor();
        const r = await pg.query(`SELECT COALESCE(max(id), 0)::bigint AS max_id FROM ${q('sync_outbox')}`);
        const pgMaxId = Number(r.rows[0].max_id);
        return { cursor, pgMaxId, lag: Math.max(0, pgMaxId - cursor), isLeader, running, iotExport: cfg.iotExport };
      },

      /**
       * Postgres'ten geçmişi yeniden yazar / eksikleri tamamlar. Noktalar deterministik olduğundan var olanların üstüne yazar.
       * Her satırın outboxId eki, sync_outbox'taki ilk INSERT olayından bulunur (olayı olmayan satır eksiz yazılır).
       * Zaman serisi append-only olduğundan Influx'ta fazla kalan noktalar SİLİNMEZ. Düşük trafikte çalıştırılması önerilir.
       * tables verilmezse hepsi; from verilirse ('YYYY-MM-DD' / ISO) o tarihten önceki satırlar atlanır.
       */
      async resync(o = {}) {
        if (!pg) throw new Error('resync için pgPool gerekli');
        const tables = o.tables || SYNC_TABLES;
        for (const t of tables) if (!HANDLERS[t]) throw new Error(`resync: desteklenmeyen tablo: ${t}`);
        const wasRunning = running;
        if (wasRunning) await this.stop();
        const c = await pg.connect();
        try {
          await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
          const snap = Number((await c.query(`SELECT COALESCE(max(id), 0)::bigint AS m FROM ${q('sync_outbox')}`)).rows[0].m);
          const counts = {};
          for (const table of tables) {
            const lit1 = table.replace(/'/g, "''");
            await c.query(`DECLARE rs_cur NO SCROLL CURSOR FOR
              SELECT to_jsonb(t) AS p,
                     (SELECT min(o.id) FROM ${q('sync_outbox')} o
                       WHERE o.aggregate_type = '${lit1}' AND o.aggregate_id = t.id::text AND o.operation = ${ENUM.OP_INSERT}) AS outbox_id
              FROM ${q(table)} t`);
            counts[table] = 0;
            for (; ;) {
              const { rows } = await c.query('FETCH 2000 FROM rs_cur');
              if (rows.length === 0) break;
              const out = new Map();
              for (const r of rows) {
                const items = HANDLERS[table]({ op: ENUM.OP_INSERT, p: r.p, seq: BigInt(r.outbox_id ?? 0) });
                for (const { bucket, line } of items) {
                  if (!out.has(bucket)) out.set(bucket, []);
                  out.get(bucket).push(line);
                }
              }
              await flushLines(out);
              counts[table] += rows.length;
            }
            await c.query('CLOSE rs_cur');
          }
          await c.query('COMMIT');
          await setCursor(snap);
          return { snapshotSeq: snap, counts };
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

  // buckets.json → bucket'lar (docker init ile oluşanlar atlanır; retention farklıysa güncellenir). Yetki yoksa uyarır, devam eder.
  async function ensureBuckets() {
    const orgs = await (await http(`/api/v2/orgs?org=${encodeURIComponent(cfg.org)}`)).json();
    const orgId = orgs.orgs && orgs.orgs[0] && orgs.orgs[0].id;
    if (!orgId) throw new Error(`Influx organizasyonu bulunamadı: ${cfg.org}`);
    const created = [];
    for (const b of buckets.values()) {
      try {
        const res = await http(`/api/v2/buckets?orgID=${orgId}&name=${encodeURIComponent(b.name)}`, {}, [404]);
        const found = res.ok ? ((await res.json()).buckets || []).find((x) => x.name === b.name) : null;
        const rules = b.retentionSeconds > 0 ? [{ type: 'expire', everySeconds: b.retentionSeconds }] : [];
        const json = { 'Content-Type': 'application/json' };
        if (!found) {
          await http('/api/v2/buckets', { method: 'POST', headers: json, body: JSON.stringify({ orgID: orgId, name: b.name, description: b.description, retentionRules: rules }) });
          created.push(b.name);
        } else {
          const cur = (found.retentionRules && found.retentionRules[0] && found.retentionRules[0].everySeconds) || 0;
          if (cur !== b.retentionSeconds) {
            await http(`/api/v2/buckets/${found.id}`, { method: 'PATCH', headers: json, body: JSON.stringify({ retentionRules: rules }) });
            log.warn?.({ bucket: b.name, from: cur, to: b.retentionSeconds }, 'influx bucket retention güncellendi');
          }
        }
      } catch (e) {
        log.warn?.({ bucket: b.name, err: e.message }, 'influx bucket doğrulanamadı');
      }
    }
    return created;
  }

  async function ping() {
    const res = await doFetch(`${cfg.url}/health`, { signal: AbortSignal.timeout(10_000) });
    if (!res.ok) throw new Error(`Influx sağlıksız: ${res.status}`);
  }

  async function init() {
    await ping();
    if (options.ensureBuckets !== false) await ensureBuckets();
  }

  async function health() {
    await ping();
    return pg ? sync.status() : { ok: true };
  }

  async function close() {
    await sync.stop().catch(() => { });         // paylaşılan istemciyi (fastify.influx) biz kapatmayız
  }

  return { read, sync, init, ensureBuckets, health, close, buckets, measurements, ENUM, MEAS };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function influxPlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const tsdb = createTsdb({ ...opts, client: opts.client || fastify.influx || null, pgPool, logger: fastify.log });
  await tsdb.init();
  if (pgPool && opts.sync !== false) tsdb.sync.start();
  fastify.decorate('tsdb', tsdb);               // not: fastify.influx zaten db.js'teki ham InfluxDB istemcisidir
  fastify.addHook('onClose', async () => { await tsdb.close(); });
}
influxPlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = influxPlugin;
module.exports.createTsdb = createTsdb;
module.exports.loadBuckets = loadBuckets;
module.exports.buildQuery = buildQuery;
module.exports.isoToMicros = isoToMicros;
module.exports.ENUM = ENUM;
module.exports.MEAS = MEAS;
