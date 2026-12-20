/**
 * Nolbir Sentinel - MongoDB Provisioning Servisi (FOUNDER-ONLY)
 *
 * MİMARİ DEĞİŞİKLİK: worker_profile / worker_carts / worker_business_configs
 * TAMAMEN KALDIRILDI — genesis artık worker oluşturmuyor, dolayısıyla
 * worker'a özel Mongo koleksiyonlarına da hiç yazılmıyor. Sadece normal
 * kullanıcı profili (user_profiles) ve kullanıcı sepetleri (user_assets,
 * role: 'USER') kalıyor.
 */
const mongoProvisioner = {
  async create(db, userId, genesis) {
    const session = db.client.startSession();
    try {
      await session.withTransaction(async () => {

        // 1. Profil Kaydı (Tema, Dil, Bildirim)
        await db.collection('user_profiles').insertOne({
          userId,
          theme: genesis.layer_data.mongodb.user_profile.theme,
          language: genesis.layer_data.mongodb.user_profile.language,
          notification_channels: genesis.layer_data.mongodb.user_profile.notification_channels,
          updatedAt: new Date()
        }, { session });

        // 2. Kullanıcı Sepetleri (30 Modül)
        const assetEntries = Object.entries(genesis.layer_data.mongodb.user_profile.user_carts)
          .map(([appId, items]) => ({ userId, appId, role: 'USER', data: items, updatedAt: new Date() }));

        if (assetEntries.length > 0) {
          await db.collection('user_assets').insertMany(assetEntries, { session });
        }
      });
    } finally {
      await session.endSession();
    }
  },

  async rollback(db, userId) {
    await db.collection('user_profiles').deleteOne({ userId });
    await db.collection('user_assets').deleteMany({ userId });
    console.log(`🧹 MongoDB: ${userId} için oluşturulan veriler geri alındı.`);
  }
};

module.exports = mongoProvisioner;