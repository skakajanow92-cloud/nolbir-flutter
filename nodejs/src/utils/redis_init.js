const fs = require('fs');
require('dotenv').config();

class RedisManager {
  constructor() {
    this.isInitialized = false;
    const configPath = process.env.REDIS_KEYS_PATH || 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/redis/keys.json';

    try {
      const rawData = JSON.parse(fs.readFileSync(configPath, 'utf8'));
      this.version = rawData.version;
      this.rules = rawData.rules || [];
      this.keysRegistry = rawData.keys || [];
    } catch (err) {
      console.error('❌ Redis Keys Registry dosyası okunamadı:', err.message);
      throw err;
    }
  }

  async initialize(redisClient) {
    if (this.isInitialized) return;

    console.log('🚀 Redis bağlantısı, versiyon ve optimizasyon kontrolleri yapılıyor...');
    try {
      // 1. Bağlantı testi
      await redisClient.ping();

      // 2. Temel sistem durum anahtarlarını bas
      await redisClient.set('system:status', 'online');
      await redisClient.set('system:last_reboot', new Date().toISOString());

      // 3. Registry versiyonunu Redis'e bilgi amaçlı kaydedebiliriz (Opsiyonel ama takip için harikadır)
      if (this.version) {
        await redisClient.set('system:registry:redis:version', this.version.toString());
      }

      console.log(`✅ Redis başarıyla doğrulandı. Yüklenen Registry Sürümü: v${this.version || 1} (${this.keysRegistry.length} anahtar şablonu tanımlı).`);
      this.isInitialized = true;
    } catch (err) {
      console.error('❌ Redis Başlatma Hatası:', err.message);
      throw err;
    }
  }
}

module.exports = new RedisManager();