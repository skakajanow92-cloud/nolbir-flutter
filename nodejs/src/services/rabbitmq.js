'use strict';
/**
 * rabbitmq.js — nolbir için RabbitMQ katmanı (tek dosya, tek nokta)
 *
 * İLKE
 *  - Topoloji (exchange / kuyruk / binding / retry / dlq) tamamen queues.json'dan üretilir; kodda kuyruk adı yazmaz.
 *  - Postgres tek doğruluk kaynağıdır. sync_outbox satırı RabbitMQ'ya YAYINLANIR (relay), uygulama olayı
 *    elle uydurmaz. Mesaj gövdesi = sync_outbox.payload, header'lar = outboxId, aggregateType, aggregateId,
 *    operation, occurredAt. Routing key = <hedef>.<tablo>.<insert|update|delete>.
 *  - Topolojiyi rabbitmq_init.js kurar (init.js akışı); bu dosya yalnızca yayınlar/tüketir (assertTopology varsayılan kapalı).
 *  - Relay yalnızca iş hedeflerini (ai_analysis, media_scan, media_transcode) yayınlar; mongodb/neo4j/redis/influxdb
 *    şimdilik kendi Postgres poller'larıyla beslenir. Relay init.js'te rabbitInit'ten SONRA başlatılır: mq.relay.start().
 *  - Teslim garantisi at-least-once: tüketiciler idempotent olmalı (outboxId = syncSeq ile zaten öyle).
 *  - Hata akışı (queues.json → retry):
 *      işleyici hata verir → nack(requeue=false) → sync.<t>.retry (TTL 30 sn) → tekrar sync.<t>
 *      deneme sayısı maxAttempts'e ulaşınca → mesaj sync.<t>.dlq'ya yayınlanır, sync_outbox hata durumuna çekilir
 *      (last_error, attempt_count güncellenir). DLQ'yu tüketici yok; peek()/replay() ile elle yönetilir.
 *
 * KULLANIM
 *   await app.register(require('./rabbitmq'), { pgPool: pool, connection: app.rabbit.connection, relay: true });
 *   await app.mq.publishEvent({ target: 'redis', table: 'users', operation: 'update', payload: {...}, outboxId: 7 });
 *   await app.mq.consumeTarget('mongodb', async (m) => { ... m.body, m.table, m.operation, m.headers ... });
 *   await app.mq.consumeWork('media_scan', async (m) => { ... });
 *   const msgs = await app.mq.peek('sync.mongodb.dlq', 10);      // DLQ'yu incele
 *   await app.mq.replay('sync.mongodb.dlq', 10);                  // DLQ'dan ana kuyruğa geri al
 *
 * Gerekli paketler: amqplib, pg (relay/outbox güncellemesi için)
 */

const fs = require('fs');
const amqp = require('amqplib');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  OP_INSERT: 0,
  OP_UPDATE: 1,
  OP_DELETE: 2,
  OUTBOX_PENDING: 0,     // sync_outbox.sync_outbox_status: 0 Pending, 1 Processed, 2 Failed  (enum_maps ile eşleşmeli)
  OUTBOX_PROCESSED: 1,
  OUTBOX_FAILED: 2,
});

const OP_NAME = ['insert', 'update', 'delete'];

// sync_routing_rules.target_systems numaraları → routing key ön eki (02_functions.sql: 5 AI_ANALYSIS, 6 MEDIA_SCAN, 7 MEDIA_TRANSCODE)
const TARGET_NAME = Object.freeze({
  0: 'mongodb', 1: 'neo4j', 2: 'influxdb', 3: 'redis',
  5: 'ai_analysis', 6: 'media_scan', 7: 'media_transcode',
});
const TARGET_ID = Object.freeze(Object.fromEntries(Object.entries(TARGET_NAME).map(([k, v]) => [v, Number(k)])));

const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;
const RK_PART = /^[a-z0-9_]+$/;
const DEFAULT_QUEUES_PATH = 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/rabbitmq/queues.json';
const STRIP_HEADERS = ['x-death', 'x-first-death-exchange', 'x-first-death-queue', 'x-first-death-reason'];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/* ───────────────────────── Topoloji (queues.json → somut kuyruklar) ───────────────────────── */

// "<t>" / "<w>" yer tutucularını (iç içe) doldurur
function sub(v, name) {
  if (typeof v === 'string') return v.replace(/<[tw]>/g, name);
  if (Array.isArray(v)) return v.map((x) => sub(x, name));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, sub(x, name)]));
  return v;
}

function compileTopology(def) {
  if (!def || !Array.isArray(def.exchanges)) throw new Error('queues.json geçersiz: exchanges yok');
  const exchanges = def.exchanges.map((e) => ({ name: e.name, type: e.type, durable: e.durable !== false }));
  const queues = [];
  const syncQueue = new Map();   // hedef adı → ana kuyruk adı
  const workQueue = new Map();   // iş adı → ana kuyruk adı

  // hedef bazlı: sync.<t>, sync.<t>.retry, sync.<t>.dlq
  for (const t of def.targets || []) {
    const per = def.perTarget;
    const spec = [['queue', 'main'], ['retryQueue', 'retry'], ['dlq', 'dlq']];
    for (const [kind, role] of spec) {
      const tpl = per[kind];
      queues.push({
        name: sub(tpl.name, t), role, group: 'sync', key: t,
        durable: tpl.durable !== false,
        args: sub(tpl.args || {}, t),
        bindings: tpl.binding ? [{ exchange: tpl.binding.exchange, key: sub(tpl.binding.routingKey, t) }] : [],
      });
    }
    syncQueue.set(t, sub(per.queue.name, t));
  }

  // iş kuyrukları: work.<w>, work.<w>.retry, work.<w>.dlq (ana kuyruğun binding'leri workTargets'tan gelir)
  for (const w of def.workTargets || []) {
    const per = def.perWorkTarget;
    const mainBindings = (w.bindings || (w.binding ? [w.binding] : []))
      .map((key) => ({ exchange: per.queue.binding.exchange, key }));
    const spec = [['queue', 'main'], ['retryQueue', 'retry'], ['dlq', 'dlq']];
    for (const [kind, role] of spec) {
      const tpl = per[kind];
      queues.push({
        name: sub(tpl.name, w.name), role, group: 'work', key: w.name,
        durable: tpl.durable !== false,
        args: sub(tpl.args || {}, w.name),
        bindings: role === 'main' ? mainBindings
          : tpl.binding ? [{ exchange: tpl.binding.exchange, key: sub(tpl.binding.routingKey, w.name) }] : [],
      });
    }
    workQueue.set(w.name, w.queue || sub(per.queue.name, w.name));
  }

  return {
    exchanges, queues, syncQueue, workQueue,
    exchangeOf: (type) => (exchanges.find((e) => e.type === type) || {}).name,
  };
}

function loadDefinition(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

/* ───────────────────────── Fabrika ───────────────────────── */

function createMq(options = {}) {
  const cfg = {
    queuesPath: options.queuesPath || process.env.RABBITMQ_CONFIG_PATH || DEFAULT_QUEUES_PATH,
    url: options.url || process.env.RABBITMQ_URL || '',
    pgSchema: options.pgSchema || 'nolbir_flutter',
    prefetch: options.prefetch || 10,
    assertTopology: options.assertTopology === true,   // varsayılan KAPALI: topolojiyi rabbitmq_init.js kurar
    // relay (sync_outbox → RabbitMQ)
    batchSize: options.batchSize || 200,
    pollMs: options.pollMs || 1000,
  };
  if (!IDENT.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;

  const def = options.definition || loadDefinition(cfg.queuesPath);
  const topo = compileTopology(def);
  const SYNC_EX = topo.exchangeOf('topic');          // nolbir.sync
  const maxAttemptsDefault = (def.retry && def.retry.maxAttempts) || 5;

  // Relay yalnızca poller'ı olmayan hedefleri yayınlar (varsayılan: iş kuyrukları). 'all' → tüm hedefler.
  const relayNames = options.relayTargets === 'all' ? null : (options.relayTargets || [...topo.workQueue.keys()]);
  const relayIds = relayNames ? relayNames.map((n) => TARGET_ID[String(n).toLowerCase()]).filter((x) => x !== undefined) : null;

  let conn = options.connection || null;
  let ownsConn = false;
  let pubCh = null;
  const consumers = new Set();
  const returned = new Set();   // yönlenemeyip geri dönen yayınların correlationId'leri
  let pubSeq = 0;

  /* ───────────── Bağlantı / kanallar ───────────── */

  async function connect() {
    if (!conn) {
      if (!cfg.url) throw new Error('RABBITMQ_URL (veya options.connection) gerekli');
      conn = await amqp.connect(cfg.url);
      ownsConn = true;
      conn.on('error', (e) => log.error?.({ err: e.message }, 'rabbitmq bağlantı hatası'));
      conn.on('close', () => { log.warn?.('rabbitmq bağlantısı kapandı'); pubCh = null; });
    }
    pubCh = await conn.createConfirmChannel();
    pubCh.on('error', (e) => log.error?.({ err: e.message }, 'rabbitmq yayın kanalı hatası'));
    // mandatory: hiçbir kuyruğa yönlenmeyen mesaj broker'dan geri döner; publishRaw bunu HATA sayar (sessiz kayıp yok)
    pubCh.on('return', (m) => {
      if (m.properties.correlationId) returned.add(m.properties.correlationId);
      log.warn?.({ routingKey: m.fields.routingKey, exchange: m.fields.exchange }, 'rabbitmq mesajı yönlenemedi (binding yok)');
    });
  }

  // Okuma yardımcıları için kısa ömürlü kanal: olmayan kuyruk 404 ile kanalı kapatır, ana kanal etkilenmesin
  async function withChannel(fn) {
    const ch = await conn.createChannel();
    ch.on('error', () => { /* hata fn içinde yakalanır */ });
    try { return await fn(ch); } finally { try { await ch.close(); } catch (_) { /* yoksay */ } }
  }

  async function ensureTopology() {
    const ch = await conn.createChannel();
    try {
      for (const e of topo.exchanges) await ch.assertExchange(e.name, e.type, { durable: e.durable });
      for (const qu of topo.queues) {
        try {
          await ch.assertQueue(qu.name, { durable: qu.durable, arguments: qu.args });
        } catch (err) {
          // Aynı adlı kuyruk farklı argümanlarla varsa broker PRECONDITION_FAILED döner: sessiz geçme
          throw new Error(`kuyruk kurulamadı (${qu.name}): ${err.message}`);
        }
        for (const b of qu.bindings) await ch.bindQueue(qu.name, b.exchange, b.key);
      }
    } finally {
      try { await ch.close(); } catch (_) { /* yoksay */ }
    }
  }

  /* ───────────── YAZMA (yayınlama) ───────────── */

  function stripHeaders(h) {
    const out = { ...(h || {}) };
    for (const k of STRIP_HEADERS) delete out[k];
    return out;
  }

  /**
   * Ham yayın. Varsayılan exchange nolbir.sync (topic). Broker onayı (confirm) gelene kadar bekler.
   * o: { exchange, headers, messageId, mandatory }
   */
  function publishRaw(routingKey, body, o = {}) {
    if (!pubCh) return Promise.reject(new Error('rabbitmq yayın kanalı hazır değil'));
    const buf = Buffer.isBuffer(body) ? body : Buffer.from(JSON.stringify(body));
    const exchange = o.exchange === undefined ? SYNC_EX : o.exchange;
    const cid = `p${++pubSeq}`;
    return new Promise((resolve, reject) => {
      pubCh.publish(exchange, routingKey, buf, {
        persistent: true,
        contentType: 'application/json',
        messageId: o.messageId,
        correlationId: cid,
        timestamp: Math.floor(Date.now() / 1000),
        headers: o.headers || {},
        mandatory: o.mandatory !== false,
      }, (err) => {
        // basic.return, basic.ack'ten ÖNCE gelir: ack geldiğinde geri dönmüş mü bakılır
        if (returned.delete(cid)) return reject(new Error(`mesaj yönlenemedi (binding/kuyruk yok): ${exchange || '(default)'} → ${routingKey}`));
        return err ? reject(err) : resolve(true);
      });
    });
  }

  const resolveTarget = (t) => {
    if (typeof t === 'number') return TARGET_NAME[t];
    return TARGET_ID[String(t).toLowerCase()] !== undefined ? String(t).toLowerCase() : undefined;
  };
  const resolveOp = (op) => {
    if (typeof op === 'number') return OP_NAME[op];
    return OP_NAME.includes(String(op).toLowerCase()) ? String(op).toLowerCase() : undefined;
  };

  /**
   * Tek olay yayınlar. e: { target, table, operation, payload, outboxId, aggregateId, occurredAt }
   *  target: ad ('redis') veya numara (3); operation: ad ('insert') veya numara (0)
   * Routing key: <hedef>.<tablo>.<işlem>; header'lar queues.json messageHeaders ile aynı.
   */
  async function publishEvent(e) {
    const target = resolveTarget(e.target);
    const op = resolveOp(e.operation);
    if (!target) throw new Error(`bilinmeyen hedef: ${e.target}`);
    if (!op) throw new Error(`bilinmeyen işlem: ${e.operation}`);
    if (!RK_PART.test(String(e.table || ''))) throw new Error(`geçersiz tablo adı: ${e.table}`);
    const routingKey = `${target}.${e.table}.${op}`;
    const occurred = e.occurredAt ? new Date(e.occurredAt).toISOString() : new Date().toISOString();
    await publishRaw(routingKey, e.payload === undefined ? {} : e.payload, {
      messageId: e.outboxId !== undefined && e.outboxId !== null ? `${e.outboxId}:${target}` : undefined,
      headers: {
        outboxId: e.outboxId === undefined || e.outboxId === null ? null : String(e.outboxId),
        aggregateType: e.table,
        aggregateId: e.aggregateId === undefined || e.aggregateId === null ? null : String(e.aggregateId),
        operation: typeof e.operation === 'number' ? e.operation : OP_NAME.indexOf(op),
        occurredAt: occurred,
      },
    });
    return routingKey;
  }

  /** Bir sync_outbox satırını target_systems'taki her hedef için yayınlar; yayınlanan sayıyı döner.
   *  only: hedef numaraları dizisi verilirse yalnızca onlar yayınlanır. */
  async function publishOutbox(row, only) {
    let n = 0;
    for (const t of row.target_systems || []) {
      if (only && !only.includes(t)) continue;
      if (!TARGET_NAME[t]) { log.warn?.({ outboxId: row.id, target: t }, 'rabbitmq: bilinmeyen hedef numarası atlandı'); continue; }
      await publishEvent({
        target: t, table: row.aggregate_type, operation: Number(row.operation),
        payload: row.payload, outboxId: row.id, aggregateId: row.aggregate_id, occurredAt: row.created_at,
      });
      n++;
    }
    return n;
  }

  /* ───────────── OKUMA (tüketme) ───────────── */

  function decode(msg, queueName) {
    const h = msg.properties.headers || {};
    const death = Array.isArray(h['x-death']) ? h['x-death'] : [];
    // Retry turundan dönen mesajın routing key'i kuyruk adına dönüşür; asıl anahtar x-death'te durur
    const rejected = death.find((d) => d.queue === queueName && d.reason === 'rejected');
    const attempt = 1 + (rejected ? Number(rejected.count) : 0);
    const routingKey = (rejected && rejected['routing-keys'] && rejected['routing-keys'][0]) || msg.fields.routingKey;
    const text = msg.content.toString('utf8');
    let body;
    try { body = JSON.parse(text); } catch (_) { body = text; }
    const parts = String(routingKey).split('.');
    return {
      body,
      headers: stripHeaders(h),
      routingKey,
      target: parts[0],
      table: parts[1],
      operation: parts[2],
      attempt,
      queue: queueName,
      redelivered: msg.fields.redelivered,
      raw: msg,
    };
  }

  async function recordFailure(outboxId, attempt, err, exhausted) {
    if (!pg || outboxId === undefined || outboxId === null || !/^\d+$/.test(String(outboxId))) return;
    await pg.query(
      `UPDATE ${q('sync_outbox')}
          SET attempt_count = GREATEST(attempt_count, $2::int),
              last_error = $3,
              sync_outbox_status = CASE WHEN $4::boolean THEN $5::smallint ELSE sync_outbox_status END
        WHERE id = $1::bigint`,
      [String(outboxId), attempt, String(err && err.message ? err.message : err).slice(0, 1000), exhausted, ENUM.OUTBOX_FAILED]);
  }

  async function fail(ch, msg, m, err, queueName, maxAttempts) {
    const exhausted = m.attempt >= maxAttempts;
    log.error?.({ queue: queueName, outboxId: m.headers.outboxId, attempt: m.attempt, exhausted, err: err.message }, 'rabbitmq mesajı işlenemedi');
    try { await recordFailure(m.headers.outboxId, m.attempt, err, exhausted); }
    catch (e) { log.warn?.({ err: e.message }, 'sync_outbox hata kaydı yazılamadı'); }

    if (!exhausted) { ch.nack(msg, false, false); return; }      // → .retry kuyruğu (TTL sonrası geri döner)
    try {
      // Varsayılan exchange üzerinden doğrudan <kuyruk>.dlq'ya (queues.json exhaustedAction)
      await publishRaw(`${queueName}.dlq`, msg.content, {
        exchange: '',
        headers: { ...stripHeaders(msg.properties.headers), 'x-error': String(err.message).slice(0, 500), 'x-failed-queue': queueName, 'x-attempts': m.attempt },
        messageId: msg.properties.messageId,
      });
      ch.ack(msg);
    } catch (e) {
      log.error?.({ queue: queueName, err: e.message }, 'DLQ yayını başarısız, mesaj retry\'a bırakıldı');
      ch.nack(msg, false, false);                                 // kaybetme: tekrar dene
    }
  }

  /**
   * Kuyruğu tüketir. handler(m) başarıyla dönerse ack; hata fırlatırsa retry/DLQ akışı işler.
   *  m = { body, headers, routingKey, target, table, operation, attempt, queue, redelivered, raw }
   * o: { prefetch, maxAttempts }. Dönüş: { consumerTag, cancel() }
   */
  async function consume(queueName, handler, o = {}) {
    const ch = await conn.createChannel();
    ch.on('error', (e) => log.error?.({ queue: queueName, err: e.message }, 'rabbitmq tüketici kanalı hatası'));
    await ch.prefetch(o.prefetch || cfg.prefetch);
    const maxAttempts = o.maxAttempts || maxAttemptsDefault;
    const { consumerTag } = await ch.consume(queueName, async (msg) => {
      if (!msg) return;                                           // broker tüketiciyi iptal etti
      const m = decode(msg, queueName);
      try {
        await handler(m);
        ch.ack(msg);
      } catch (err) {
        await fail(ch, msg, m, err, queueName, maxAttempts);
      }
    }, { noAck: false });
    const consumer = {
      consumerTag,
      async cancel() {
        consumers.delete(consumer);
        try { await ch.cancel(consumerTag); await ch.close(); } catch (_) { /* yoksay */ }
      },
    };
    consumers.add(consumer);
    return consumer;
  }

  const consumeTarget = (target, handler, o) => {
    const name = topo.syncQueue.get(String(target).toLowerCase());
    if (!name) throw new Error(`bilinmeyen sync hedefi: ${target}`);
    return consume(name, handler, o);
  };
  const consumeWork = (work, handler, o) => {
    const name = topo.workQueue.get(String(work).toLowerCase());
    if (!name) throw new Error(`bilinmeyen iş hedefi: ${work}`);
    return consume(name, handler, o);
  };

  /* ───────────── İnceleme / yönetim (DLQ dahil) ───────────── */

  /** Tek mesaj okur (basic.get). ack=false ise mesaj kuyruğa geri bırakılır. Kuyruk boşsa null. */
  async function get(queueName, o = {}) {
    return withChannel(async (ch) => {
      const msg = await ch.get(queueName, { noAck: false });
      if (!msg) return null;
      const m = decode(msg, queueName);
      if (o.ack === true) ch.ack(msg); else ch.nack(msg, false, true);
      return m;
    });
  }

  /** Kuyruğun başındaki en çok `limit` mesajı SİLMEDEN gösterir (DLQ incelemesi için). */
  async function peek(queueName, limit = 10) {
    return withChannel(async (ch) => {
      const held = [];
      for (let i = 0; i < limit; i++) {
        const msg = await ch.get(queueName, { noAck: false });
        if (!msg) break;
        held.push(msg);
      }
      const out = held.map((msg) => {
        const m = decode(msg, queueName);
        const h = msg.properties.headers || {};
        return { ...m, raw: undefined, error: h['x-error'], failedQueue: h['x-failed-queue'], attempts: h['x-attempts'] };
      });
      for (const msg of held) ch.nack(msg, false, true);          // hepsi geri
      return out;
    });
  }

  /**
   * <kuyruk>.dlq mesajlarını (en çok `limit`) ana kuyruğa geri yükler; deneme sayacı sıfırlanır.
   * Not: sync_outbox durumuna dokunmaz.
   */
  async function replay(dlqName, limit = 100) {
    if (!dlqName.endsWith('.dlq')) throw new Error('replay yalnızca .dlq kuyruğu için');
    const main = dlqName.slice(0, -4);
    return withChannel(async (ch) => {
      let n = 0;
      for (; n < limit; n++) {
        const msg = await ch.get(dlqName, { noAck: false });
        if (!msg) break;
        try {
          const h = stripHeaders(msg.properties.headers);
          delete h['x-error']; delete h['x-failed-queue']; delete h['x-attempts'];
          await publishRaw(main, msg.content, { exchange: '', headers: h, messageId: msg.properties.messageId });
          ch.ack(msg);
        } catch (e) {
          ch.nack(msg, false, true);
          throw e;
        }
      }
      return n;
    });
  }

  /** Tek kuyruğun mesaj/tüketici sayısı (kuyruk yoksa null). */
  async function stats(queueName) {
    try {
      return await withChannel(async (ch) => {
        const r = await ch.checkQueue(queueName);
        return { queue: r.queue, messages: r.messageCount, consumers: r.consumerCount };
      });
    } catch (_) { return null; }
  }

  /** Topolojideki tüm kuyruklar için durum özeti (sağlık/izleme). */
  async function status() {
    const out = {};
    for (const qu of topo.queues) out[qu.name] = await stats(qu.name);
    return { connected: !!pubCh, queues: out };
  }

  /* ───────────── RELAY (Postgres sync_outbox → RabbitMQ) ───────────── */

  const relay = (() => {
    let running = false;
    let loopPromise = null;

    // Bekleyen satırları kilitleyerek (SKIP LOCKED: birden çok örnek çakışmaz) yayınlar ve işaretler.
    async function tick() {
      const c = await pg.connect();
      let failure = null;
      let rows = [];
      const done = [];
      try {
        await c.query('BEGIN');
        rows = (await c.query(
          `SELECT id, aggregate_type, aggregate_id, operation, payload, target_systems, created_at
             FROM ${q('sync_outbox')}
            WHERE sync_outbox_status = $1::smallint
              AND ($3::smallint[] IS NULL OR target_systems && $3::smallint[])
            ORDER BY id LIMIT $2
              FOR UPDATE SKIP LOCKED`,
          [ENUM.OUTBOX_PENDING, cfg.batchSize, relayIds])).rows;
        for (const row of rows) {
          try { await publishOutbox(row, relayIds); done.push(row.id); }
          catch (e) { failure = e; log.error?.({ outboxId: row.id, err: e.message }, 'outbox satırı yayınlanamadı'); break; }   // sırayı bozma
        }
        if (done.length) {
          await c.query(
            `UPDATE ${q('sync_outbox')} SET sync_outbox_status = $1::smallint, processed_at = now() WHERE id = ANY ($2::bigint[])`,
            [ENUM.OUTBOX_PROCESSED, done]);
        }
        await c.query('COMMIT');
      } catch (e) {
        try { await c.query('ROLLBACK'); } catch (_) { /* yoksay */ }
        throw e;
      } finally {
        c.release();
      }
      if (failure) throw failure;
      return rows.length;
    }

    async function loop() {
      let backoff = 1000;
      while (running) {
        try {
          const n = await tick();
          backoff = 1000;
          if (n < cfg.batchSize) await sleep(cfg.pollMs);
        } catch (e) {
          log.error?.({ err: e.message }, 'rabbitmq relay döngüsü hata verdi');
          await sleep(backoff);
          backoff = Math.min(backoff * 2, 30_000);
        }
      }
    }

    return {
      start() {
        if (!pg) throw new Error('relay için pgPool gerekli');
        if (running) return;
        running = true;
        loopPromise = loop();
      },
      async stop() { running = false; await loopPromise; },
      tick,
      async status() {
        const r = await pg.query(
          `SELECT count(*)::bigint AS pending FROM ${q('sync_outbox')} WHERE sync_outbox_status = $1::smallint
              AND ($2::smallint[] IS NULL OR target_systems && $2::smallint[])`, [ENUM.OUTBOX_PENDING, relayIds]);
        return { running, pending: Number(r.rows[0].pending) };
      },
    };
  })();

  /* ───────────── Yaşam döngüsü ───────────── */

  async function init() {
    await connect();
    if (cfg.assertTopology) await ensureTopology();
  }

  async function health() {
    if (!pubCh) throw new Error('rabbitmq bağlı değil');
    return { ok: true, relay: pg ? await relay.status() : null };
  }

  async function close() {
    await relay.stop().catch(() => { });
    for (const c of [...consumers]) await c.cancel();
    try { if (pubCh) await pubCh.close(); } catch (_) { /* yoksay */ }
    pubCh = null;
    if (ownsConn && conn) { try { await conn.close(); } catch (_) { /* yoksay */ } }
  }

  return {
    publishRaw, publishEvent, publishOutbox,
    consume, consumeTarget, consumeWork,
    get, peek, replay, stats, status,
    relay, init, ensureTopology, health, close,
    topology: topo, ENUM, TARGET_NAME,
  };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function rabbitPlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const connection = opts.connection || (fastify.rabbit && fastify.rabbit.connection) || null;
  const mq = createMq({ ...opts, pgPool, connection, logger: fastify.log });
  await mq.init();
  if (pgPool && opts.relay === true) mq.relay.start();
  fastify.decorate('mq', mq);
  fastify.addHook('onClose', async () => { await mq.close(); });
}
rabbitPlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = rabbitPlugin;
module.exports.createMq = createMq;
module.exports.compileTopology = compileTopology;
module.exports.ENUM = ENUM;
