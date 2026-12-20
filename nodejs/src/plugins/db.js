const fp = require('fastify-plugin');
const { InfluxDB } = require('@influxdata/influxdb-client');
const neo4j = require('neo4j-driver');
const amqp = require('amqplib');
const Minio = require('minio');
const mqtt = require('mqtt');
const dbRepository = require('../services/db_repository');

async function dbConnector(fastify, options) {

  // 1. PostgreSQL (SQL)
  if (!fastify.pg) {
    await fastify.register(require('@fastify/postgres'), {
      connectionString: process.env.POSTGRES_URI,
      max: 20,
      options: '-c search_path=nolbir_flutter,public'
    });
  }

  // 2. MongoDB (NoSQL)
  if (!fastify.mongo) {
    await fastify.register(require('@fastify/mongodb'), {
      forceClose: true,
      url: process.env.MONGO_URI,
    });
  }

  // 3. Redis (Cache)
  if (!fastify.redis) {
    await fastify.register(require('@fastify/redis'), {
      url: process.env.REDIS_URL || `redis://${process.env.REDIS_HOST}:${process.env.REDIS_PORT || 6379}`,
      lazyConnect: false
    });
  }

  // 4. InfluxDB (Time-Series)
  const influxNativeClient = new InfluxDB({
    url: process.env.INFLUX_URL,
    token: process.env.INFLUX_TOKEN
  });
  fastify.decorate('influx', influxNativeClient);

  // 5. Neo4j (Graph) — tek nokta: services/neo4j.js
  // Postgres (1) kaydından SONRA olmalı: sync worker fastify.pg.pool'u kullanır.
  await fastify.register(require('../services/neo4j'), {
    pgPool: fastify.pg.pool,
    uri: `${process.env.NEO4J_PROTOCOL || 'neo4j'}://${process.env.NEO4J_HOST}:${process.env.NEO4J_PORT || 7687}`,
    user: process.env.NEO4J_USERNAME,
    password: process.env.NEO4J_PASSWORD,
    database: process.env.NEO4J_DATABASE || 'neo4j',
    pgSchema: 'nolbir_flutter',
    sync: false,
    ensureSchema: false,
  });
  fastify.decorate('neo4j', fastify.graph.driver);

  // 6. RabbitMQ (Messaging)
  try {
    const rabbitConn = await amqp.connect(process.env.RABBITMQ_URL);
    const rabbitChannel = await rabbitConn.createChannel();
    fastify.decorate('rabbit', { connection: rabbitConn, channel: rabbitChannel });

    // auth_controller.js (ve diğer route'lar) fastify.queueService.publish(...)
    // şeklinde soyut bir arayüz bekliyordu ama bu decorator hiç yoktu — bu
    // yüzden triggerProvisioning() içindeki "Cannot read properties of
    // undefined (reading 'publish')" hatası çıkıyordu. RabbitMQ kanalının
    // üstüne ince bir sarmalayıcı olarak ekleniyor.
    fastify.decorate('queueService', {
      publish: async (queueName, payload) => {
        await rabbitChannel.assertQueue(queueName, { durable: true });
        rabbitChannel.sendToQueue(
          queueName,
          Buffer.from(JSON.stringify(payload)),
          { persistent: true }
        );
      }
    });
    await fastify.register(require('../services/rabbitmq'), {
      pgPool: fastify.pg.pool,
      connection: rabbitConn,
    });
    fastify.log.info('✅ RabbitMQ: Bağlantı Hazır.');
  } catch (err) {
    fastify.log.error(`❌ RabbitMQ Hatası: ${err.message}`);
    throw err;
  }

  // 7. MinIO (Object Storage - S3)
  const minioClient = new Minio.Client({
    endPoint: process.env.MINIO_ENDPOINT,
    port: parseInt(process.env.MINIO_PORT, 10),
    useSSL: process.env.MINIO_USE_SSL === 'true',
    accessKey: process.env.MINIO_ACCESS_KEY,
    secretKey: process.env.MINIO_SECRET_KEY
  });
  fastify.decorate('minio', minioClient);

  // 7b. Servis katmanları (sync worker'lar init.js sonunda başlatılır: sync:false)
  await fastify.register(require('../services/mongo'), { sync: false, ensureSchema: false });
  await fastify.register(require('../services/redis'), { sync: false });
  await fastify.register(require('../services/influx'), { sync: false });
  await fastify.register(require('../services/minio'));

  // 8. Mosquitto (MQTT - IoT)
  const mqttManager = require('../utils/mqtt_init');
  const mqttClient = mqtt.connect(process.env.MQTT_URL, {
    username: process.env.MQTT_USERNAME,
    password: process.env.MQTT_PASSWORD,
    will: { ...mqttManager.config.lastWill, qos: 2, retain: true },
  });
  mqttClient.on('connect', () => fastify.log.info('✅ Mosquitto: MQTT Bağlantısı Başarılı.'));
  mqttClient.on('error', (err) => fastify.log.error(`❌ MQTT Hatası: ${err.message}`));
  fastify.decorate('mqtt', mqttClient);

  // 9. Evrensel Repository (dbRepository) Katmanını Dekorasyon Olarak Ekle
  fastify.decorate('repo', dbRepository(fastify));

  // 10. Uygulama Kapanırken Sürücü Bağlantılarını Temizle SQL 
  fastify.addHook('onClose', async (instance) => {
    if (instance.rabbit?.connection) await instance.rabbit.connection.close();
    if (instance.mqtt) instance.mqtt.end();
  });

  fastify.log.info('🚀 Nolbir Engine: Tüm Altyapı Katmanları ve Universal Repository (fastify.repo) Başarıyla Yüklendi.');
}

module.exports = fp(dbConnector);