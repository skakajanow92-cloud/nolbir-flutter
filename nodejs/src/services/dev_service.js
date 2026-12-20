const fs = require('fs');
const path = require('path');

// ---------------------------------------------------------------------------
// Yardımcılar
// ---------------------------------------------------------------------------
const loadJson = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));

/**
 * Registry dosyasından ad listesi çıkarır. Şu biçimleri kabul eder:
 *   [ "a", { name: "b" } ]  |  { <key>: [ ... ] }  |  { <key>: { a: {...}, b: {...} } }
 * Hiç ad bulunamazsa SESSİZCE GEÇMEZ; çağıran taraf bunu hata olarak ele alır.
 */
function namesFrom(cfg, keys) {
  let list = Array.isArray(cfg) ? cfg : null;
  if (!list && cfg) {
    for (const k of keys) { if (cfg[k] !== undefined) { list = cfg[k]; break; } }
  }
  if (!list) return [];
  if (!Array.isArray(list)) list = Object.entries(list).map(([k, v]) => (v && v.name) || k);
  return list.map((x) => (typeof x === 'string' ? x : x && x.name)).filter(Boolean);
}

/** schema.json: öğeler tam Cypher cümlesi ("CREATE CONSTRAINT <ad> IF NOT EXISTS ..."). */
const CYPHER_NAME = /^\s*CREATE\s+(?:CONSTRAINT|INDEX)\s+(\w+)/i;
function cypherNames(list) {
  return (list || []).map((x) => {
    if (typeof x === 'string') { const m = CYPHER_NAME.exec(x); return m ? m[1] : null; }
    return x && x.name ? x.name : null;   // eski nesne biçimi
  }).filter(Boolean);
}

/**
 * queues.json (version 3) kuyruk adlarını ŞABLONDAN üretir (rabbitmq_init.js ile aynı kurallar):
 *   targets[]      x perTarget.{queue,retryQueue,dlq}      -> "<t>" yerine hedef adı (küçük harf)
 *   workTargets[]  x perWorkTarget.{queue,retryQueue,dlq}  -> "<w>" yerine iş hedefi adı
 * Düz "queues" dizisi varsa (eski biçim) o da eklenir. Yerleşik santraller ("" ve "amq.*") atlanır.
 */
function rabbitTopology(cfg) {
  const sub = (s, token, val) => String(s).split(token).join(val);
  const queues = [];
  if (Array.isArray(cfg.targets) && cfg.perTarget) {
    for (const t of cfg.targets) {
      for (const k of ['queue', 'retryQueue', 'dlq']) {
        if (cfg.perTarget[k]) queues.push(sub(cfg.perTarget[k].name, '<t>', String(t).toLowerCase()));
      }
    }
  }
  if (Array.isArray(cfg.workTargets) && cfg.perWorkTarget) {
    for (const w of cfg.workTargets) {
      for (const k of ['queue', 'retryQueue', 'dlq']) {
        if (cfg.perWorkTarget[k]) queues.push(sub(cfg.perWorkTarget[k].name, '<w>', w.name));
      }
    }
  }
  if (Array.isArray(cfg.queues)) queues.push(...namesFrom(cfg, ['queues']));
  const exchanges = namesFrom(cfg, ['exchanges']).filter((n) => n !== '' && !n.startsWith('amq.'));
  return { queues: [...new Set(queues)], exchanges: [...new Set(exchanges)] };
}

const errMsg = (e) => (e && e.message ? e.message : String(e));

const devService = (fastify) => ({
  resetAll: async () => {
    const report = [];

    const REGISTRY_BASE = path.join(__dirname, '../../shared/registry');
    const paths = {
      mongo: process.env.MONGODB_PATH || path.join(REGISTRY_BASE, 'mongodb/collections.json'),
      rabbit: process.env.RABBITMQ_CONFIG_PATH || path.join(REGISTRY_BASE, 'rabbitmq/queues.json'),
      mqtt: process.env.MQTT_CONFIG_PATH || path.join(REGISTRY_BASE, 'mqtt/topics.json'),
      minio: process.env.MINIO_CONFIG_PATH || path.join(REGISTRY_BASE, 'minio/buckets.json'),
      neo4j: process.env.NEO4J_CONFIG_PATH || path.join(REGISTRY_BASE, 'neo4j/schema.json'),
      influx: process.env.INFLUXDB_PATH || path.join(REGISTRY_BASE, 'influxdb/buckets.json')
    };

    try {
      // --- 1. POSTGRESQL ---
      await fastify.pg.query('DROP SCHEMA IF EXISTS nolbir_flutter CASCADE; CREATE SCHEMA nolbir_flutter;');
      await fastify.pg.query('GRANT ALL ON SCHEMA nolbir_flutter TO postgres;');
      report.push('✅ PostgreSQL: Şema sıfırlandı.');

      // --- 2. MONGODB ---
      const rawMongoConfig = JSON.parse(fs.readFileSync(paths.mongo, 'utf8'));
      let mongoConfig;
      if (Array.isArray(rawMongoConfig.collections)) {
        // eski tek dosya formatı
        mongoConfig = rawMongoConfig.collections;
      } else if (Array.isArray(rawMongoConfig.parts)) {
        // yeni parçalı format
        const dir = path.dirname(paths.mongo);
        mongoConfig = [];
        for (const part of rawMongoConfig.parts) {
          const partData = JSON.parse(fs.readFileSync(path.join(dir, part), 'utf8'));
          mongoConfig.push(...(Array.isArray(partData) ? partData : (partData.collections || [])));
        }
      } else {
        mongoConfig = rawMongoConfig;
      }
      const db = fastify.mongo.db;
      for (const col of mongoConfig) {
        try { await db.collection(col.name).drop(); } catch (e) { }
      }
      report.push(`✅ MongoDB: ${mongoConfig.length} koleksiyon düşürüldü.`);

      // --- 3. REDIS ---
      await fastify.redis.flushall();
      report.push('✅ Redis: Bellek tamamen boşaltıldı.');

      // --- 4. NEO4J: GRAF VERİSİ + KISITLAMA/İNDEKSLER ---
      // schema.json'da constraints/indexes artık tam Cypher cümleleri olduğu için
      // adlar cümlenin içinden okunur (eski kod c.name / i.name → undefined okuyordu).
      const neo4jConfig = loadJson(paths.neo4j);
      const constraintNames = cypherNames(neo4jConfig.constraints);
      const indexNames = cypherNames(neo4jConfig.indexes);
      if (constraintNames.length !== (neo4jConfig.constraints || []).length
        || indexNames.length !== (neo4jConfig.indexes || []).length) {
        throw new Error('Neo4j schema.json: bazı constraint/index adları okunamadı.');
      }
      const neo4jSession = fastify.neo4j.session();
      try {
        await neo4jSession.run('MATCH (n) DETACH DELETE n');
        // Önce kısıtlamalar (arkalarındaki indeksleri de siler), sonra kalan indeksler
        for (const n of constraintNames) await neo4jSession.run(`DROP CONSTRAINT ${n} IF EXISTS`);
        for (const n of indexNames) await neo4jSession.run(`DROP INDEX ${n} IF EXISTS`);

        // Doğrulama: beklenen hiçbir ad kalmamış olmalı
        const left = new Set([
          ...(await neo4jSession.run('SHOW CONSTRAINTS YIELD name')).records.map((r) => r.get('name')),
          ...(await neo4jSession.run('SHOW INDEXES YIELD name')).records.map((r) => r.get('name')),
        ]);
        const remaining = [...constraintNames, ...indexNames].filter((n) => left.has(n));
        if (remaining.length > 0) throw new Error(`Silinemeyen şema öğeleri: ${remaining.join(', ')}`);
        report.push(`✅ Neo4j: Graf verisi, ${constraintNames.length} kısıtlama ve ${indexNames.length} indeks temizlendi.`);
      } catch (e) {
        report.push(`⚠️ Neo4j: ${errMsg(e)}`);
      } finally { await neo4jSession.close(); }

      // --- 5. RABBITMQ ---
      // Her silme işlemi KENDİ kanalında çalışır: RabbitMQ hatalı bir işlemde kanalı kapatır;
      // ortak kanal (fastify.rabbit.channel, queueService ile paylaşılıyor) bozulmasın ve
      // ilk hata geri kalan silmeleri durdurmasın diye.
      try {
        if (!fastify.rabbit || !fastify.rabbit.connection) throw new Error('RabbitMQ bağlantısı yok (db.js bağlanamamış).');
        const rabbitConfig = loadJson(paths.rabbit);
        const { queues, exchanges } = rabbitTopology(rabbitConfig);
        if (queues.length === 0 && exchanges.length === 0) {
          throw new Error('queues.json okundu ama kuyruk/santral üretilemedi (targets/perTarget, workTargets/perWorkTarget, exchanges).');
        }
        const conn = fastify.rabbit.connection;
        const failed = [];
        const run = async (label, name, op) => {
          const ch = await conn.createChannel();
          ch.on('error', () => { });
          try { await op(ch); }
          catch (e) { failed.push(`${label}:${name} (${errMsg(e)})`); }
          finally { try { await ch.close(); } catch (_) { } }
        };
        for (const q of queues) await run('queue', q, (ch) => ch.deleteQueue(q));
        for (const ex of exchanges) await run('exchange', ex, (ch) => ch.deleteExchange(ex));
        report.push(failed.length === 0
          ? `✅ RabbitMQ: ${queues.length} kuyruk ve ${exchanges.length} santral silindi.`
          : `⚠️ RabbitMQ: silinemeyenler → ${failed.join('; ')}`);
      } catch (e) {
        report.push(`⚠️ RabbitMQ: ${errMsg(e)}`);
      }

      // --- 6. MINIO ---
      // Eski kod: tüm hatalar yutuluyordu, sürümlü/yarım yüklemeli bucket'lar boşalmadığı için
      // removeBucket sessizce başarısız oluyordu ve "temizlendi" yazılıyordu.
      try {
        const minioClient = fastify.minio;
        const buckets = namesFrom(loadJson(paths.minio), ['buckets', 'requiredBuckets']);
        if (buckets.length === 0) throw new Error('buckets.json okundu ama bucket adı bulunamadı (anahtarlar: "buckets" / "requiredBuckets").');
        const failed = [];
        let removed = 0;
        for (const bucket of buckets) {
          try {
            if (!(await minioClient.bucketExists(bucket))) continue;

            // Tüm nesneler + (sürümlü bucket'ta) tüm sürümler ve silme işaretleri
            const items = [];
            for await (const o of minioClient.listObjects(bucket, '', true, { IncludeVersion: true })) {
              if (o.name) items.push(o);
            }
            for (let i = 0; i < items.length; i += 50) {
              await Promise.all(items.slice(i, i + 50).map((o) =>
                minioClient.removeObject(bucket, o.name, o.versionId ? { versionId: o.versionId } : {})));
            }
            // Yarım kalmış multipart yüklemeler bucket'ın silinmesini engeller
            try {
              for await (const u of minioClient.listIncompleteUploads(bucket, '', true)) {
                await minioClient.removeIncompleteUpload(bucket, u.key);
              }
            } catch (_) { }

            await minioClient.removeBucket(bucket);
            removed += 1;
          } catch (e) {
            if (e && e.code === 'NoSuchBucket') continue;
            failed.push(`${bucket} (${errMsg(e)})`);
          }
        }
        report.push(failed.length === 0
          ? `✅ MinIO: ${removed} bucket boşaltılıp silindi.`
          : `⚠️ MinIO: silinemeyenler → ${failed.join('; ')}`);
      } catch (e) {
        report.push(`⚠️ MinIO: ${errMsg(e)}`);
      }

      // --- 7. INFLUXDB ---
      try {
        const { InfluxDB } = require('@influxdata/influxdb-client');
        const { BucketsAPI } = require('@influxdata/influxdb-client-apis');
        const influxClient = new InfluxDB({ url: process.env.INFLUX_URL, token: process.env.INFLUX_TOKEN });
        const bucketsApi = new BucketsAPI(influxClient);
        const res = await bucketsApi.getBuckets({ org: process.env.INFLUX_ORG });
        if (res.buckets) {
          for (const target of res.buckets.filter(b => !b.name.startsWith('_'))) {
            await bucketsApi.deleteBucketsID({ bucketID: target.id });
          }
        }
        report.push('✅ InfluxDB: Zaman serisi verileri sıfırlandı.');
      } catch (e) { report.push(`⚠️ InfluxDB: ${errMsg(e)}`); }

      report.push('☢️  NOLBIR SENTINEL: SİSTEM YENİDEN BAŞLATILIYOR...');
      setTimeout(() => {
        console.log('💀 Reset tamamlandı. Sunucu kapanıyor...');
        process.exit(0);
      }, 1500);

      return report;

    } catch (err) {
      console.error('🔥 Nükleer Reset Hatası:', err);
      throw new Error(`Kritik reset hatası: ${err.message}`);
    }
  }
});

module.exports = devService;