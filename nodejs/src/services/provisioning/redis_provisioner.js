/**
 * Nolbir Sentinel - Redis Provisioning Servisi (FOUNDER-ONLY)
 *
 * MİMARİ DEĞİŞİKLİK: role_admin / admin_level / :perms seti TAMAMEN
 * KALDIRILDI — genesis artık admin oluşturmuyor. Sadece ortaklık kimliğini
 * yansıtan bir :meta hash'i ve kullanıcının modül kapsamını (:apps) ısıtıyor.
 */
const redisProvisioner = {
  async create(redisClient, userId, genesis) {
    const userName = genesis.identity.user_name;
    const { shareholder, modules, layer_data } = genesis;
    const prefix = `user:${userName}`;

    try {
      // 1. Kimlik/Ortaklık Meta Bilgisini Isıt (HSET)
      await redisClient.hset(`${prefix}:meta`, {
        id: userId,
        full_name: genesis.identity.full_name,
        role_shareholder: '1',
        board_member: shareholder.board_member ? '1' : '0',
        share_percentage: shareholder.share_percentage,
        priority: layer_data.redis.cache_priority
      });

      // 2. Modül Kapsamını Listele (SADD - Set)
      if (modules?.active_app_ids?.length) {
        await redisClient.sadd(`${prefix}:apps`, ...modules.active_app_ids);
      }

      // 3. Session TTL Ayarla
      await redisClient.expire(`${prefix}:meta`, layer_data.redis.session_timeout);

      console.log(`⚡ Redis: ${userName} ortaklık meta bilgisi ısıtıldı. (TTL: ${layer_data.redis.session_timeout}s)`);
      return true;
    } catch (err) {
      throw new Error(`Redis Provisioning Hatası: ${err.message}`);
    }
  },

  async rollback(redisClient, userName) {
    const prefix = `user:${userName}`;
    try {
      await redisClient.del(`${prefix}:meta`, `${prefix}:apps`);
      console.log(`🧹 Redis: ${userName} cache verileri temizlendi.`);
    } catch (err) {
      console.error("Redis Rollback Hatası:", err.message);
    }
  }
};

module.exports = redisProvisioner;