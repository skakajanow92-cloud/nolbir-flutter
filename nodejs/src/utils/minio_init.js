const fs = require('fs');
const Minio = require('minio');
require('dotenv').config();

class MinioManager {
  constructor() {
    const configPath = process.env.MINIO_BUCKETS_PATH || process.env.MINIO_CONFIG_PATH ||
      'C:/Users/User/Desktop/nolbir-flutter/shared/registry/minio/buckets.json';

    // JSON'ı oku
    const rawData = JSON.parse(fs.readFileSync(configPath, 'utf8'));

    // Yeni yapıda bucket'lar "buckets" dizisinde nesne olarak tutuluyor.
    // Her bir objenin "name" alanını alarak eski uyumlu "requiredBuckets" dizisini üretiyoruz,
    // ya da doğrudan bucket nesnelerinin tamamını saklıyoruz.
    this.bucketsConfig = rawData.buckets || [];
    this.requiredBuckets = this.bucketsConfig.map(b => b.name);
  }

  async initialize(config) {
    try {
      const minioClient = new Minio.Client(config);
      const existingBuckets = await minioClient.listBuckets();
      const existingNames = existingBuckets.map(b => b.name);

      for (const bucketDef of this.bucketsConfig) {
        const bName = bucketDef.name;

        // 1. Bucket yoksa oluştur
        if (!existingNames.includes(bName)) {
          await minioClient.makeBucket(bName, 'us-east-1');
          console.log(`✅ MinIO: Bucket oluşturuldu -> ${bName} (${bucketDef.description || ''})`);
        } else {
          // Zaten varsa logla geç
          // console.log(`📦 MinIO: Bucket zaten mevcut -> ${bName}`);
        }

        // 2. Eğer public-read erişim gerekiyorsa ve istenirse burada politika ayarlanabilir, 
        // ancak notunuzdaki güvenlik kuralı gereği blanket public policy verilmiyor, 
        // presigned URL veya kontrollü erişim kullanılıyor.
      }

      console.log('🚀 MinIO bucket ve mimari optimizasyonları tamamlandı.');
      return minioClient;
    } catch (err) {
      console.error('❌ MinIO Başlatma Hatası:', err);
      throw err;
    }
  }
}

module.exports = new MinioManager();