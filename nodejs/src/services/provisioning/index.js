const pgProvisioner = require('./pg_provisioner');
const mongoProvisioner = require('./mongo_provisioner');
const redisProvisioner = require('./redis_provisioner');

/**
 * Nolbir Sentinel - Genesis Orchestrator (FOUNDER-ONLY)
 *
 * MİMARİ DEĞİŞİKLİK: Bu akış artık normal onay-gerektiren (approval-gated)
 * kullanıcı/worker/institution akışından TAMAMEN BAĞIMSIZ bir "sistem
 * ortağı kurma" komutudur. Terminalden veya özel bir iç araçtan, HER
 * ORTAK İÇİN AYRI AYRI çağrılır — tek bir "kurucu" değil, N tane bağımsız
 * ortak yaratmak üzere tasarlanmıştır (bkz. system_routes.js: delta/expand
 * kavramı tamamen kaldırıldı, her çağrı yeni bir kişi oluşturur).
 *
 * ARTIK BU AKIŞTA OLMAYANLAR (ve nedeni):
 *   - workers / worker_wallets / worker_settings: Ortaklar henüz var
 *     olmayan kurumlarda yönetici/çalışan OLAMAZ (22 numaralı governance
 *     patch'indeki görevler ayrılığı ilkesiyle uyumlu) — worker kaydına
 *     zaten ihtiyaçları yok.
 *   - admins / admin_wallets: Ortaklar maaşlı admin OLAMAZ (aynı ilke,
 *     fn_assert_not_shareholder / fn_assert_not_admin — 22 numaralı patch).
 *   - neo4j / influxdb / rabbitmq / mqtt katmanları: Bunlar worker/IoT/
 *     mesajlaşma altyapısına özeldi; worker kalkınca bu katmanların genesis
 *     akışında hiçbir karşılığı kalmadı. Gerçek worker/kurum onboarding
 *     akışları (approval_actions.js üzerinden) bu provisioner dosyalarını
 *     (neo4j_provisioner.js vb.) KENDİ İHTİYAÇLARI İÇİN hâlâ kullanabilir —
 *     bu dosyalar silinmedi, sadece genesis'ten çıkarıldı.
 *   - minio_provisioner.js: zaten önceki mimaride de çağrılmıyordu
 *     (media_assets/Postgres tek doğruluk kaynağı), burada da kullanılmıyor.
 */
const provisionFounder = async (fastify, fullData) => {
  const pgClient = await fastify.pg.connect();
  let createdUserId = null;
  const userName = fullData.identity.user_name;

  const history = {
    pg: false,
    mongo: false,
    redis: false
  };

  try {
    await pgClient.query('BEGIN');

    const { userId, shareholderId } = await pgProvisioner.create(pgClient, fullData);
    createdUserId = userId;
    history.pg = true;

    await mongoProvisioner.create(fastify.mongo.db, createdUserId, fullData);
    history.mongo = true;

    await redisProvisioner.create(fastify.redis, createdUserId, fullData);
    history.redis = true;

    await pgClient.query('COMMIT');
    console.log(`🚀 [GENESIS SUCCESS]: ${userName} (user_id=${createdUserId}, shareholder_id=${shareholderId}) ortak olarak aktifleştirildi.`);

    return { success: true, userId: createdUserId, shareholderId };

  } catch (err) {
    console.error(`🔥 [GENESIS FAILED]: ${err.message}. Geri sarma işlemi başlatılıyor...`);

    if (history.pg) await pgClient.query('ROLLBACK');
    if (history.redis) await redisProvisioner.rollback(fastify.redis, userName);
    if (history.mongo) await mongoProvisioner.rollback(fastify.mongo.db, createdUserId);

    throw err;
  } finally {
    pgClient.release();
  }
};

module.exports = provisionFounder;