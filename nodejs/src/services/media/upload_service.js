// src/services/media/upload_service.js
//
// Medya yükleme + reel/photo/story/profile photo.
// `uploadAndPromote` bu serviste — diğer servisler `upload` nesnesi
// üzerinden çağırır (media_service.js orkestratörü paylaşır).

const crypto = require('crypto');
const { CAT, PURPOSE, ALLOWED_MIME, LIMITS, assertUserActive } = require('./helper');

function uploadService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    // Media yükleme — SADECE media-quarantine'e yükler, DB'ye yazar.
    // Scan ve promote işlemleri Python worker'lar tarafından yapılır:
    //   - media_scan  → ClamAV tarama → scan_result yazar → media_promote kuyruğuna atar
    //   - media_promote → scan temizse quarantine → public/private taşır
    // Node tarafında scan/promote YAPMA; aksi halde Python worker ile çakışır
    // (promote önceden yapılınca dosya quarantine'de bulunamaz → NoSuchKey).
    async function uploadAndPromote({
        ownerUserId, category, purpose, fileName, buffer, contentType, mimeTypeCode,
        entityType, entityId, visibility, maxBytes,
        // targetBucket parametresi artık KULLANILMIYOR (promote Python yapar);
        // backward compat için kabul edilir, yok sayılır.
    }) {
        // 1) Boyut kontrolü
        if (maxBytes && buffer.length > maxBytes) {
            throw Object.assign(
                new Error(`Dosya boyutu çok büyük (${(buffer.length / 1024 / 1024).toFixed(1)} MB > ${(maxBytes / 1024 / 1024).toFixed(0)} MB)`),
                { statusCode: 413, code: 'FILE_TOO_LARGE' });
        }

        // 2) Yükleme — dosya HER ZAMAN media-quarantine'e düşer
        const created = await files().asset.create({
            ownerUserId, category, mimeTypeCode, fileName, body: buffer,
            contentType, entityType, entityId, visibility, purpose,
        });

        // 3) DB'ye yazıldı mı doğrula
        const asset = await files().asset.get(created.assetId);
        if (!asset) {
            throw Object.assign(new Error('Media kaydı oluşturulamadı.'), { statusCode: 500 });
        }

        // 4) Scan ve promote Python worker'lara bırakıldı.
        //    scan_result, media_status, minio_bucket → Python media_scan/media_promote tarafından güncellenir.
        //    Python sunucusu kapalıysa dosya quarantine'de bekler; açıldığında otomatik işlenir.

        return created.assetId;
    }

    // ============================================================
    // REEL (dikey video)
    // ============================================================
    async function createReel({ userId, caption, visibility, file }) {
        await assertUserActive(pg(), userId);
        if (!file) throw Object.assign(new Error('Video zorunlu.'), { statusCode: 400 });
        const mimeCode = file.mimetype === 'video/mp4' ? 3 : (file.mimetype === 'video/webm' ? 7 : null);
        if (mimeCode === null || !ALLOWED_MIME[CAT.SOCIAL_REEL].has(mimeCode)) {
            throw Object.assign(new Error('Yalnızca MP4 veya WebM kabul edilir.'), { statusCode: 415, code: 'INVALID_MIME' });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // 1) Post kaydı
            const { rows: postRows } = await client.query(
                `INSERT INTO nolbir_flutter.social_posts
                    (author_user_id, post_type, caption, visibility, post_status, expires_at)
                 VALUES ($1, 0, $2, $3, 1, CURRENT_TIMESTAMP + INTERVAL '365 days')
                 RETURNING id`,
                [userId, caption || null, visibility ?? 0]
            );
            const postId = postRows[0].id;

            // 2) Media yükle
            const assetId = await uploadAndPromote({
                ownerUserId: userId, category: CAT.SOCIAL_REEL,
                purpose: PURPOSE.POST_MEDIA, fileName: file.fileName, buffer: file.buffer,
                contentType: file.mimetype, mimeTypeCode: mimeCode, targetBucket: 'media-public',
                entityType: 30, entityId: postId, visibility: 1,
                maxBytes: LIMITS.reelMaxBytes,
            });

            // 3) Bağla
            await client.query(
                `INSERT INTO nolbir_flutter.social_post_media (post_id, media_asset_id, media_role, sort_order)
                 VALUES ($1, $2, 0, 0)`,
                [postId, assetId]
            );

            await client.query('COMMIT');
            return { post_id: postId, media_asset_id: assetId };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // FOTOĞRAF POST (feed)
    // ============================================================
    async function createPhotoPost({ userId, caption, visibility, files: fileList }) {
        await assertUserActive(pg(), userId);
        if (!fileList || fileList.length === 0) {
            throw Object.assign(new Error('En az 1 fotoğraf zorunlu.'), { statusCode: 400 });
        }
        if (fileList.length > LIMITS.postMaxGallery) {
            throw Object.assign(new Error(`En fazla ${LIMITS.postMaxGallery} fotoğraf.`), { statusCode: 400, code: 'TOO_MANY_FILES' });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows: postRows } = await client.query(
                `INSERT INTO nolbir_flutter.social_posts
                    (author_user_id, post_type, caption, visibility, post_status, expires_at)
                 VALUES ($1, 1, $2, $3, 1, CURRENT_TIMESTAMP + INTERVAL '365 days')
                 RETURNING id`,
                [userId, caption || null, visibility ?? 0]
            );
            const postId = postRows[0].id;

            const assetIds = [];
            for (let i = 0; i < fileList.length; i++) {
                const file = fileList[i];
                const mimeCode = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2, 'image/gif': 5 }[file.mimetype];
                if (mimeCode === undefined) {
                    throw Object.assign(new Error(`Desteklenmeyen görsel: ${file.mimetype}`), { statusCode: 415, code: 'INVALID_MIME' });
                }
                const assetId = await uploadAndPromote({
                    ownerUserId: userId, category: CAT.SOCIAL_PHOTO_POST,
                    purpose: PURPOSE.POST_MEDIA, fileName: file.fileName, buffer: file.buffer,
                    contentType: file.mimetype, mimeTypeCode: mimeCode, targetBucket: 'media-public',
                    entityType: 30, entityId: postId, visibility: 1,
                    maxBytes: LIMITS.photoMaxBytes,
                });
                assetIds.push(assetId);
                await client.query(
                    `INSERT INTO nolbir_flutter.social_post_media (post_id, media_asset_id, media_role, sort_order)
                     VALUES ($1, $2, $3, $4)`,
                    [postId, assetId, i === 0 ? 0 : 1, i]
                );
            }
            await client.query('COMMIT');
            return { post_id: postId, media_asset_ids: assetIds };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // STORY (24 saat)
    // ============================================================
    async function createStory({ userId, caption, file }) {
        await assertUserActive(pg(), userId);
        if (!file) throw Object.assign(new Error('Medya zorunlu.'), { statusCode: 400 });

        const mimeMap = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2, 'image/gif': 5, 'video/mp4': 3, 'video/webm': 7 };
        const mimeCode = mimeMap[file.mimetype];
        if (mimeCode === undefined) {
            throw Object.assign(new Error('Desteklenmeyen format.'), { statusCode: 415, code: 'INVALID_MIME' });
        }

        // 1) story_id'yi ÖNCEDEN üret (media_asset'in entity_id'si bu olacak)
        const storyId = crypto.randomUUID();

        // 2) Medya yükle (media-assets INSERT + promote). Story henüz DB'de yok.
        //    media_assets.entity_type = 31 (SOCIAL_STORY), entity_id = storyId (henüz satır yok ama
        //    FK yok; entity_id sadece VARCHAR referans. DB'de story satırı story INSERT'te açılır.)
        const assetId = await uploadAndPromote({
            ownerUserId: userId, category: CAT.SOCIAL_STORY,
            purpose: PURPOSE.STORY_MEDIA, fileName: file.fileName, buffer: file.buffer,
            contentType: file.mimetype, mimeTypeCode: mimeCode, targetBucket: 'media-public',
            entityType: 31, entityId: storyId, visibility: 1,
            maxBytes: LIMITS.storyMaxBytes,
        });

        // 3) Story INSERT — media_asset_id artık hazır
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `INSERT INTO nolbir_flutter.social_stories
                        (id, author_user_id, media_asset_id, caption, story_status)
                     VALUES ($1, $2, $3, $4, 0)`,
                [storyId, userId, assetId, caption || null]
            );
            await client.query('COMMIT');
            return {
                story_id: storyId,
                media_asset_id: assetId,
                expires_at: new Date(Date.now() + 24 * 3600 * 1000).toISOString(),
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            // Story INSERT başarısız olursa medya yetim kalır → soft-delete et
            await pg().query(
                `UPDATE nolbir_flutter.media_assets
                     SET media_status = 3, deleted_at = CURRENT_TIMESTAMP,
                         purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days'
                     WHERE id = $1`,
                [assetId]
            ).catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // PROFİL FOTOĞRAFI
    // ============================================================
    async function setProfilePhoto({ userId, file }) {
        await assertUserActive(pg(), userId);
        if (!file) throw Object.assign(new Error('Fotoğraf zorunlu.'), { statusCode: 400 });
        const mimeMap = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 };
        const mimeCode = mimeMap[file.mimetype];
        if (mimeCode === undefined) {
            throw Object.assign(new Error('Yalnızca JPEG/PNG/WebP.'), { statusCode: 415, code: 'INVALID_MIME' });
        }

        const assetId = await uploadAndPromote({
            ownerUserId: userId, category: CAT.PROFILE_PHOTO,
            purpose: PURPOSE.PROFILE_AVATAR, fileName: file.fileName, buffer: file.buffer,
            contentType: file.mimetype, mimeTypeCode: mimeCode, targetBucket: 'media-public',
            entityType: 33, entityId: String(userId), visibility: 1,
            maxBytes: LIMITS.profilePhotoMaxBytes,
        });

        return { media_asset_id: assetId, verification_pending: true };
    }

    // ============================================================
    // SİLME (soft)
    // ============================================================
    async function deleteMediaAsset({ userId, assetId }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, owner_user_id, media_status FROM nolbir_flutter.media_assets
                 WHERE id = $1 FOR UPDATE`, [assetId]
            );
            if (!rows[0]) throw Object.assign(new Error('Medya bulunamadı.'), { statusCode: 404 });
            if (rows[0].owner_user_id !== userId) {
                throw Object.assign(new Error('Bu medya size ait değil.'), { statusCode: 403, code: 'NOT_OWNER' });
            }
            if (rows[0].media_status === 3 || rows[0].media_status === 4) {
                throw Object.assign(new Error('Medya zaten silinmiş.'), { statusCode: 409 });
            }
            await client.query(
                `UPDATE nolbir_flutter.media_assets
                 SET media_status = 3, deleted_at = CURRENT_TIMESTAMP,
                     purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days',
                     updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1`,
                [assetId]
            );
            await client.query('COMMIT');
            return { deleted: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    return {
        uploadAndPromote,
        createReel, createPhotoPost, createStory, setProfilePhoto, deleteMediaAsset,
    };
}

module.exports = uploadService;