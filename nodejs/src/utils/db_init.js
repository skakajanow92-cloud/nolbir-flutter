const fs = require('fs');
const path = require('path');
require('dotenv').config();

class DatabaseManager {
  constructor() {
    this.isInitialized = false;
    // Tek dosya yerine ARTIK klasör yolunu baz alıyoruz
    this.sqlScriptsPath = process.env.POSTGRESQL_SCRIPTS_PATH || 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/postgres';
  }

  async initialize(fastify) {
    if (this.isInitialized) return;

    const client = await fastify.pg.connect();

    try {
      console.log(`📡 Nolbir Sentinel: SQL script klasörü taranıyor: ${this.sqlScriptsPath}`);

      if (!fs.existsSync(this.sqlScriptsPath)) {
        throw new Error(`SQL script yolu bulunamadı: ${this.sqlScriptsPath}`);
      }

      // 1. Klasördeki tüm .sql dosyalarını al ve alfabetik sırala (01, 02, 03...)
      const sqlFiles = fs.readdirSync(this.sqlScriptsPath)
        .filter(file => file.endsWith('.sql'))
        .sort();

      if (sqlFiles.length === 0) {
        console.warn('⚠️ Sentinel DB: Klasörde uygulanacak SQL dosyası bulunamadı.');
        return;
      }

      console.log(`📦 Toplam ${sqlFiles.length} SQL dosyası sırayla işlenecek...`);

      // 2. İşlemi başlat (Hata durumunda ROLLBACK için)
      await client.query('BEGIN');

      for (const fileName of sqlFiles) {
        const filePath = path.join(this.sqlScriptsPath, fileName);
        const sqlContent = fs.readFileSync(filePath, 'utf8');

        // Regex ile sorguları parçala (Fonksiyon bloklarını korur)
        const sqlQueries = sqlContent
          .replace(/--.*$/gm, '') // Yorumları sil
          .split(/;(?=(?:[^$]*\$\$[^$]*\$\$)*[^$]*$)/)
          .map(query => query.trim())
          .filter(query => query.length > 5 && !/^(BEGIN|COMMIT|ROLLBACK)$/i.test(query));

        for (const query of sqlQueries) {
          try {
            await client.query(query);
          } catch (queryErr) {
            console.error(`❌ Hata Dosyası: ${fileName}`);
            console.error(`❌ Hata Sorgusu: ${query.substring(0, 100)}...`);
            throw queryErr;
          }
        }
        console.log(`✅ Uygulandı: ${fileName}`);
      }

      await client.query('COMMIT');
      this.isInitialized = true;
      console.log('🚀 Nolbir Sentinel DB: Tüm parçalı SQL şeması (Sentinel yapısı) başarıyla kuruldu.');

    } catch (err) {
      if (client) await client.query('ROLLBACK');
      console.error('❌ DB Manager Sentinel Başlatma Hatası:', err);
      throw err;
    } finally {
      try { await client.query('RESET search_path'); } catch (_) { /* yoksay */ }
      client.release();
    }
  }
}

module.exports = new DatabaseManager();