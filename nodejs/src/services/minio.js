'use strict';
/**
 * minio.js — nolbir için MinIO (S3) katmanı (tek dosya, tek nokta) — neo4j/mongo/redis/influx.js'in karşılığı
 *
 * Node.js tarafı dosya yüklemek, okumak, bağlantı üretmek ve taşımak için YALNIZCA fastify.files.* kullanır;
 * fastify.minio (ham istemci) ve db_repository.storage ile rastgele bucket'a yazmayın.
 *
 * İLKE (buckets.json "rules")
 *  - Bucket adları registry'dendir (enum_maps.json minio_bucket ile birebir); media_assets.minio_bucket SMALLINT kodu burayı gösterir.
 *    Registry'de olmayan bucket'a yazılamaz/okunamaz.
 *  - Yükleme HER ZAMAN önce media-quarantine'e düşer. Tarama temiz çıkınca (scan_result = SCAN_CLEAN) promote() ile hedef
 *    bucket'a taşınır; bulaşıksa karantinada kalır (lifecycle 7 gün sonra siler). Karantinadaki dosya kullanıcıya verilmez.
 *  - Object key: <ownerUserId>/<assetId>/<dosya>; HLS segmentleri media-hls altında <assetId>/<dosya>.
 *  - media_asset_storage_refs.bucket_name = registry adı, object_key = media_assets.minio_object_key, storage_backend = 'MINIO'.
 *    Taşımada media_assets.minio_bucket ve refs.bucket_name AYNI transaction'da güncellenir.
 *  - Postgres kaydı (media_assets) ile nesne birbirinden kopmaz: DB yazması başarısızsa yüklenen nesne silinir;
 *    taşımada önce kopyalanır, DB commit'ten sonra kaynak silinir (hata olursa artan kopya temizlenir).
 *  - Güvenlik taraması (hedef 6) ve transcode (hedef 7) ayrı worker'lardır (bu dosyada değil). Onlar scan_result'ı yazar,
 *    sonra promote() çağrılır; dosyayı okumaları için asset.getStream(id, { internal: true }) vardır.
 *
 * KULLANIM
 *   const filesPlugin = require('./minio');
 *   await app.register(filesPlugin, { pgPool: pool, minio: app.minio });
 *   const { assetId } = await app.files.asset.create({ ownerUserId, category, mimeTypeCode, contentType, fileName, body: part.file });
 *   await app.files.asset.promote(assetId, 'media-private');          // tarama temiz olduktan sonra
 *   const { url } = await app.files.asset.getUrl(assetId, { requesterUserId });
 *
 * Gerekli paketler: minio (v7.1+; copyObject için CopySourceOptions), pg
 */

const fs = require('fs');
const crypto = require('crypto');
const { Transform, pipeline } = require('stream');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  SCAN_CLEAN: 1,            // media_assets.scan_result: temiz (enum_maps ile eşleşmeli; 02_functions.sql c_scan_clean)
});

const DEFAULT_BUCKETS_PATH = 'C:/Users/User/Desktop/nolbir-flutter/shared/registry/minio/buckets.json';

// Kodun kullandığı bucket'lar (buckets.json ile birebir; başlangıçta doğrulanır)
const B = Object.freeze({
  quarantine: 'media-quarantine',
  private: 'media-private',
  public: 'media-public',
  hls: 'media-hls',
  thumbnails: 'media-thumbnails',
});

const CONTENT_TYPES = {
  '.m3u8': 'application/vnd.apple.mpegurl', '.ts': 'video/mp2t', '.m4s': 'video/iso.segment', '.mp4': 'video/mp4',
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.webp': 'image/webp', '.gif': 'image/gif',
  '.pdf': 'application/pdf', '.json': 'application/json', '.txt': 'text/plain',
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Rotalarda doğrudan HTTP yanıtına çevrilebilsin diye statusCode taşır
class FilesError extends Error {
  constructor(message, statusCode = 400) { super(message); this.name = 'FilesError'; this.statusCode = statusCode; }
}

/* ───────────────────────── Registry (buckets.json) ───────────────────────── */

function compileBuckets(raw) {
  const list = Array.isArray(raw) ? raw : raw.buckets;
  if (!Array.isArray(list)) throw new Error('buckets.json: "buckets" dizisi bulunamadı');
  const byName = new Map();
  const byCode = new Map();
  for (const b of list) {
    if (!/^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$/.test(b.name)) throw new Error(`buckets.json: geçersiz bucket adı: ${b.name}`);
    if (b.access !== 'private' && b.access !== 'public-read') throw new Error(`buckets.json: ${b.name} için geçersiz access: ${b.access}`);
    if (byName.has(b.name) || byCode.has(b.code)) throw new Error(`buckets.json: yinelenen ad/kod: ${b.name}/${b.code}`);
    const d = { code: Number(b.code), name: b.name, access: b.access, lifecycleDays: Number(b.lifecycleDays) || 0, description: b.description || '' };
    byName.set(d.name, d);
    byCode.set(d.code, d);
  }
  const missing = Object.values(B).filter((n) => !byName.has(n));
  if (missing.length > 0) throw new Error(`buckets.json'da eksik bucket'lar: ${missing.join(', ')}`);
  return { byName, byCode };
}

function loadBuckets(file) {
  return compileBuckets(JSON.parse(fs.readFileSync(file, 'utf8')));
}

/* ───────────────────────── Anahtar / dosya adı yardımcıları ───────────────────────── */

// Yol parçalarını atar, kontrol/özel karakterleri temizler; uzantı korunur
function safeFileName(name) {
  let s = String(name || '').replace(/\\/g, '/').split('/').pop();
  s = s.normalize('NFC').replace(/[\u0000-\u001f\u007f]/g, '').replace(/[^\p{L}\p{N}._ -]/gu, '_').replace(/\s+/g, '_').replace(/^\.+/, '');
  if (!s) throw new FilesError('Geçersiz dosya adı');
  return s.slice(-150);
}

function assertOwner(ownerUserId) {
  if (!Number.isInteger(Number(ownerUserId)) || Number(ownerUserId) <= 0) throw new FilesError('Geçersiz ownerUserId');
  return Number(ownerUserId);
}
function assertAssetId(assetId) {
  if (!UUID.test(String(assetId))) throw new FilesError('Geçersiz assetId');
  return String(assetId).toLowerCase();
}

/** <ownerUserId>/<assetId>/<dosya> */
const assetKey = (ownerUserId, assetId, fileName) => `${assertOwner(ownerUserId)}/${assertAssetId(assetId)}/${safeFileName(fileName)}`;
/** media-hls: <assetId>/<dosya> */
const hlsKey = (assetId, fileName) => `${assertAssetId(assetId)}/${safeFileName(fileName)}`;

function assertKey(key) {
  const k = String(key || '');
  if (!k || k.length > 1024 || k.startsWith('/') || k.includes('\\') || k.split('/').some((p) => p === '' || p === '.' || p === '..')) {
    throw new FilesError('Geçersiz object key');
  }
  return k;
}

const contentTypeFor = (fileName) => CONTENT_TYPES[(/\.[^.]+$/.exec(String(fileName)) || [''])[0].toLowerCase()] || 'application/octet-stream';

// Akışı boyut/sha256 için ölçer; sınır aşılırsa akışı hata ile keser
function meter(maxBytes) {
  const hash = crypto.createHash('sha256');
  let size = 0;
  const stream = new Transform({
    transform(chunk, _enc, cb) {
      size += chunk.length;
      if (maxBytes && size > maxBytes) return cb(new FilesError('Dosya boyutu sınırı aşıldı', 413));
      hash.update(chunk);
      return cb(null, chunk);
    },
  });
  return { stream, result: () => ({ size, sha256: hash.digest('hex') }) };
}

/* ───────────────────────── Ana fabrika ───────────────────────── */

function createFiles(options = {}) {
  const cfg = {
    registryPath: options.registryPath || process.env.MINIO_BUCKETS_PATH || DEFAULT_BUCKETS_PATH,
    pgSchema: options.pgSchema || 'nolbir_flutter',
    maxUploadBytes: Number(options.maxUploadBytes ?? process.env.MINIO_MAX_UPLOAD_BYTES) || 0,      // 0 = sınırsız
    allowedContentTypes: options.allowedContentTypes ? new Set(options.allowedContentTypes) : null,
    defaultExpiry: 3600,
    region: options.region || process.env.MINIO_REGION || undefined,
    useSSL: process.env.MINIO_USE_SSL === 'true',
  };
  if (!/^[a-z_][a-z0-9_]*$/i.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const client = options.minio || null;
  if (!client) throw new Error('minio: istemci gerekli (options.minio)');
  const Minio = () => options.Minio || require('minio');
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;

  const { byName, byCode } = options.registry ? compileBuckets(options.registry) : loadBuckets(cfg.registryPath);
  const bucketOf = (name) => {
    const b = byName.get(name);
    if (!b) throw new FilesError(`Bilinmeyen bucket: ${name}`, 400);
    return b;
  };

  // Presigned URL'ler dış dünyaya verilir: Docker içi host (örn. "minio") istemciden erişilemez.
  // MINIO_PUBLIC_ENDPOINT verilirse imza o host ile atılır (region sabit → sunucuya gitmeden imzalar).
  let signClient = options.signClient || null;
  const sign = () => {
    if (signClient) return signClient;
    if (process.env.MINIO_PUBLIC_ENDPOINT) {
      signClient = new (Minio().Client)({
        endPoint: process.env.MINIO_PUBLIC_ENDPOINT,
        port: parseInt(process.env.MINIO_PUBLIC_PORT || process.env.MINIO_PORT, 10),
        useSSL: (process.env.MINIO_PUBLIC_USE_SSL ?? process.env.MINIO_USE_SSL) === 'true',
        accessKey: process.env.MINIO_ACCESS_KEY,
        secretKey: process.env.MINIO_SECRET_KEY,
        region: cfg.region || 'us-east-1',
      });
    } else {
      signClient = client;
    }
    return signClient;
  };
  const publicBase = () => String(options.publicUrl || process.env.MINIO_PUBLIC_URL
    || `${cfg.useSSL ? 'https' : 'http'}://${process.env.MINIO_PUBLIC_ENDPOINT || process.env.MINIO_ENDPOINT}:${process.env.MINIO_PUBLIC_PORT || process.env.MINIO_PORT}`).replace(/\/+$/, '');
  const encodeKey = (key) => key.split('/').map(encodeURIComponent).join('/');
  const clampExpiry = (s) => Math.min(604_800, Math.max(1, Math.trunc(Number(s)) || cfg.defaultExpiry));   // S3 üst sınırı 7 gün

  /* ───────────── NESNE API (düşük seviye; bucket registry'den doğrulanır) ───────────── */

  const meta = (contentType, extra = {}) => {
    const m = { 'Content-Type': contentType || 'application/octet-stream' };
    for (const [k, v] of Object.entries(extra)) m[`X-Amz-Meta-${k}`] = String(v);
    return m;
  };

  /**
   * Buffer veya Readable (örn. @fastify/multipart dosyası) yükler. Boyut ve sha256 yüklenirken hesaplanır.
   * Dönüş: { bucket, key, size, sha256, etag }. Hata olursa yarım kalan nesne silinir.
   */
  async function put(bucket, key, body, o = {}) {
    const b = bucketOf(bucket);
    assertKey(key);
    const max = o.maxBytes ?? cfg.maxUploadBytes;
    const metaData = meta(o.contentType, o.meta);
    try {
      let info;
      let size;
      let sha256;
      if (Buffer.isBuffer(body)) {
        if (max && body.length > max) throw new FilesError('Dosya boyutu sınırı aşıldı', 413);
        size = body.length;
        sha256 = crypto.createHash('sha256').update(body).digest('hex');
        info = await client.putObject(b.name, key, body, size, metaData);
      } else if (body && typeof body.pipe === 'function') {
        const m = meter(max);
        pipeline(body, m.stream, () => { /* hata m.stream'e iletilir; putObject reddeder */ });
        info = await client.putObject(b.name, key, m.stream, o.size, metaData);
        if (body.truncated === true) throw new FilesError('Dosya boyutu sınırı aşıldı (kesildi)', 413);
        ({ size, sha256 } = m.result());
      } else {
        throw new FilesError('body Buffer veya Readable olmalı');
      }
      return { bucket: b.name, key, size, sha256, etag: info && info.etag };
    } catch (e) {
      await client.removeObject(b.name, key).catch(() => { });
      throw e;
    }
  }

  const getStream = (bucket, key) => client.getObject(bucketOf(bucket).name, assertKey(key));

  async function getBuffer(bucket, key, maxBytes = 25 * 1024 * 1024) {
    const stream = await getStream(bucket, key);
    const chunks = [];
    let n = 0;
    for await (const c of stream) {
      n += c.length;
      if (n > maxBytes) { stream.destroy(); throw new FilesError('Dosya okuma sınırı aşıldı', 413); }
      chunks.push(c);
    }
    return Buffer.concat(chunks);
  }

  const stat = (bucket, key) => client.statObject(bucketOf(bucket).name, assertKey(key));
  const remove = (bucket, key) => client.removeObject(bucketOf(bucket).name, assertKey(key));

  function list(bucket, prefix = '', limit = 1000) {
    const b = bucketOf(bucket);
    return new Promise((resolve, reject) => {
      const items = [];
      const s = client.listObjectsV2(b.name, prefix, true);
      s.on('data', (o) => { if (items.length < limit) items.push(o); });
      s.on('end', () => resolve(items));
      s.on('error', reject);
    });
  }

  async function removePrefix(bucket, prefix) {
    if (!prefix || !prefix.endsWith('/')) throw new FilesError('removePrefix için "/" ile biten önek gerekli');
    const items = await list(bucket, prefix, 100_000);
    if (items.length > 0) await client.removeObjects(bucketOf(bucket).name, items.map((o) => o.name));
    return items.length;
  }

  // Dış dünyaya zaman sınırlı okuma bağlantısı (private bucket'lar için). downloadName → indirme adı
  const presignedGet = (bucket, key, o = {}) => {
    const b = bucketOf(bucket);
    const headers = o.downloadName
      ? { 'response-content-disposition': `attachment; filename="${safeFileName(o.downloadName)}"` } : undefined;
    return sign().presignedGetObject(b.name, assertKey(key), clampExpiry(o.expirySeconds), headers);
  };

  // public-read bucket'larda kalıcı bağlantı (imzasız)
  function publicUrl(bucket, key) {
    const b = bucketOf(bucket);
    if (b.access !== 'public-read') throw new FilesError(`${b.name} herkese açık değil`, 403);
    return `${publicBase()}/${b.name}/${encodeKey(assertKey(key))}`;
  }

  /* ───────────── VARLIK (ASSET) API: nesne + media_assets + media_asset_storage_refs ───────────── */

  async function tx(fn) {
    if (!pg) throw new Error('bu işlem için pgPool gerekli');
    const c = await pg.connect();
    try {
      await c.query('BEGIN');
      const r = await fn(c);
      await c.query('COMMIT');
      return r;
    } catch (e) {
      try { await c.query('ROLLBACK'); } catch (_) { /* yoksay */ }
      throw e;
    } finally {
      c.release();
    }
  }

  const rowToAsset = (r) => {
    const bucket = byCode.get(Number(r.minio_bucket));
    const asset = {
      id: r.id,
      ownerUserId: r.owner_user_id,
      category: r.category,
      entityType: r.entity_type,
      entityId: r.entity_id,
      visibility: r.visibility,
      bucket: bucket ? bucket.name : null,
      bucketCode: Number(r.minio_bucket),
      objectKey: r.minio_object_key,
      thumbnailObjectKey: r.thumbnail_object_key,
      segmentCount: r.segment_count,
      segmentDurationSeconds: r.segment_duration_seconds,
      scanResult: r.scan_result,
      scannedAt: r.scanned_at,
      transcodingStatus: r.transcoding_status,
      mimeType: r.mime_type,
      contentType: r.content_type,
      fileSizeBytes: Number(r.file_size_bytes),
      checksumSha256: r.checksum_sha256,
      mediaStatus: r.media_status,
    };
    // Kural: refs.bucket_name / object_key, media_assets ile aynı olmalı
    if (r.bucket_name != null && (r.bucket_name !== asset.bucket || r.object_key !== r.minio_object_key)) {
      asset.refMismatch = true;
      log.warn?.({ assetId: r.id, assetBucket: asset.bucket, refBucket: r.bucket_name }, 'media_asset_storage_refs, media_assets ile uyuşmuyor');
    }
    return asset;
  };

  const SELECT_ASSET = `SELECT a.*, r.bucket_name, r.object_key, r.content_type, r.checksum_sha256
    FROM ${q('media_assets')} a LEFT JOIN ${q('media_asset_storage_refs')} r ON r.media_asset_id = a.id`;

  const asset = {
    /**
     * Dosyayı karantinaya yükler ve media_assets + media_asset_storage_refs kayıtlarını aynı transaction'da açar.
     * Kayıt eklenince outbox tarama/transcode worker'larını tetikler. DB hatasında nesne silinir.
     * Zorunlu: ownerUserId, category, mimeTypeCode (enum_maps), fileName, body. İsteğe bağlı: contentType, size,
     * entityType, entityId, visibility.
     */
    async create(o) {
      const ownerUserId = assertOwner(o.ownerUserId);
      if (o.category === undefined || o.category === null) throw new FilesError('category gerekli');
      if (o.mimeTypeCode === undefined || o.mimeTypeCode === null) throw new FilesError('mimeTypeCode gerekli');
      const contentType = o.contentType || contentTypeFor(o.fileName);
      if (cfg.allowedContentTypes && !cfg.allowedContentTypes.has(contentType)) throw new FilesError(`İzin verilmeyen dosya türü: ${contentType}`, 415);

      const assetId = crypto.randomUUID();
      const key = assetKey(ownerUserId, assetId, o.fileName);
      const quarantine = bucketOf(B.quarantine);
      const up = await put(quarantine.name, key, o.body, {
        contentType, size: o.size, meta: { 'asset-id': assetId, 'owner-user-id': ownerUserId },
      });

      try {
        await tx(async (c) => {
          const cols = ['id', 'owner_user_id', 'category', 'minio_bucket', 'minio_object_key', 'mime_type', 'file_size_bytes'];
          const vals = [assetId, ownerUserId, o.category, quarantine.code, key, o.mimeTypeCode, up.size];
          for (const [col, v] of [
            ['entity_type', o.entityType],
            ['entity_id', o.entityId],
            ['visibility', o.visibility],
            ['purpose', o.purpose],
          ]) {
            if (v !== undefined && v !== null) { cols.push(col); vals.push(v); }
          }
          await c.query(
            `INSERT INTO ${q('media_assets')} (${cols.join(', ')}) VALUES (${cols.map((_, i) => `$${i + 1}`).join(', ')})`, vals);
          await c.query(
            `INSERT INTO ${q('media_asset_storage_refs')} (media_asset_id, storage_backend, bucket_name, object_key, content_type, size_bytes, checksum_sha256)
             VALUES ($1, 'MINIO', $2, $3, $4, $5, $6)`,
            [assetId, quarantine.name, key, contentType, up.size, up.sha256]);
        });
      } catch (e) {
        await client.removeObject(quarantine.name, key).catch(() => { });
        throw e;
      }
      return { assetId, bucket: quarantine.name, key, size: up.size, sha256: up.sha256, contentType };
    },

    async get(assetId) {
      const r = await pg.query(`${SELECT_ASSET} WHERE a.id = $1`, [assertAssetId(assetId)]);
      return r.rows.length > 0 ? rowToAsset(r.rows[0]) : null;
    },

    /**
     * Karantinadan hedef bucket'a taşır. Yalnızca tarama TEMİZ ise. İdempotent: zaten hedefteyse bir şey yapmaz.
     * Sıra: kopyala → (DB: media_assets.minio_bucket + refs.bucket_name, tek transaction) → kaynağı sil.
     */
    async promote(assetId, targetBucket) {
      const id = assertAssetId(assetId);
      const dest = bucketOf(targetBucket);
      if (dest.name === B.quarantine) throw new FilesError('Karantinaya taşınamaz');
      const { CopySourceOptions, CopyDestinationOptions } = Minio();

      let moved = null;     // { src, key } — commit sonrası kaynak silinecek
      let copied = false;
      let key = null;
      try {
        const result = await tx(async (c) => {
          const r = await c.query(`SELECT minio_bucket, minio_object_key, scan_result FROM ${q('media_assets')} WHERE id = $1 FOR UPDATE`, [id]);
          if (r.rows.length === 0) throw new FilesError('Varlık bulunamadı', 404);
          const row = r.rows[0];
          const src = byCode.get(Number(row.minio_bucket));
          key = row.minio_object_key;
          if (!src) throw new FilesError(`Tanımsız bucket kodu: ${row.minio_bucket}`, 409);
          if (src.name === dest.name) return { moved: false, bucket: dest.name, key };
          if (src.name !== B.quarantine) throw new FilesError('Yalnızca karantinadaki dosya taşınır', 409);
          if (Number(row.scan_result) !== ENUM.SCAN_CLEAN) throw new FilesError('Tarama temiz değil: dosya taşınamaz', 409);

          await client.copyObject(
            new CopySourceOptions({ Bucket: src.name, Object: key }),
            new CopyDestinationOptions({ Bucket: dest.name, Object: key }));
          copied = true;
          await c.query(`UPDATE ${q('media_assets')} SET minio_bucket = $2, updated_at = CURRENT_TIMESTAMP WHERE id = $1`, [id, dest.code]);
          await c.query(`UPDATE ${q('media_asset_storage_refs')} SET bucket_name = $2 WHERE media_asset_id = $1`, [id, dest.name]);
          moved = { src: src.name, key };
          return { moved: true, bucket: dest.name, key };
        });
        if (moved) {
          // Kaynak silinemezse karantina lifecycle'ı (7 gün) temizler
          await client.removeObject(moved.src, moved.key).catch((e) => log.warn?.({ assetId: id, err: e.message }, 'karantina nesnesi silinemedi'));
        }
        return result;
      } catch (e) {
        // Kopyalandı ama DB commit edilemedi → artan kopyayı temizle (kaynak hâlâ yerinde, kayıt kaynağı gösteriyor)
        if (copied) await client.removeObject(dest.name, key).catch(() => { });
        throw e;
      }
    },

    /**
     * Okuma bağlantısı. Karantinadaki dosya verilmez. Varsayılan yetki: yalnızca sahibi (requesterUserId === ownerUserId);
     * options.canRead(asset, requesterUserId) ile değiştirilebilir. public-read bucket → kalıcı URL, private → presigned URL.
     */
    async getUrl(assetId, o = {}) {
      const a = await asset.get(assetId);
      if (!a) throw new FilesError('Varlık bulunamadı', 404);
      if (a.bucket === B.quarantine) throw new FilesError('Dosya henüz taranmadı / kullanıma açık değil', 423);
      const b = bucketOf(a.bucket);
      if (b.access === 'public-read') return { url: publicUrl(b.name, a.objectKey), public: true, asset: a };
      const allowed = options.canRead ? await options.canRead(a, o.requesterUserId) : (o.requesterUserId != null && Number(o.requesterUserId) === Number(a.ownerUserId));
      if (!allowed) throw new FilesError('Bu dosyaya erişim yetkiniz yok', 403);
      const url = await presignedGet(b.name, a.objectKey, { expirySeconds: o.expirySeconds, downloadName: o.downloadName });
      return { url, public: false, expiresIn: clampExpiry(o.expirySeconds), asset: a };
    },

    /**
     * Sunucu içi okuma (proxy / worker). internal:true → yetki ve karantina kontrolü atlanır (tarama worker'ı için);
     * değilse getUrl ile aynı kurallar uygulanır.
     */
    async getStream(assetId, o = {}) {
      const a = await asset.get(assetId);
      if (!a) throw new FilesError('Varlık bulunamadı', 404);
      if (!o.internal) {
        if (a.bucket === B.quarantine) throw new FilesError('Dosya henüz taranmadı / kullanıma açık değil', 423);
        const b = bucketOf(a.bucket);
        if (b.access !== 'public-read') {
          const allowed = options.canRead ? await options.canRead(a, o.requesterUserId) : (o.requesterUserId != null && Number(o.requesterUserId) === Number(a.ownerUserId));
          if (!allowed) throw new FilesError('Bu dosyaya erişim yetkiniz yok', 403);
        }
      }
      return { stream: await getStream(a.bucket, a.objectKey), asset: a };
    },

    /** media-thumbnails'e yükler; updateRow (varsayılan true) ise media_assets.thumbnail_object_key güncellenir. */
    async putThumbnail(assetId, fileName, body, o = {}) {
      const id = assertAssetId(assetId);
      let ownerUserId = o.ownerUserId;
      if (ownerUserId == null) {
        const r = await pg.query(`SELECT owner_user_id FROM ${q('media_assets')} WHERE id = $1`, [id]);
        if (r.rows.length === 0) throw new FilesError('Varlık bulunamadı', 404);
        ownerUserId = r.rows[0].owner_user_id;
      }
      // minio.js → putThumbnail içinde:
      const key = o.key || assetKey(ownerUserId, id, fileName);
      const up = await put(B.thumbnails, key, body, { contentType: o.contentType || contentTypeFor(fileName), meta: { 'asset-id': id } });
      if (o.updateRow !== false) {
        await pg.query(`UPDATE ${q('media_assets')} SET thumbnail_object_key = $2, updated_at = CURRENT_TIMESTAMP WHERE id = $1`, [id, key]);
      }
      return { ...up, url: publicUrl(B.thumbnails, key) };
    },

    /** media-hls altına segment/playlist yükler: <assetId>/<dosya> */
    putHls(assetId, fileName, body, o = {}) {
      return put(B.hls, hlsKey(assetId, fileName), body, { contentType: o.contentType || contentTypeFor(fileName), meta: { 'asset-id': assetId } });
    },
    getHlsStream: (assetId, fileName) => getStream(B.hls, hlsKey(assetId, fileName)),
    listHls: (assetId) => list(B.hls, `${assertAssetId(assetId)}/`),
    removeHls: (assetId) => removePrefix(B.hls, `${assertAssetId(assetId)}/`),
  };

  /* ───────────── Yaşam döngüsü ───────────── */

  // buckets.json → bucket'lar, erişim politikası ve lifecycle (idempotent). Yetki yoksa uyarır, devam eder.
  async function ensureBuckets() {
    const created = [];
    for (const b of byName.values()) {
      try {
        if (!(await client.bucketExists(b.name))) {
          await (cfg.region ? client.makeBucket(b.name, cfg.region) : client.makeBucket(b.name));
          created.push(b.name);
        }
        if (b.access === 'public-read') {
          await client.setBucketPolicy(b.name, JSON.stringify({
            Version: '2012-10-17',
            Statement: [{ Effect: 'Allow', Principal: { AWS: ['*'] }, Action: ['s3:GetObject'], Resource: [`arn:aws:s3:::${b.name}/*`] }],
          }));
        } else {
          await client.setBucketPolicy(b.name, '').catch(() => { });         // private: anonim politika kalmasın
        }
        if (b.lifecycleDays > 0) {
          await client.setBucketLifecycle(b.name, {
            Rule: [{ ID: `expire-after-${b.lifecycleDays}-days`, Status: 'Enabled', Filter: { Prefix: '' }, Expiration: { Days: b.lifecycleDays } }],
          });
        }
      } catch (e) {
        log.warn?.({ bucket: b.name, err: e.message }, 'minio bucket doğrulanamadı');
      }
    }
    return created;
  }

  async function init() {
    if (options.ensureBuckets !== false) await ensureBuckets();
  }

  async function health() {
    const buckets = {};
    for (const b of byName.values()) buckets[b.name] = await client.bucketExists(b.name).catch(() => false);
    return { ok: Object.values(buckets).every(Boolean), buckets };
  }

  async function close() { /* paylaşılan istemciyi (fastify.minio) biz kapatmayız */ }

  return {
    object: { put, getStream, getBuffer, stat, remove, list, removePrefix, presignedGet, publicUrl },
    asset,
    keys: { asset: assetKey, hls: hlsKey, safeFileName },
    init, ensureBuckets, health, close,
    buckets: byName, ENUM, B,
  };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function filesPlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const minio = opts.minio || fastify.minio || null;
  const files = createFiles({ ...opts, minio, pgPool, logger: fastify.log });
  await files.init();
  fastify.decorate('files', files);             // not: fastify.minio ham istemcidir; uygulama fastify.files kullanır
  fastify.addHook('onClose', async () => { await files.close(); });
}
filesPlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = filesPlugin;
module.exports.createFiles = createFiles;
module.exports.loadBuckets = loadBuckets;
module.exports.FilesError = FilesError;
module.exports.ENUM = ENUM;
module.exports.B = B;
