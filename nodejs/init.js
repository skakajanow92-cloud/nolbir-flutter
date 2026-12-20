// init.js
//
// Nolbir Super App — Merkezi Altyapı Senkronizasyon Motoru.
// 8 katmanı registry üzerinden ayağa kaldırır.
//
// YENİ: system_setup_state tablosunun varlığı kontrol edilir. Genesis'in
// kendisi otomatik çalışmaz; sadece migration eksikse log'a uyarı düşer.

const pgManager = require('./src/utils/db_init');           // parçalı SQL yöneticisi
const influxInit = require('./src/utils/influx_init');
const mongoInit = require('./src/utils/mongo_init');
const minioInit = require('./src/utils/minio_init');
const redisInit = require('./src/utils/redis_init');
const mqttInit = require('./src/utils/mqtt_init');
const neo4jManager = require('./src/utils/neo4j_init');
const rabbitInit = require('./src/utils/rabbitmq_init');

// system_setup_state tablosunun varlığını kontrol eder.
// Genesis otomatik çalışmaz; migration eksikse log'a uyarı düşer.
async function ensureSystemSetupMigration(fastify) {
  try {
    const { rows } = await fastify.pg.query(
      `SELECT genesis_completed, genesis_completed_at
         FROM nolbir_flutter.system_setup_state WHERE id = 1`
    );
    if (!rows[0]) {
      fastify.log.warn('system_setup_state satırı yok — 04_system_setup.sql migration\'ı çalıştırın.');
    } else if (rows[0].genesis_completed) {
      fastify.log.info({ completed_at: rows[0].genesis_completed_at }, 'Genesis zaten tamamlanmış.');
    } else {
      fastify.log.info('Sistem henüz kurulmadı. POST /api/v1/system/genesis/run ile başlatın.');
    }
    if (rows[0].genesis_completed) {
      fastify.log.info({
        completed_at: rows[0].genesis_completed_at,
        docs_completed: rows[0].docs_completed,
        docs_completed_at: rows[0].docs_completed_at,
      }, rows[0].docs_completed
        ? 'Genesis + evraklar tamam.'
        : 'Genesis tamam ama evraklar eksik. POST /api/v1/system/genesis/docs ile yükleyin.');
    } else {
      fastify.log.info('Sistem henüz kurulmadı. POST /api/v1/system/genesis/run ile başlatın.');
    }
  } catch (e) {
    if (e.code === '42P01') { // undefined_table
      fastify.log.error('system_setup_state tablosu YOK — 04_system_setup.sql migration\'ı çalıştırın.');
    } else {
      fastify.log.warn({ err: e.message }, 'system_setup_state kontrolü başarısız');
    }
  }
}

const initializeAllDatabases = async (fastify) => {
  console.log('🏗️  Nolbir AI Engine: Başlatma dizisi devreye girdi...');

  try {
    // 1) PostgreSQL
    await pgManager.initialize(fastify);

    // 1b) Genesis migration kontrolü (tablo varsa OK, yoksa uyarır)
    await ensureSystemSetupMigration(fastify);

    // 2) MongoDB
    await mongoInit.initialize(fastify);

    // 3) RabbitMQ
    await rabbitInit.initialize(fastify);

    // 4) InfluxDB
    await influxInit.initialize({
      url: process.env.INFLUX_URL,
      token: process.env.INFLUX_TOKEN,
      org: process.env.INFLUX_ORG,
    });

    // 5) Redis
    await redisInit.initialize(fastify.redis);

    // 6) MinIO
    await minioInit.initialize({
      endPoint: process.env.MINIO_ENDPOINT,
      port: parseInt(process.env.MINIO_PORT, 10),
      useSSL: process.env.MINIO_USE_SSL === 'true',
      accessKey: process.env.MINIO_ACCESS_KEY,
      secretKey: process.env.MINIO_SECRET_KEY,
    });

    // 7) Mosquitto
    await mqttInit.initialize(fastify);

    // 8) Neo4j
    await neo4jManager.initialize(fastify);

    // 9) Sync worker'ları ve RabbitMQ relay
    if (process.env.NEO4J_SYNC !== 'false') fastify.graph.sync.start();
    if (process.env.MONGO_SYNC !== 'false') fastify.docs.sync.start();
    fastify.cache.sync.start();
    fastify.tsdb.sync.start();
    if (process.env.RABBIT_RELAY === 'true') fastify.mq.relay.start();

    require('./src/jobs/media_cleanup')(fastify);

    console.log('---');
    console.log('✅ [CORE] Tüm altyapı sistemleri registry ile senkronize.');
    console.log('🚀 Nolbir Engine: Tüm sistemler online ve dinlemede.');
  } catch (err) {
    console.error('🛑 [KRİTİK HATA] Sentinel başlatma sekansı başarısız!');
    console.error('Detay:', err.message);
    if (process.env.NODE_ENV === 'development') console.error(err.stack);
    process.exit(1);
  }
};

module.exports = initializeAllDatabases;