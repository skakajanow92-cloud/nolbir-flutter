// influx_init.js dosyasının ilk satırları:
const { InfluxDB } = require('@influxdata/influxdb-client');
const { BucketsAPI } = require('@influxdata/influxdb-client-apis');
const fs = require('fs');
require('dotenv').config();

class InfluxManager {
  async initialize(config) {
    const { url, token, org } = config;

    // 1. Client oluştur
    const client = new InfluxDB({ url, token });

    // 2. BucketsAPI'yi doğru şekilde instantiate et
    const bucketsApi = new BucketsAPI(client);

    const configPath = process.env.INFLUX_BUCKETS_PATH || process.env.INFLUXDB_PATH ||
      'C:/Users/User/Desktop/nolbir-flutter/shared/registry/influxdb/buckets.json';
    const { buckets: requiredBuckets } = JSON.parse(fs.readFileSync(configPath, 'utf8'));

    console.log('📊 InfluxDB Bucket yapılandırması kontrol ediliyor...');

    try {
      // 1. Önce Organizasyon bilgilerini alarak ID'yi bulalım
      const { OrgsAPI } = require('@influxdata/influxdb-client-apis');
      const orgsApi = new OrgsAPI(client);
      const organizations = await orgsApi.getOrgs({ org });

      if (!organizations.orgs || organizations.orgs.length === 0) {
        throw new Error(`Organizasyon bulunamadı: ${org}`);
      }
      const orgId = organizations.orgs[0].id;

      // 2. Bucket listesini kontrol et
      const bucketsResponse = await bucketsApi.getBuckets({ org });

      for (const bucketObj of requiredBuckets) {
        const bName = bucketObj.name; // Objenin içinden ismi alıyoruz
        const retentionPeriod = bucketObj.retention || '0s'; // Varsa saklama süresi

        // Mevcut bucket'lar içinde bu isimde biri var mı kontrol et
        const exists = bucketsResponse.buckets.find(b => b.name === bName);

        if (!exists) {
          console.log(`🚀 InfluxDB Bucket eksik: ${bName}. Oluşturuluyor...`);

          // Retention string'ini saniyeye çeviren basit bir yardımcı (örn: 30d -> saniye)
          const seconds = parseRetentionToSeconds(retentionPeriod);

          await bucketsApi.postBuckets({
            body: {
              orgID: orgId,
              name: bName,
              retentionRules: [{
                type: 'expire',
                everySeconds: seconds
              }]
            }
          });
          console.log(`✅ Bucket oluşturuldu: ${bName} (Saklama: ${retentionPeriod})`);
        }
      }

      // Yardımcı fonksiyon: '30d' gibi ifadeleri saniyeye çevirir
      function parseRetentionToSeconds(retention) {
        const value = parseInt(retention);
        const unit = retention.slice(-1).toLowerCase();
        if (isNaN(value)) return 0; // 0 = sonsuz sakla

        switch (unit) {
          case 'd': return value * 24 * 60 * 60; // Gün
          case 'h': return value * 60 * 60;      // Saat
          case 'm': return value * 60;           // Dakika
          case 's': return value;                // Saniye (0s = sonsuz)
          case 'w': return value * 7 * 24 * 60 * 60; // Hafta
          default: throw new Error(`Desteklenmeyen retention birimi: ${retention}`);
        }
      }
    } catch (err) {
      console.error("❌ InfluxDB Hatası:", err.message);
      throw err;
    }
  }
}


module.exports = new InfluxManager();