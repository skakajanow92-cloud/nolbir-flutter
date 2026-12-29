// src/services/media/gallery_service.js
//
// Dating gallery: slot yönetimi, sıralama, primary foto.

const { CAT, PURPOSE, LIMITS, assertUserActive } = require('./helper');

function galleryService(fastify, upload) {
    const pg = () => fastify.pg;

    // ============================================================
    // DATING GALLERY (Tinder tarzı, 10 foto, sıralanabilir)
    // ============================================================
    // Kurallar:
    //   - En fazla 10 aktif slot (slot_status=0)
    //   - Yeni foto eklendiğinde slot_no otomatik atanır (1-10 arası boş)
    //   - 10 slot dolduysa, yeni yükleme REDDEDİLİR (önce bir slot silinmeli/değiştirilmeli)
    //   - Her kullanıcının en fazla 1 "primary" (ana) fotoğrafı olabilir
    //   - Sıralama sort_order ile (drag & drop)

    // Otomatik slot_no ata (1-10 arası boş)
    function nextAvailableSlot(existingSlots) {
        const used = new Set(existingSlots);
        for (let i = 1; i <= LIMITS.galleryMaxPhotos; i++) {
            if (!used.has(i)) return i;
        }
        return null;  // slot yok
    }

    async function addGalleryPhoto({ userId, file, caption }) {
        await assertUserActive(pg(), userId);
        if (!file) throw Object.assign(new Error('Fotoğraf zorunlu.'), { statusCode: 400 });

        const mimeMap = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 };
        const mimeCode = mimeMap[file.mimetype];
        if (mimeCode === undefined) {
            throw Object.assign(new Error('Yalnızca JPEG/PNG/WebP.'), { statusCode: 415, code: 'INVALID_MIME' });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // 1) Mevcut slotları al (kilit)
            const { rows: slots } = await client.query(
                `SELECT slot_no FROM nolbir_flutter.user_gallery_photos
                 WHERE user_id = $1 AND slot_status = 0
                 ORDER BY slot_no
                 FOR UPDATE`,
                [userId]
            );
            if (slots.length >= LIMITS.galleryMaxPhotos) {
                throw Object.assign(
                    new Error(`Galeride en fazla ${LIMITS.galleryMaxPhotos} foto olabilir. Önce bir fotoğrafı silin veya değiştirin.`),
                    { statusCode: 409, code: 'GALLERY_FULL' });
            }

            const slotNo = nextAvailableSlot(slots.map((s) => s.slot_no));
            if (slotNo === null) {
                throw Object.assign(new Error('Boş slot bulunamadı.'), { statusCode: 409, code: 'NO_SLOT' });
            }

            // 2) Media yükle (quarantine → Python worker'lar scan/promote yapar)
            const assetId = await upload.uploadAndPromote({
                ownerUserId: userId, category: CAT.DATING_GALLERY,
                purpose: PURPOSE.DATING_GALLERY_PHOTO,
                fileName: file.fileName, buffer: file.buffer,
                contentType: file.mimetype, mimeTypeCode: mimeCode,
                entityType: 34, entityId: String(userId),
                visibility: 1,
                maxBytes: LIMITS.galleryPhotoMaxBytes,
            });

            // 3) Galeri slotuna ekle
            const { rows: galleryRows } = await client.query(
                `INSERT INTO nolbir_flutter.user_gallery_photos
                    (user_id, media_asset_id, slot_no, slot_status, caption, is_primary, sort_order)
                 VALUES ($1, $2, $3, 0, $4, false, $3)
                 RETURNING id, slot_no, created_at`,
                [userId, assetId, slotNo, caption || null]
            );

            // 4) Eğer ilk fotografi ise otomatik primary yap
            if (slots.length === 0) {
                await client.query(
                    `UPDATE nolbir_flutter.user_gallery_photos
                     SET is_primary = true WHERE id = $1`,
                    [galleryRows[0].id]
                );
                galleryRows[0].is_primary = true;
            }

            await client.query('COMMIT');
            return {
                gallery_photo_id: galleryRows[0].id,
                slot_no: slotNo,
                media_asset_id: assetId,
                is_primary: galleryRows[0].is_primary || slots.length === 0,
                total_slots_used: slots.length + 1,
                max_slots: LIMITS.galleryMaxPhotos,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Belirli slot'taki fotoğrafı sil (slot'u boşalt)
    async function removeGalleryPhoto({ userId, galleryPhotoId }) {
        await assertUserActive(pg(), userId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT id, media_asset_id, is_primary
                 FROM nolbir_flutter.user_gallery_photos
                 WHERE id = $1 AND user_id = $2 AND slot_status = 0
                 FOR UPDATE`,
                [galleryPhotoId, userId]
            );
            if (!rows[0]) {
                throw Object.assign(new Error('Galeri fotoğrafı bulunamadı.'), { statusCode: 404 });
            }

            const wasPrimary = rows[0].is_primary;

            // Slot'u boşalt (soft-delete)
            await client.query(
                `UPDATE nolbir_flutter.user_gallery_photos
                 SET slot_status = 2, updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1`,
                [galleryPhotoId]
            );

            // Media asset'i de soft-delete et
            await client.query(
                `UPDATE nolbir_flutter.media_assets
                 SET media_status = 3, deleted_at = CURRENT_TIMESTAMP,
                     purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days',
                     updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1`,
                [rows[0].media_asset_id]
            );

            // Primary silindiyse, en düşük slot_no'lu aktif fotoğrafı primary yap
            if (wasPrimary) {
                await client.query(
                    `UPDATE nolbir_flutter.user_gallery_photos
                     SET is_primary = true, updated_at = CURRENT_TIMESTAMP
                     WHERE id = (
                         SELECT id FROM nolbir_flutter.user_gallery_photos
                         WHERE user_id = $1 AND slot_status = 0
                         ORDER BY sort_order, slot_no LIMIT 1
                     )`,
                    [userId]
                );
            }

            await client.query('COMMIT');
            return { deleted: true, was_primary: wasPrimary };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Slot'taki fotoğrafı değiştir (mevcut slot'a yeni media yükle, eskiyi sil)
    async function replaceGalleryPhoto({ userId, galleryPhotoId, file, caption }) {
        await assertUserActive(pg(), userId);
        if (!file) throw Object.assign(new Error('Yeni fotoğraf zorunlu.'), { statusCode: 400 });

        const mimeMap = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 };
        const mimeCode = mimeMap[file.mimetype];
        if (mimeCode === undefined) {
            throw Object.assign(new Error('Yalnızca JPEG/PNG/WebP.'), { statusCode: 415, code: 'INVALID_MIME' });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT id, media_asset_id, slot_no, is_primary
                 FROM nolbir_flutter.user_gallery_photos
                 WHERE id = $1 AND user_id = $2 AND slot_status = 0
                 FOR UPDATE`,
                [galleryPhotoId, userId]
            );
            if (!rows[0]) {
                throw Object.assign(new Error('Galeri fotoğrafı bulunamadı.'), { statusCode: 404 });
            }

            const oldMediaId = rows[0].media_asset_id;
            const slotNo = rows[0].slot_no;
            const wasPrimary = rows[0].is_primary;

            // 1) Yeni media yükle
            const newAssetId = await upload.uploadAndPromote({
                ownerUserId: userId, category: CAT.DATING_GALLERY,
                purpose: PURPOSE.DATING_GALLERY_PHOTO,
                fileName: file.fileName, buffer: file.buffer,
                contentType: file.mimetype, mimeTypeCode: mimeCode,
                entityType: 34, entityId: String(userId),
                visibility: 1,
                maxBytes: LIMITS.galleryPhotoMaxBytes,
            });

            // 2) Slot'u yeni asset ile güncelle
            await client.query(
                `UPDATE nolbir_flutter.user_gallery_photos
                 SET media_asset_id = $1, caption = COALESCE($2, caption), updated_at = CURRENT_TIMESTAMP
                 WHERE id = $3`,
                [newAssetId, caption || null, galleryPhotoId]
            );

            // 3) Eski asset'i soft-delete
            await client.query(
                `UPDATE nolbir_flutter.media_assets
                 SET media_status = 3, deleted_at = CURRENT_TIMESTAMP,
                     purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days',
                     updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1`,
                [oldMediaId]
            );

            await client.query('COMMIT');
            return {
                gallery_photo_id: galleryPhotoId,
                slot_no: slotNo,
                old_media_asset_id: oldMediaId,
                new_media_asset_id: newAssetId,
                is_primary: wasPrimary,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Sıralamayı değiştir (drag & drop)
    async function reorderGalleryPhotos({ userId, orderedIds }) {
        await assertUserActive(pg(), userId);
        if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
            throw Object.assign(new Error('Sıralama için en az bir id.'), { statusCode: 400 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Doğrulama: tüm id'ler bu kullanıcıya ait ve aktif mi
            const { rows: owned } = await client.query(
                `SELECT id FROM nolbir_flutter.user_gallery_photos
                 WHERE id = ANY($1::uuid[]) AND user_id = $2 AND slot_status = 0`,
                [orderedIds, userId]
            );
            if (owned.length !== orderedIds.length) {
                throw Object.assign(new Error('Bazı fotoğraflar bulunamadı veya size ait değil.'), { statusCode: 400 });
            }

            for (let i = 0; i < orderedIds.length; i++) {
                await client.query(
                    `UPDATE nolbir_flutter.user_gallery_photos
                     SET sort_order = $1, updated_at = CURRENT_TIMESTAMP
                     WHERE id = $2 AND user_id = $3`,
                    [i, orderedIds[i], userId]
                );
            }

            await client.query('COMMIT');
            return { reordered: orderedIds.length };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Ana fotoğrafı değiştir
    async function setPrimaryGalleryPhoto({ userId, galleryPhotoId }) {
        await assertUserActive(pg(), userId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Eski primary'yi kaldır
            await client.query(
                `UPDATE nolbir_flutter.user_gallery_photos
                 SET is_primary = false, updated_at = CURRENT_TIMESTAMP
                 WHERE user_id = $1 AND is_primary`,
                [userId]
            );

            // Yeni primary'yi ata
            const { rows } = await client.query(
                `UPDATE nolbir_flutter.user_gallery_photos
                 SET is_primary = true, updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1 AND user_id = $2 AND slot_status = 0
                 RETURNING id, slot_no`,
                [galleryPhotoId, userId]
            );
            if (!rows[0]) {
                throw Object.assign(new Error('Galeri fotoğrafı bulunamadı.'), { statusCode: 404 });
            }

            await client.query('COMMIT');
            return { gallery_photo_id: rows[0].id, slot_no: rows[0].slot_no, is_primary: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcının galerisini listele
    async function getGallery({ userId }) {
        const { rows } = await pg().query(
            `SELECT g.id, g.slot_no, g.caption, g.is_primary, g.sort_order,
                    g.media_asset_id, ma.minio_bucket, ma.minio_object_key,
                    ma.scan_result, ma.media_status, ma.transcoding_status,
                    ma.thumbnail_object_key, g.created_at
             FROM nolbir_flutter.user_gallery_photos g
             JOIN nolbir_flutter.media_assets ma ON ma.id = g.media_asset_id
             WHERE g.user_id = $1 AND g.slot_status = 0 AND ma.media_status IN (0, 1)
             ORDER BY g.sort_order, g.slot_no`,
            [userId]
        );
        return {
            photos: rows.map((r) => ({
                id: r.id,
                slot_no: Number(r.slot_no),
                caption: r.caption,
                is_primary: r.is_primary,
                media_asset_id: r.media_asset_id,
                ready: Number(r.scan_result) === 1 && Number(r.media_status) === 1,
                thumbnail_key: r.thumbnail_object_key,
                created_at: r.created_at,
            })),
            total: rows.length,
            max_slots: LIMITS.galleryMaxPhotos,
        };
    }

    return {
        addGalleryPhoto,
        removeGalleryPhoto,
        replaceGalleryPhoto,
        reorderGalleryPhotos,
        setPrimaryGalleryPhoto,
        getGallery,
    };
}

module.exports = galleryService;