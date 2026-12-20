const fs = require('fs');

const SUPPORTED_VERSION = 2;

// schema.json "constraints" / "indexes" dizileri TAM Cypher cümleleridir.
// Çalıştırmadan önce yalnızca idempotent CREATE CONSTRAINT/INDEX ... IF NOT EXISTS
// kalıbına izin veriyoruz (dosyadan gelen metni körlemesine çalıştırmamak için).
const STATEMENT_PATTERN = /^CREATE\s+(CONSTRAINT|INDEX)\s+(\w+)\s+IF\s+NOT\s+EXISTS\s+FOR\s/i;

class Neo4jManager {
  constructor() {
    this.isInitialized = false;
    const configPath = process.env.NEO4J_CONFIG_PATH || 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/neo4j/schema.json';
    const config = JSON.parse(fs.readFileSync(configPath, 'utf8'));

    if (config.version !== SUPPORTED_VERSION) {
      throw new Error(`[neo4j] schema.json version=${config.version}; bu kod yalnızca version=${SUPPORTED_VERSION} destekliyor.`);
    }

    this.constraints = this._parse(config.constraints, 'CONSTRAINT', 'constraints');
    this.indexes = this._parse(config.indexes, 'INDEX', 'indexes');

    // nodes / relationships bölümleri senkron (sync) işçisinin eşleme tanımıdır;
    // şema kurulumuyla ilgisi yoktur, burada yüklenmez.
    this.nodes = config.nodes || {};
    this.relationships = config.relationships || {};
  }

  /** [{ name, cypher }] döner; biçim hatası ve tekrar eden isim varsa başlangıçta patlar. */
  _parse(list, expectedKind, field) {
    if (!Array.isArray(list)) throw new Error(`[neo4j] schema.json "${field}" bir dizi olmalı.`);
    const seen = new Set();
    return list.map((cypher, i) => {
      if (typeof cypher !== 'string') {
        throw new Error(`[neo4j] ${field}[${i}] tam Cypher cümlesi (string) olmalı; nesne biçimi desteklenmiyor.`);
      }
      const text = cypher.trim();
      const m = STATEMENT_PATTERN.exec(text);
      if (!m || m[1].toUpperCase() !== expectedKind) {
        throw new Error(`[neo4j] ${field}[${i}] geçersiz: "CREATE ${expectedKind} <ad> IF NOT EXISTS FOR ..." biçiminde olmalı → ${text.slice(0, 80)}`);
      }
      const name = m[2];
      if (seen.has(name)) throw new Error(`[neo4j] ${field} içinde tekrar eden ad: ${name}`);
      seen.add(name);
      return { name, cypher: text };
    });
  }

  async initialize(fastify) {
    if (this.isInitialized) return;

    console.log('🔮 Neo4j: JSON tabanlı şema yapılandırması başlıyor...');
    const session = fastify.neo4j.session();

    try {
      for (const c of this.constraints) await session.run(c.cypher);
      for (const i of this.indexes) await session.run(i.cypher);

      // Doğrulama: beklenen her ad gerçekten veritabanında mı?
      const names = async (query) => (await session.run(query)).records.map((r) => r.get('name'));
      const haveConstraints = new Set(await names('SHOW CONSTRAINTS YIELD name'));
      const haveIndexes = new Set(await names('SHOW INDEXES YIELD name'));

      const missing = [
        ...this.constraints.filter((c) => !haveConstraints.has(c.name)).map((c) => `constraint:${c.name}`),
        ...this.indexes.filter((i) => !haveIndexes.has(i.name)).map((i) => `index:${i.name}`),
      ];
      if (missing.length > 0) throw new Error(`Oluşturulamayan şema öğeleri: ${missing.join(', ')}`);

      this.isInitialized = true;
      console.log(`✅ Neo4j: ${this.constraints.length} kısıtlama ve ${this.indexes.length} indeks doğrulandı.`);
    } catch (err) {
      console.error('❌ Neo4j Şema Hatası:', err.message);
      throw err;
    } finally {
      await session.close();
    }
  }
}

module.exports = new Neo4jManager();