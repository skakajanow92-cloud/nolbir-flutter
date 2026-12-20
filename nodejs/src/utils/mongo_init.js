class MongoManager {
  constructor() {
    this.isInitialized = false;
  }

  // Koleksiyon + indeks mantığı tek yerde: services/mongo.js → fastify.docs.ensureSchema()
  async initialize(fastify) {
    if (this.isInitialized) return;
    if (!fastify.docs) throw new Error('fastify.docs yok: services/mongo.js db.js içinde kayıtlı olmalı');

    console.log('🍃 MongoDB koleksiyon ve indeks kontrolleri yapılıyor...');
    try {
      await fastify.docs.ensureSchema();
      this.isInitialized = true;
      console.log('🚀 MongoDB koleksiyonları ve indeksleri optimize edildi.');
    } catch (err) {
      console.error('❌ MongoDB başlatma hatası:', err);
      throw err;
    }
  }
}

module.exports = new MongoManager();