// src/services/db_repository.js
//
// Nolbir — Tek Merkezi Veri Erişim Katmanı (Universal CRUD & Soft-Delete Repository)
// -----------------------------------------------------------------------
//
// SOFT-DELETE KURALI: Aksi açıkça belirtilmedikçe (options.includeDeleted:
// true) HER okuma VE HER güncelleme, silinmiş (is_active=false) kayıtları
// görmezden gelir. find*/update*/updateWhere* fonksiyonları bu kuralda
// simetriktir — bir kayıt find* ile görünmüyorsa update* ile de
// değiştirilemez. Silinmiş bir kaydı bilerek güncellemek/geri getirmek
// istiyorsan options.includeDeleted: true geç ya da restore() kullan.

const { ObjectId } = require('@fastify/mongodb');
const { Point } = require('@influxdata/influxdb-client');

// SQL, Cypher ve Flux Injection saldırılarını önlemek için güvenli identifier sanitization
function sanitizeIdentifier(str) {
  if (typeof str !== 'string') return '';
  return str.replace(/[^a-zA-Z0-9_]/g, '');
}

function dbRepository(fastify) {

  // =====================================================================
  // 1. POSTGRESQL (İlişkisel) — Soft-Delete ve Restore Destekli SQL
  // =====================================================================
  // NOT (şema ön koşulu): create()/upsert() her satıra is_active/deleted_at
  // ekler. Bu repository'yi kullanan tabloların bu iki kolona sahip olması
  // gerekir (migration önceden çalıştırılmalı); aksi halde create() "column
  // does not exist" hatası verir.
  function buildWhere(where = {}, paramOffset = 0, includeDeleted = false) {
    const cleanWhere = { ...where };
    if (!includeDeleted && cleanWhere.is_active === undefined) {
      cleanWhere.is_active = true;
    }

    const keys = Object.keys(cleanWhere);
    if (keys.length === 0) return { text: '', values: [] };
    const clauses = keys.map((k, i) => `"${sanitizeIdentifier(k)}" = $${i + 1 + paramOffset}`);
    return { text: `WHERE ${clauses.join(' AND ')}`, values: Object.values(cleanWhere) };
  }

  const pg = {
    // CREATE
    async create(table, data) {
      const cleanTable = sanitizeIdentifier(table);
      const payload = { is_active: true, deleted_at: null, ...data };
      const keys = Object.keys(payload);
      const columns = keys.map(k => `"${sanitizeIdentifier(k)}"`).join(', ');
      const placeholders = keys.map((_, i) => `$${i + 1}`).join(', ');

      const { rows } = await fastify.pg.query(
        `INSERT INTO "${cleanTable}" (${columns}) VALUES (${placeholders}) RETURNING *`,
        Object.values(payload)
      );
      return rows[0];
    },

    async upsert(table, data, conflictColumn) {
      const cleanTable = sanitizeIdentifier(table);
      const cleanConflict = sanitizeIdentifier(conflictColumn);
      const payload = { is_active: true, deleted_at: null, ...data };
      const keys = Object.keys(payload);
      const columns = keys.map(k => `"${sanitizeIdentifier(k)}"`).join(', ');
      const placeholders = keys.map((_, i) => `$${i + 1}`).join(', ');

      const updateKeys = keys.filter(k => k !== conflictColumn);

      let onConflictClause = `ON CONFLICT ("${cleanConflict}") DO NOTHING`;
      if (updateKeys.length > 0) {
        const updateSet = updateKeys
          .map(k => `"${sanitizeIdentifier(k)}" = EXCLUDED."${sanitizeIdentifier(k)}"`)
          .join(', ');
        onConflictClause = `ON CONFLICT ("${cleanConflict}") DO UPDATE SET ${updateSet}`;
      }

      const { rows } = await fastify.pg.query(
        `INSERT INTO "${cleanTable}" (${columns}) VALUES (${placeholders}) ${onConflictClause} RETURNING *`,
        Object.values(payload)
      );
      return rows[0] || null;
    },

    // READ
    async findById(table, id, idColumn = 'id', options = {}) {
      const cleanTable = sanitizeIdentifier(table);
      const cleanIdColumn = sanitizeIdentifier(idColumn);
      const { includeDeleted = false } = options;

      let sql = `SELECT * FROM "${cleanTable}" WHERE "${cleanIdColumn}" = $1`;
      if (!includeDeleted) {
        sql += ` AND "is_active" = true`;
      }
      sql += ` LIMIT 1`;

      const { rows } = await fastify.pg.query(sql, [id]);
      return rows[0] || null;
    },

    async findOne(table, where = {}, options = {}) {
      const cleanTable = sanitizeIdentifier(table);
      const { includeDeleted = false } = options;
      const { text, values } = buildWhere(where, 0, includeDeleted);
      const { rows } = await fastify.pg.query(`SELECT * FROM "${cleanTable}" ${text} LIMIT 1`, values);
      return rows[0] || null;
    },

    async findMany(table, where = {}, options = {}) {
      const cleanTable = sanitizeIdentifier(table);
      const { limit = 50, offset = 0, orderBy = null, orderDir = 'DESC', includeDeleted = false } = options;
      const { text, values } = buildWhere(where, 0, includeDeleted);

      let sql = `SELECT * FROM "${cleanTable}" ${text}`;

      if (orderBy) {
        const cleanOrderBy = sanitizeIdentifier(orderBy);
        const cleanOrderDir = String(orderDir).toUpperCase() === 'ASC' ? 'ASC' : 'DESC';
        sql += ` ORDER BY "${cleanOrderBy}" ${cleanOrderDir}`;
      }

      const parsedLimit = Math.max(1, parseInt(limit, 10) || 50);
      const parsedOffset = Math.max(0, parseInt(offset, 10) || 0);

      sql += ` LIMIT ${parsedLimit} OFFSET ${parsedOffset}`;

      const { rows } = await fastify.pg.query(sql, values);
      return rows;
    },

    async count(table, where = {}, options = {}) {
      const cleanTable = sanitizeIdentifier(table);
      const { includeDeleted = false } = options;
      const { text, values } = buildWhere(where, 0, includeDeleted);
      const { rows } = await fastify.pg.query(`SELECT COUNT(*)::int AS count FROM "${cleanTable}" ${text}`, values);
      return rows[0].count;
    },

    // UPDATE
    // find* fonksiyonlarıyla simetrik: options.includeDeleted verilmedikçe
    // silinmiş (is_active=false) satırlar WHERE koşuluna dahil edilmez —
    // yani görünmeyen bir kayıt sessizce güncellenemez.
    async update(table, id, data, idColumn = 'id', options = {}) {
      const { includeDeleted = false } = options;
      const keys = Object.keys(data);
      if (keys.length === 0) return pg.findById(table, id, idColumn, { includeDeleted: true });

      const cleanTable = sanitizeIdentifier(table);
      const cleanIdColumn = sanitizeIdentifier(idColumn);
      const setClause = keys.map((k, i) => `"${sanitizeIdentifier(k)}" = $${i + 1}`).join(', ');

      let sql = `UPDATE "${cleanTable}" SET ${setClause} WHERE "${cleanIdColumn}" = $${keys.length + 1}`;
      if (!includeDeleted) sql += ` AND "is_active" = true`;
      sql += ` RETURNING *`;

      const { rows } = await fastify.pg.query(sql, [...Object.values(data), id]);
      return rows[0] || null;
    },

    async updateWhere(table, where, data, options = {}) {
      const { includeDeleted = false } = options;
      const dataKeys = Object.keys(data);
      if (dataKeys.length === 0) return [];

      const cleanTable = sanitizeIdentifier(table);
      const setClause = dataKeys.map((k, i) => `"${sanitizeIdentifier(k)}" = $${i + 1}`).join(', ');
      const { text, values: whereValues } = buildWhere(where, dataKeys.length, includeDeleted);
      const { rows } = await fastify.pg.query(
        `UPDATE "${cleanTable}" SET ${setClause} ${text} RETURNING *`,
        [...Object.values(data), ...whereValues]
      );
      return rows;
    },

    // SOFT DELETE & RESTORE (Mantıksal Silme ve Yeniden Aktifleştirme)
    // Bunlar bilinçli olarak includeDeleted:true ile çalışır — zaten silinmiş
    // bir kaydı tekrar softDelete etmek ya da geri getirmek (restore) hedefli
    // bir işlemdir, "görünürlük" filtresine tabi olmamalı.
    async softDelete(table, id, idColumn = 'id') {
      const cleanTable = sanitizeIdentifier(table);
      const cleanIdColumn = sanitizeIdentifier(idColumn);
      const { rows } = await fastify.pg.query(
        `UPDATE "${cleanTable}" SET "is_active" = false, "deleted_at" = NOW() WHERE "${cleanIdColumn}" = $1 RETURNING *`,
        [id]
      );
      return rows[0] || null;
    },

    async softDeleteWhere(table, where) {
      const cleanTable = sanitizeIdentifier(table);
      const { text, values } = buildWhere(where, 0, true);
      const { rows } = await fastify.pg.query(
        `UPDATE "${cleanTable}" SET "is_active" = false, "deleted_at" = NOW() ${text} RETURNING *`,
        values
      );
      return rows;
    },

    async restore(table, id, idColumn = 'id') {
      const cleanTable = sanitizeIdentifier(table);
      const cleanIdColumn = sanitizeIdentifier(idColumn);
      const { rows } = await fastify.pg.query(
        `UPDATE "${cleanTable}" SET "is_active" = true, "deleted_at" = NULL WHERE "${cleanIdColumn}" = $1 RETURNING *`,
        [id]
      );
      return rows[0] || null;
    },

    async restoreWhere(table, where) {
      const cleanTable = sanitizeIdentifier(table);
      const { text, values } = buildWhere(where, 0, true);
      const { rows } = await fastify.pg.query(
        `UPDATE "${cleanTable}" SET "is_active" = true, "deleted_at" = NULL ${text} RETURNING *`,
        values
      );
      return rows;
    },

    // HARD DELETE (Sert Silme - Sadece Çok Özel Durumlarda Kullanılmalıdır)
    async hardDelete(table, id, idColumn = 'id') {
      const cleanTable = sanitizeIdentifier(table);
      const cleanIdColumn = sanitizeIdentifier(idColumn);
      const { rowCount } = await fastify.pg.query(`DELETE FROM "${cleanTable}" WHERE "${cleanIdColumn}" = $1`, [id]);
      return rowCount > 0;
    },

    async hardDeleteWhere(table, where) {
      const cleanTable = sanitizeIdentifier(table);
      const { text, values } = buildWhere(where, 0, true);
      const { rowCount } = await fastify.pg.query(`DELETE FROM "${cleanTable}" ${text}`, values);
      return rowCount;
    }
  };

  // =====================================================================
  // 2. MONGODB (Doküman) — Soft-Delete ve Restore Destekli
  // =====================================================================
  const mongo = {
    async create(collection, data) {
      const doc = { is_active: true, deleted_at: null, ...data, created_at: new Date(), updated_at: new Date() };
      const result = await fastify.mongo.db.collection(collection).insertOne(doc);
      return { _id: result.insertedId, ...doc };
    },
    async findById(collection, id, options = {}) {
      if (!ObjectId.isValid(id)) return null;
      const { includeDeleted = false } = options;
      const query = { _id: new ObjectId(id) };
      if (!includeDeleted) query.is_active = true;
      return await fastify.mongo.db.collection(collection).findOne(query);
    },
    async findOne(collection, query = {}, options = {}) {
      const { includeDeleted = false } = options;
      const filter = { ...query };
      if (!includeDeleted && filter.is_active === undefined) filter.is_active = true;
      return await fastify.mongo.db.collection(collection).findOne(filter);
    },
    async findMany(collection, query = {}, options = {}) {
      const { limit = 20, skip = 0, sort = { created_at: -1 }, includeDeleted = false } = options;
      const filter = { ...query };
      if (!includeDeleted && filter.is_active === undefined) filter.is_active = true;

      return await fastify.mongo.db.collection(collection)
        .find(filter).sort(sort).skip(skip).limit(limit).toArray();
    },
    async count(collection, query = {}, options = {}) {
      const { includeDeleted = false } = options;
      const filter = { ...query };
      if (!includeDeleted && filter.is_active === undefined) filter.is_active = true;
      return await fastify.mongo.db.collection(collection).countDocuments(filter);
    },

    // UPDATE — find* ile simetrik: options.includeDeleted verilmedikçe
    // silinmiş dokümanlar filtreye dahil edilmez.
    async update(collection, id, data, options = {}) {
      if (!ObjectId.isValid(id)) return false;
      const { includeDeleted = false } = options;
      const filter = { _id: new ObjectId(id) };
      if (!includeDeleted) filter.is_active = true;

      const result = await fastify.mongo.db.collection(collection).updateOne(
        filter,
        { $set: { ...data, updated_at: new Date() } }
      );
      return result.modifiedCount > 0;
    },
    async updateWhere(collection, query, data, options = {}) {
      const { includeDeleted = false } = options;
      const filter = { ...query };
      if (!includeDeleted && filter.is_active === undefined) filter.is_active = true;

      const result = await fastify.mongo.db.collection(collection).updateMany(
        filter,
        { $set: { ...data, updated_at: new Date() } }
      );
      return result.modifiedCount;
    },
    // SOFT DELETE & RESTORE
    async softDelete(collection, id) {
      if (!ObjectId.isValid(id)) return false;
      const result = await fastify.mongo.db.collection(collection).updateOne(
        { _id: new ObjectId(id) },
        { $set: { is_active: false, deleted_at: new Date(), updated_at: new Date() } }
      );
      return result.modifiedCount > 0;
    },
    async softDeleteWhere(collection, query) {
      const result = await fastify.mongo.db.collection(collection).updateMany(
        query,
        { $set: { is_active: false, deleted_at: new Date(), updated_at: new Date() } }
      );
      return result.modifiedCount;
    },
    async restore(collection, id) {
      if (!ObjectId.isValid(id)) return false;
      const result = await fastify.mongo.db.collection(collection).updateOne(
        { _id: new ObjectId(id) },
        { $set: { is_active: true, deleted_at: null, updated_at: new Date() } }
      );
      return result.modifiedCount > 0;
    },
    async restoreWhere(collection, query) {
      const result = await fastify.mongo.db.collection(collection).updateMany(
        query,
        { $set: { is_active: true, deleted_at: null, updated_at: new Date() } }
      );
      return result.modifiedCount;
    },
    // HARD DELETE
    async hardDelete(collection, id) {
      if (!ObjectId.isValid(id)) return false;
      const result = await fastify.mongo.db.collection(collection).deleteOne({ _id: new ObjectId(id) });
      return result.deletedCount > 0;
    },
    async hardDeleteWhere(collection, query) {
      const result = await fastify.mongo.db.collection(collection).deleteMany(query);
      return result.deletedCount;
    }
  };

  // =====================================================================
  // 3. REDIS (Key-Value / Cache / Liste / Hash / Pub-Sub)
  // =====================================================================
  // NOT: create()/setHash() her zaman JSON.stringify uygular — value zaten
  // string olsa bile. Aksi halde "123", "true" gibi sayısal/boolean görünümlü
  // string'ler çıplak yazılır ve read() tarafında JSON.parse bunları
  // sessizce number/boolean'a çevirir (tip kayması). stringify + parse
  // simetrik kaldığı sürece bu sorun oluşmaz.
  const redis = {
    async create(key, value, ttlSeconds = null) {
      const str = JSON.stringify(value);
      return ttlSeconds
        ? await fastify.redis.set(key, str, 'EX', ttlSeconds)
        : await fastify.redis.set(key, str);
    },
    async read(key) {
      const data = await fastify.redis.get(key);
      if (data === null) return null;
      try { return JSON.parse(data); } catch { return data; }
    },
    async update(key, value, ttlSeconds = null) {
      return await redis.create(key, value, ttlSeconds);
    },
    async delete(key) {
      return await fastify.redis.del(key);
    },
    async pushList(key, value, maxLen = 50) {
      const pipeline = fastify.redis.pipeline();
      pipeline.lpush(key, JSON.stringify({ v: value, t: Date.now() }));
      pipeline.ltrim(key, 0, maxLen - 1);
      return await pipeline.exec();
    },
    async readList(key) {
      const data = await fastify.redis.lrange(key, 0, -1);
      return data.map(item => {
        try { return JSON.parse(item); } catch { return item; }
      });
    },
    async setHash(hashKey, field, value) {
      const str = JSON.stringify(value);
      return await fastify.redis.hset(hashKey, field, str);
    },
    async getHash(hashKey, field) {
      const data = await fastify.redis.hget(hashKey, field);
      if (!data) return null;
      try { return JSON.parse(data); } catch { return data; }
    },
    async increment(key) {
      return await fastify.redis.incr(key);
    },
    async publish(channel, payload) {
      return await fastify.redis.publish(channel, JSON.stringify({ ...payload, timestamp: Date.now() }));
    }
  };

  // =====================================================================
  // 4. INFLUXDB (Zaman-Serisi) — Append-Only Structure
  // =====================================================================
  let _writeApi = null;
  const getWriteApi = () => {
    if (!_writeApi) {
      if (!fastify.influx) throw new Error('Influx client henüz enjekte edilmemiş.');
      _writeApi = fastify.influx.getWriteApi(process.env.INFLUX_ORG, process.env.INFLUX_BUCKET, 'ns');
    }
    return _writeApi;
  };
  fastify.addHook('onClose', async () => { if (_writeApi) await _writeApi.close(); });

  const influx = {
    async create(measurement, tags = {}, fields = {}) {
      const api = getWriteApi();
      const point = new Point(measurement);
      Object.entries(tags).forEach(([k, v]) => point.tag(k, String(v)));
      Object.entries(fields).forEach(([k, v]) => {
        if (typeof v === 'number') point.floatField(k, v);
        else if (typeof v === 'boolean') point.booleanField(k, v);
        else point.stringField(k, String(v));
      });
      api.writePoint(point);
      await api.flush();
      return true;
    },
    async read(measurement, filters = {}) {
      const { tags = {}, hoursAgo = 24, limit = 100 } = filters;
      const queryApi = fastify.influx.getQueryApi(process.env.INFLUX_ORG);

      const cleanMeasurement = sanitizeIdentifier(measurement);
      let flux = `from(bucket: "${process.env.INFLUX_BUCKET}")
        |> range(start: -${parseInt(hoursAgo, 10) || 24}h)
        |> filter(fn: (r) => r["_measurement"] == "${cleanMeasurement}")`;

      Object.entries(tags).forEach(([k, v]) => {
        const cleanK = sanitizeIdentifier(k);
        const safeV = String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        flux += ` |> filter(fn: (r) => r["${cleanK}"] == "${safeV}")`;
      });
      flux += `
        |> pivot(rowKey:["_time"], columnKey: ["_field"], valueColumn: "_value")
        |> sort(columns: ["_time"], desc: true)
        |> limit(n: ${parseInt(limit, 10) || 100})`;
      return await queryApi.collectRows(flux);
    }
  };

  // =====================================================================
  // 5. NEO4J (Graf) — SALT OKUNUR
  // =====================================================================
  // Neo4j'ye yazma yok: Postgres'e pg.create/update/softDelete/restore/hardDelete
  // ile yaz, trigger → sync_outbox → sync worker grafı günceller.
  // Sorgular services/neo4j.js içindeki fastify.graph.read.* üzerinden yapılır.
  // Getter kullanıldı, çünkü fastify.graph repo oluşturulduğunda hazır olmayabilir.
  const graph = {
    get read() { return fastify.graph.read; },
    get sync() { return fastify.graph.sync; },
  };

  // =====================================================================
  // 6. MINIO (Nesne Depolama / S3)
  // =====================================================================
  const storage = {
    async create(bucket, fileName, fileBuffer, metaData = {}) {
      const exists = await fastify.minio.bucketExists(bucket).catch(() => false);
      if (!exists) await fastify.minio.makeBucket(bucket);
      await fastify.minio.putObject(bucket, fileName, fileBuffer, metaData);
      return { bucket, fileName };
    },
    async read(bucket, fileName, expirySeconds = 3600) {
      return await fastify.minio.presignedGetObject(bucket, fileName, expirySeconds);
    },
    async delete(bucket, fileName) {
      await fastify.minio.removeObject(bucket, fileName);
      return true;
    },
    async list(bucket, prefix = '') {
      return new Promise((resolve, reject) => {
        const items = [];
        const stream = fastify.minio.listObjectsV2(bucket, prefix, true);
        stream.on('data', obj => items.push(obj));
        stream.on('end', () => resolve(items));
        stream.on('error', reject);
      });
    }
  };

  // =====================================================================
  // 7. MQTT (IoT Cihaz İletişimi) — Memory Leak Önleme
  // =====================================================================
  const iotSubscriptions = new Map();

  // Fastify üzerinde tek bir global MQTT 'message' dinleyicisi yönlendirmesi.
  // Aynı topic'e ikinci kez read() çağrılırsa önceki callback sessizce
  // üzerine yazılır (Map.set) — birikmez, bilinçli tercih.
  if (fastify.mqtt && !fastify.mqtt._hasNolbirListener) {
    fastify.mqtt.on('message', (receivedTopic, message) => {
      const callback = iotSubscriptions.get(receivedTopic);
      if (callback) {
        callback(message.toString());
      }
    });
    fastify.mqtt._hasNolbirListener = true;
  }

  const iot = {
    create(topic, payload) {
      const message = typeof payload === 'object' ? JSON.stringify(payload) : String(payload);
      return new Promise((resolve, reject) => {
        fastify.mqtt.publish(topic, message, { qos: 1 }, (err) => (err ? reject(err) : resolve(true)));
      });
    },
    read(topic, callback) {
      iotSubscriptions.set(topic, callback);
      fastify.mqtt.subscribe(topic, (err) => {
        if (err) fastify.log.error(`[MQTT] ${topic} dinlenemiyor: ${err.message}`);
      });
    },
    delete(topic) {
      iotSubscriptions.delete(topic);
      return new Promise((resolve, reject) => {
        fastify.mqtt.unsubscribe(topic, (err) => (err ? reject(err) : resolve(true)));
      });
    }
  };

  // =====================================================================
  // 8. RABBITMQ (Kuyruk) — JSON Parse Hata Koruması
  // =====================================================================
  const queue = {
    publish: (e) => fastify.mq.publishEvent(e),
    consumeTarget: (t, h, o) => fastify.mq.consumeTarget(t, h, o),
    consumeWork: (w, h, o) => fastify.mq.consumeWork(w, h, o),
    peek: (q, n) => fastify.mq.peek(q, n),
    replay: (q, n) => fastify.mq.replay(q, n),
    stats: (q) => fastify.mq.stats(q),
  };

  return { pg, mongo, redis, influx, graph, storage, iot, queue };
}

module.exports = dbRepository;