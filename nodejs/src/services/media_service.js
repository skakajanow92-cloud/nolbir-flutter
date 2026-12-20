// src/services/media_service.js
//
// Bireysel kullanıcı medya paylaşımı — sosyal medya, DM, ikinci el, profil fotoğrafı.
// Tüm yüklemeler fastify.files.asset.create üzerinden media-quarantine'e düşer.
// Scan ve promote Python worker'ların işidir (work.media_scan / work.media_promote);
// Node tarafı SADECE yükleme + DB kaydı yapar.

const crypto = require('crypto');

// Kategori kodları (enum_maps.media_category)
const CAT = {
    IDENTITY_DOCUMENT: 0,
    LISTING_MEDIA: 10,
    SOCIAL_REEL: 20,
    SOCIAL_PHOTO_POST: 21,
    SOCIAL_STORY: 22,
    PROFILE_PHOTO: 23,
    DIRECT_MESSAGE: 24,
    SECOND_HAND_LISTING_MEDIA: 25,
    DATING_GALLERY: 26,
    CHANNEL_VIDEO: 27,
};

// Amaç kodları (enum_maps.media_purpose)
const PURPOSE = {
    POST_MEDIA: 0,
    STORY_MEDIA: 1,
    DM_ATTACHMENT: 2,
    PROFILE_AVATAR: 3,
    LISTING_COVER: 4,
    LISTING_GALLERY: 5,
    LISTING_VIDEO: 6,
    LISTING_DOCUMENT: 7,
    DATING_GALLERY_PHOTO: 8,
    CHANNEL_VIDEO_CONTENT: 9,
};

// Kategori başına izin verilen mime türleri (enum_maps.mime_type)
const ALLOWED_MIME = {
    // image/jpeg=0, image/png=1, image/webp=2, video/mp4=3, application/pdf=4, image/gif=5,
    // audio/mpeg=6, video/webm=7, application/zip=8, text/csv=9, docx=10
    [CAT.SOCIAL_REEL]: new Set([3, 7]),                                  // video
    [CAT.SOCIAL_PHOTO_POST]: new Set([0, 1, 2, 5]),                      // image
    [CAT.SOCIAL_STORY]: new Set([0, 1, 2, 3, 5, 7]),                     // image+video
    [CAT.PROFILE_PHOTO]: new Set([0, 1, 2]),                             // image
    [CAT.DIRECT_MESSAGE]: new Set([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),   // hepsi
    [CAT.SECOND_HAND_LISTING_MEDIA]: new Set([0, 1, 2, 3, 4, 5, 7]),     // image+video+pdf
};

const LIMITS = {
    reelMaxBytes: 500 * 1024 * 1024,       // 500 MB
    reelMaxDurationSeconds: 180,           // 3 dk
    photoMaxBytes: 15 * 1024 * 1024,       // 15 MB
    storyMaxBytes: 100 * 1024 * 1024,      // 100 MB
    storyMaxDurationSeconds: 60,           // 60 sn
    profilePhotoMaxBytes: 5 * 1024 * 1024, // 5 MB
    dmMaxBytes: 100 * 1024 * 1024,         // 100 MB
    listingImageMaxBytes: 15 * 1024 * 1024,// 15 MB
    listingVideoMaxBytes: 200 * 1024 * 1024,// 200 MB
    listingMaxImages: 10,
    listingMaxVideos: 1,
    postMaxGallery: 10,
    galleryMaxPhotos: 10,
    galleryPhotoMaxBytes: 10 * 1024 * 1024,
    channelVideoMaxBytes: 2 * 1024 * 1024 * 1024,   // 2 GB
    channelMaxVideos: 1000,                         // keyfi
    channelMaxPlaylists: 100,
};

function mediaService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    async function assertUserActive(userId) {
        const { rows } = await pg().query(
            `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
    }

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
        await assertUserActive(userId);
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
        await assertUserActive(userId);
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
        await assertUserActive(userId);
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
        await assertUserActive(userId);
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
    // DM DOSYA
    // ============================================================
    // threadType: 0=GENERAL, 1=LISTING_NEGOTIATION, 2=COLD_DM, 3=FRIEND_DM
    async function sendDirectMessage({
        senderUserId, recipientUserId, messageText, file,
        threadType = 0, relatedListingId = null,
    }) {
        await assertUserActive(senderUserId);
        await assertUserActive(recipientUserId);
        if (senderUserId === recipientUserId) {
            throw Object.assign(new Error('Kendinize mesaj gönderemezsiniz.'), { statusCode: 400 });
        }
        if (!messageText && !file) {
            throw Object.assign(new Error('Mesaj veya dosya zorunlu.'), { statusCode: 400 });
        }

        let messageType = 0;
        let assetId = null;

        if (file) {
            const mimeMap = {
                'image/jpeg': [2, 0], 'image/png': [2, 1], 'image/webp': [2, 2], 'image/gif': [2, 5],
                'video/mp4': [3, 3], 'video/webm': [3, 7],
                'audio/mpeg': [4, 6],
                'application/pdf': [1, 4],
                'application/zip': [1, 8],
                'text/csv': [1, 9],
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document': [1, 10],
            };
            const mapped = mimeMap[file.mimetype];
            if (!mapped) {
                throw Object.assign(new Error(`Desteklenmeyen dosya türü: ${file.mimetype}`), { statusCode: 415 });
            }
            messageType = mapped[0];
            const mimeCode = mapped[1];

            // media_asset yükle (thread_id henüz yok → entity_id NULL)
            const created = await files().asset.create({
                ownerUserId: senderUserId, category: CAT.DIRECT_MESSAGE,
                mimeTypeCode: mimeCode, fileName: file.fileName, body: file.buffer,
                contentType: file.mimetype, visibility: 0, purpose: PURPOSE.DM_ATTACHMENT,
            });
            assetId = created.assetId;
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT * FROM nolbir_flutter.fn_send_dm_message($1, $2, $3, $4, $5, $6, $7)`,
                [senderUserId, recipientUserId, threadType, messageType,
                    messageText || null, assetId, relatedListingId]
            );
            // CALL OUT params → rows[0].o_thread_id, rows[0].o_message_id
            const { o_thread_id, o_message_id } = rows[0];
            await client.query('COMMIT');

            return {
                thread_id: o_thread_id,
                message_id: o_message_id,
                message_type: messageType,
                media_asset_id: assetId,
                thread_type: threadType,
                related_listing_id: relatedListingId,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // İKİNCİ EL İLAN
    // ============================================================
    async function createSecondHandListing({ userId, fields, files: fileList }) {
        await assertUserActive(userId);

        const {
            title, description, category_code, country_code, price, currency,
            item_condition, location_city, location_lat, location_lng,
        } = fields;

        if (!title || !category_code || !price || !currency) {
            throw Object.assign(new Error('Zorunlu alanlar eksik.'), { statusCode: 400 });
        }
        if (!fileList || fileList.length === 0) {
            throw Object.assign(new Error('En az 1 fotoğraf zorunlu.'), { statusCode: 400 });
        }

        const images = fileList.filter((f) => /^image\//.test(f.mimetype));
        const videos = fileList.filter((f) => /^video\//.test(f.mimetype));
        const docs = fileList.filter((f) => f.mimetype === 'application/pdf');

        if (images.length === 0) throw Object.assign(new Error('En az 1 fotoğraf.'), { statusCode: 400 });
        if (images.length > LIMITS.listingMaxImages) {
            throw Object.assign(new Error(`En fazla ${LIMITS.listingMaxImages} fotoğraf.`), { statusCode: 400 });
        }
        if (videos.length > LIMITS.listingMaxVideos) {
            throw Object.assign(new Error(`En fazla ${LIMITS.listingMaxVideos} video.`), { statusCode: 400 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows: listingRows } = await client.query(
                `INSERT INTO nolbir_flutter.second_hand_listings
                    (seller_user_id, category_code, country_code, title, description, price, currency,
                     item_condition, listing_status, location_city, location_lat, location_lng, expires_at)
                 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 1, $9, $10, $11,
                         CURRENT_TIMESTAMP + INTERVAL '30 days')
                 RETURNING id`,
                [userId, category_code, country_code, title, description || null,
                    price, currency, item_condition ?? 1,
                    location_city || null, location_lat || null, location_lng || null]
            );
            const listingId = listingRows[0].id;

            const imageMime = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 };
            const assetIds = { images: [], videos: [], docs: [] };

            for (let i = 0; i < images.length; i++) {
                const f = images[i];
                const code = imageMime[f.mimetype];
                const id = await uploadAndPromote({
                    ownerUserId: userId, category: CAT.SECOND_HAND_LISTING_MEDIA,
                    purpose: i === 0 ? PURPOSE.LISTING_COVER : PURPOSE.LISTING_GALLERY,
                    fileName: f.fileName, buffer: f.buffer, contentType: f.mimetype, mimeTypeCode: code,
                    targetBucket: 'media-public', entityType: 3, entityId: listingId, visibility: 1,
                    maxBytes: LIMITS.listingImageMaxBytes,
                });
                assetIds.images.push(id);
                await client.query(
                    `INSERT INTO nolbir_flutter.second_hand_listing_media (listing_id, media_asset_id, media_role, sort_order)
                     VALUES ($1, $2, $3, $4)`,
                    [listingId, id, i === 0 ? 0 : 1, i]
                );
            }

            for (let i = 0; i < videos.length; i++) {
                const f = videos[i];
                const code = f.mimetype === 'video/mp4' ? 3 : 7;
                const id = await uploadAndPromote({
                    ownerUserId: userId, category: CAT.SECOND_HAND_LISTING_MEDIA,
                    purpose: PURPOSE.LISTING_VIDEO, fileName: f.fileName, buffer: f.buffer,
                    contentType: f.mimetype, mimeTypeCode: code, targetBucket: 'media-public',
                    entityType: 3, entityId: listingId, visibility: 1,
                    maxBytes: LIMITS.listingVideoMaxBytes,
                });
                assetIds.videos.push(id);
                await client.query(
                    `INSERT INTO nolbir_flutter.second_hand_listing_media (listing_id, media_asset_id, media_role, sort_order)
                     VALUES ($1, $2, 2, $3)`,
                    [listingId, id, i]
                );
            }

            for (let i = 0; i < docs.length; i++) {
                const f = docs[i];
                const id = await uploadAndPromote({
                    ownerUserId: userId, category: CAT.SECOND_HAND_LISTING_MEDIA,
                    purpose: PURPOSE.LISTING_DOCUMENT, fileName: f.fileName, buffer: f.buffer,
                    contentType: 'application/pdf', mimeTypeCode: 4, targetBucket: 'media-public',
                    entityType: 3, entityId: listingId, visibility: 1,
                    maxBytes: LIMITS.photoMaxBytes,
                });
                assetIds.docs.push(id);
                await client.query(
                    `INSERT INTO nolbir_flutter.second_hand_listing_media (listing_id, media_asset_id, media_role, sort_order)
                     VALUES ($1, $2, 3, $3)`,
                    [listingId, id, i]
                );
            }

            await client.query('COMMIT');
            return { listing_id: listingId, media_asset_ids: assetIds };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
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
        await assertUserActive(userId);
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
            const assetId = await uploadAndPromote({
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
        await assertUserActive(userId);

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
        await assertUserActive(userId);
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
            const newAssetId = await uploadAndPromote({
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
        await assertUserActive(userId);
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
        await assertUserActive(userId);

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

    // ============================================================
    // OKUMA (READ) — Feed / Story / DM
    // ============================================================
    // Kaynak: MongoDB (read model) — Postgres'ten sadece medya URL'leri için okunur.
    // Mongo sync worker'lar `sync_outbox`'ı işleyip güncel tutar (lagMs=1.5s).

    const MAX_FEED_LIMIT = 50;
    const DEFAULT_FEED_LIMIT = 20;

    // Cursor encode/decode: base64(created_at_iso + '|' + id)
    function encodeCursor(createdAt, id) {
        const iso = (createdAt instanceof Date) ? createdAt.toISOString() : String(createdAt);
        return Buffer.from(`${iso}|${id}`, 'utf8').toString('base64url');
    }
    function decodeCursor(cursor) {
        if (!cursor) return null;
        try {
            const decoded = Buffer.from(cursor, 'base64url').toString('utf8');
            const [iso, id] = decoded.split('|');
            return { createdAt: new Date(iso), id };
        } catch {
            return null;
        }
    }

    // Medya asset'lerinin bucket/minio bilgisini Postgres'ten toplu oku
    async function fetchAssetUrls(assetIds, { requesterUserId, allowPrivate }) {
        if (!assetIds || assetIds.length === 0) return {};
        const { rows } = await pg().query(
            `SELECT id, owner_user_id, category, minio_bucket, minio_object_key,
                    scan_result, media_status, transcoding_status, thumbnail_object_key
             FROM nolbir_flutter.media_assets
             WHERE id = ANY($1::uuid[]) AND media_status IN (0, 1)`,
            [assetIds]
        );
        const result = {};
        for (const r of rows) {
            const bucket = Number(r.minio_bucket);
            const owner = Number(r.owner_user_id);
            const isPrivate = bucket === 1;  // media-private
            const isPublic = bucket === 2;
            const isQuarantine = bucket === 0;

            if (isQuarantine) continue;  // karantinadaki dosya gösterilmez

            // URL üretimi
            let url = null;
            try {
                if (isPublic) {
                    url = await files().asset.getUrl(r.id, { requesterUserId });
                    url = url.url;
                } else if (isPrivate && allowPrivate && (owner === requesterUserId || allowPrivate.allowOwnerId === owner)) {
                    url = await files().asset.getUrl(r.id, { requesterUserId, canRead: () => true });
                    url = url.url;
                }
            } catch (e) {
                fastify.log.warn({ err: e.message, assetId: r.id }, 'asset URL üretilemedi');
            }

            result[r.id] = {
                asset_id: r.id,
                url,
                bucket,
                ready: Number(r.scan_result) === 1 && Number(r.media_status) === 1,
                transcoding_status: Number(r.transcoding_status),
                thumbnail_available: !!r.thumbnail_object_key,
            };
        }
        return result;
    }

    // ============================================================
    // 1) REELS FEED
    // ============================================================
    // GET /api/v1/media/reels?limit=20&cursor=...
    // Yalnızca PUBLISHED (post_status=1) + post_type=0 (REEL) + public visibility
    // Cursor: created_at DESC (en yeni önce)
    async function listReelsFeed({ limit, cursor, requesterUserId }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));
        const decoded = decodeCursor(cursor);

        const mongo = fastify.mongo.db;
        const filter = {
            postType: 0,          // REEL
            postStatus: 1,        // PUBLISHED
            visibility: { $in: [0, 1] },  // PUBLIC + FOLLOWERS_ONLY
        };
        if (decoded) {
            filter.$or = [
                { createdAt: { $lt: decoded.createdAt } },
                { createdAt: decoded.createdAt, _id: { $lt: decoded.id } },
            ];
        }

        // Mongo'dan post'ları çek (limit+1 → daha fazla var mı)
        const rows = await mongo.collection('social_posts')
            .find(filter)
            .sort({ createdAt: -1, _id: -1 })
            .limit(lim + 1)
            .toArray();

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        // Post ID'lerine ait medya asset ID'lerini al (social_post_media)
        const postIds = page.map((p) => p.id);
        const { rows: mediaRows } = await pg().query(
            `SELECT post_id, media_asset_id, media_role, sort_order
             FROM nolbir_flutter.social_post_media
             WHERE post_id = ANY($1::uuid[])
             ORDER BY post_id, sort_order`,
            [postIds]
        );
        const mediaByPost = {};
        for (const m of mediaRows) {
            if (!mediaByPost[m.post_id]) mediaByPost[m.post_id] = [];
            mediaByPost[m.post_id].push({ media_asset_id: m.media_asset_id, media_role: Number(m.media_role) });
        }

        // Asset URL'lerini toplu çek
        const allAssetIds = Object.values(mediaByPost).flat().map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(allAssetIds, { requesterUserId });

        // Kullanıcının bu postlardaki like durumları (toplu)
        let likedPostIds = new Set();

        // Post sayaçları (Postgres'ten — Mongo sync gecikmeli olabilir)
        const { rows: counts } = await pg().query(
            `SELECT id, like_count, comment_count, view_count
             FROM nolbir_flutter.social_posts
             WHERE id = ANY($1::uuid[])`,
            [postIds]
        );
        const countMap = {};
        for (const c of counts) countMap[c.id] = c;

        // Post'ları birleştir
        const items = page.map((p) => ({
            post_id: p.id,
            author_user_id: Number(p.authorUserId),
            caption: p.caption || null,
            visibility: Number(p.visibility),
            view_count: Number(p.viewCount || 0),
            like_count: Number(p.likeCount || 0),
            comment_count: Number(p.commentCount || 0),
            share_count: Number(p.shareCount || 0),
            liked_by_me: likedPostIds.has(String(p.id)),
            like_count: Number((countMap[p.id] || {}).like_count || 0),
            comment_count: Number((countMap[p.id] || {}).comment_count || 0),
            view_count: Number((countMap[p.id] || {}).view_count || 0),
            created_at: p.createdAt,
            media: (mediaByPost[p.id] || []).map((m) => ({
                asset_id: m.media_asset_id,
                role: m.media_role,
                ...(assetMap[m.media_asset_id] || { url: null, ready: false }),
            })),
        }));

        // Sonraki cursor
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.createdAt, last._id.toString());
        }

        return { items, count: items.length, next_cursor: nextCursor, has_more: hasMore };
    }

    // ============================================================
    // 2) PHOTO POSTS FEED
    // ============================================================
    // GET /api/v1/media/posts?limit=20&cursor=...
    async function listPostsFeed({ limit, cursor, requesterUserId }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));
        const decoded = decodeCursor(cursor);

        const mongo = fastify.mongo.db;
        const filter = {
            postType: 1,          // PHOTO_POST
            postStatus: 1,        // PUBLISHED
            visibility: { $in: [0, 1] },
        };
        if (decoded) {
            filter.$or = [
                { createdAt: { $lt: decoded.createdAt } },
                { createdAt: decoded.createdAt, _id: { $lt: decoded.id } },
            ];
        }

        const rows = await mongo.collection('social_posts')
            .find(filter)
            .sort({ createdAt: -1, _id: -1 })
            .limit(lim + 1)
            .toArray();
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        const postIds = page.map((p) => p.id);
        const { rows: mediaRows } = await pg().query(
            `SELECT post_id, media_asset_id, media_role, sort_order
             FROM nolbir_flutter.social_post_media
             WHERE post_id = ANY($1::uuid[])
             ORDER BY post_id, sort_order`,
            [postIds]
        );
        const mediaByPost = {};
        for (const m of mediaRows) {
            if (!mediaByPost[m.post_id]) mediaByPost[m.post_id] = [];
            mediaByPost[m.post_id].push({ media_asset_id: m.media_asset_id, media_role: Number(m.media_role) });
        }

        const allAssetIds = Object.values(mediaByPost).flat().map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(allAssetIds, { requesterUserId });
        let likedPostIds = new Set();
        // Post sayaçları (Postgres'ten — Mongo sync gecikmeli olabilir)
        const { rows: counts } = await pg().query(
            `SELECT id, like_count, comment_count, view_count
             FROM nolbir_flutter.social_posts
             WHERE id = ANY($1::uuid[])`,
            [postIds]
        );
        const countMap = {};
        for (const c of counts) countMap[c.id] = c;

        const items = page.map((p) => ({
            post_id: p.id,
            author_user_id: Number(p.authorUserId),
            caption: p.caption || null,
            visibility: Number(p.visibility),
            view_count: Number(p.viewCount || 0),
            like_count: Number(p.likeCount || 0),
            comment_count: Number(p.commentCount || 0),
            share_count: Number(p.shareCount || 0),
            liked_by_me: likedPostIds.has(String(p.id)),
            like_count: Number((countMap[p.id] || {}).like_count || 0),
            comment_count: Number((countMap[p.id] || {}).comment_count || 0),
            view_count: Number((countMap[p.id] || {}).view_count || 0),
            created_at: p.createdAt,
            media: (mediaByPost[p.id] || []).map((m) => ({
                asset_id: m.media_asset_id,
                role: m.media_role,
                ...(assetMap[m.media_asset_id] || { url: null, ready: false }),
            })),
        }));

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.createdAt, last._id.toString());
        }

        return { items, count: items.length, next_cursor: nextCursor, has_more: hasMore };
    }

    // ============================================================
    // 3) STORIES FEED
    // ============================================================
    // GET /api/v1/media/stories/feed
    // Şimdilik: SADECE kullanıcının kendi story'leri (follow sistemi yok)
    // 24h geçmiş olanlar zaten fn_expire_social_stories + media_assets.expires_at ile soft-delete
    async function listStoriesFeed({ requesterUserId }) {
        const mongo = fastify.mongo.db;
        const now = new Date();

        // 1) Takip ettiğim kullanıcılar
        const { rows: followRows } = await pg().query(
            `SELECT following_id FROM nolbir_flutter.user_follows
             WHERE follower_id = $1 AND follow_status = 0`,
            [requesterUserId]
        );
        const followedIds = followRows.map((r) => Number(r.following_id));

        // 2) Kendim + takip ettiklerim
        const authorIds = [requesterUserId, ...followedIds];

        const filter = {
            authorUserId: { $in: authorIds },
            storyStatus: 0,
            expiresAt: { $gt: now },
        };

        const rows = await mongo.collection('social_stories')
            .find(filter)
            .sort({ createdAt: -1 })
            .toArray();

        if (rows.length === 0) {
            return { stories: [], grouped_by_user: [], count: 0 };
        }

        const assetIds = rows.map((s) => s.mediaAssetId).filter(Boolean);
        const assetMap = await fetchAssetUrls(assetIds, { requesterUserId });

        const stories = rows.map((s) => ({
            story_id: s.id,
            author_user_id: Number(s.authorUserId),
            caption: s.caption || null,
            view_count: Number(s.viewCount || 0),
            expires_at: s.expiresAt,
            created_at: s.createdAt,
            media: assetMap[s.mediaAssetId] || { asset_id: s.mediaAssetId, url: null, ready: false },
        }));

        // Gruplama: her kullanıcı için kendi story'leri
        const byUser = new Map();
        for (const s of stories) {
            if (!byUser.has(s.author_user_id)) byUser.set(s.author_user_id, []);
            byUser.get(s.author_user_id).push(s);
        }
        const grouped = [...byUser.entries()].map(([userId, userStories]) => ({
            user_id: userId,
            is_self: userId === requesterUserId,
            story_count: userStories.length,
            latest_at: userStories[0].created_at,   // en yeni önce (sort'tan dolayı)
            stories: userStories,
        })).sort((a, b) => {
            // Kendi story'lerim önce, sonra en yeni
            if (a.is_self && !b.is_self) return -1;
            if (!a.is_self && b.is_self) return 1;
            return new Date(b.latest_at) - new Date(a.latest_at);
        });

        return { stories, grouped_by_user: grouped, count: stories.length };
    }

    // ============================================================
    // 4) DM — THREAD LIST
    // ============================================================
    // GET /api/v1/media/dm?limit=20
    // Kullanıcının thread'leri (karşı tarafın bilgisiyle)
    async function listDmThreads({ requesterUserId, limit }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));

        const { rows } = await pg().query(
            `SELECT t.id, t.user_a_id, t.user_b_id, t.thread_status, t.last_message_at, t.created_at,
                    ua.id AS ua_id, ua.email AS ua_email, ua.user_name AS ua_username, ua.full_name AS ua_full_name,
                    ub.id AS ub_id, ub.email AS ub_email, ub.user_name AS ub_username, ub.full_name AS ub_full_name
             FROM nolbir_flutter.direct_message_threads t
             JOIN nolbir_flutter.users ua ON ua.id = t.user_a_id
             JOIN nolbir_flutter.users ub ON ub.id = t.user_b_id
             WHERE (t.user_a_id = $1 OR t.user_b_id = $1)
               AND t.thread_status IN (0, 1)   -- ACTIVE, ARCHIVED
             ORDER BY t.last_message_at DESC NULLS LAST, t.created_at DESC
             LIMIT $2`,
            [requesterUserId, lim]
        );

        // Her thread için son mesajı çek
        const threadIds = rows.map((t) => t.id);
        let lastMsgByThread = {};
        if (threadIds.length > 0) {
            const { rows: lastMsgs } = await pg().query(
                `SELECT DISTINCT ON (thread_id) thread_id, id, message_type, message_text,
                        media_asset_id, is_read, created_at
                 FROM nolbir_flutter.direct_messages
                 WHERE thread_id = ANY($1::uuid[]) AND deleted_at IS NULL
                 ORDER BY thread_id, created_at DESC`,
                [threadIds]
            );
            for (const m of lastMsgs) lastMsgByThread[m.thread_id] = m;
        }

        const items = rows.map((t) => {
            const isUserA = Number(t.user_a_id) === requesterUserId;
            const other = isUserA
                ? { id: Number(t.ub_id), email: t.ub_email, username: t.ub_username, full_name: t.ub_full_name }
                : { id: Number(t.ua_id), email: t.ua_email, username: t.ua_username, full_name: t.ua_full_name };
            const last = lastMsgByThread[t.id];
            return {
                thread_id: t.id,
                other_user: other,
                thread_status: Number(t.thread_status),
                last_message_at: t.last_message_at,
                last_message: last ? {
                    id: last.id,
                    message_type: Number(last.message_type),
                    preview: last.message_type === 0 ? last.message_text : `[${last.message_type === 1 ? 'file' : last.message_type === 2 ? 'image' : last.message_type === 3 ? 'video' : 'audio'}]`,
                    is_read: last.is_read,
                    created_at: last.created_at,
                } : null,
            };
        });

        return { threads: items, count: items.length };
    }

    // ============================================================
    // 5) DM — THREAD MESSAGES
    // ============================================================
    // GET /api/v1/media/dm/:threadId/messages?limit=50&cursor=...
    // Sadece thread katılımcısı görebilir
    async function listDmMessages({ requesterUserId, threadId, limit, cursor }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);

        // Yetki kontrolü: kullanıcı thread katılımcısı mı?
        const { rows: trows } = await pg().query(
            `SELECT user_a_id, user_b_id FROM nolbir_flutter.direct_message_threads WHERE id = $1`,
            [threadId]
        );
        if (!trows[0]) {
            throw Object.assign(new Error('Thread bulunamadı.'), { statusCode: 404 });
        }
        const a = Number(trows[0].user_a_id);
        const b = Number(trows[0].user_b_id);
        if (requesterUserId !== a && requesterUserId !== b) {
            throw Object.assign(new Error('Bu thread size ait değil.'), { statusCode: 403, code: 'NOT_PARTICIPANT' });
        }

        // Mesajları çek (cursor: created_at DESC)
        let sql = `
            SELECT id, sender_user_id, message_type, message_text, media_asset_id,
                   is_read, read_at, expires_at, deleted_at, created_at
            FROM nolbir_flutter.direct_messages
            WHERE thread_id = $1 AND deleted_at IS NULL
        `;
        const params = [threadId];
        if (decoded) {
            params.push(decoded.createdAt, decoded.id);
            sql += ` AND (created_at < $2 OR (created_at = $2 AND id < $3))`;
        }
        sql += ` ORDER BY created_at DESC, id DESC LIMIT $${params.length + 1}`;
        params.push(lim + 1);

        const { rows } = await pg().query(sql, params);
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        // Medya URL'leri (DM private bucket, sadece katılımcı görebilir)
        const assetIds = page.filter((m) => m.media_asset_id).map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(assetIds, {
            requesterUserId,
            allowPrivate: { allowOwnerId: requesterUserId },   // kendi görebilir
        });
        // DM'de iki taraf da görebilir; ama URL üretimi için sahiplik kontrolü gerekiyor.
        // Gerçek sahiplik kontrolü: media_assets.owner_user_id = sender_user_id
        // Bu yüzden `assetMap`'i manuel tamamlayalım:
        for (const m of page) {
            if (m.media_asset_id && !assetMap[m.media_asset_id]) {
                // Sahibi gönderen kullanıcı; alıcı da görebilmeli
                try {
                    const url = await files().asset.getUrl(m.media_asset_id, {
                        requesterUserId,
                        canRead: () => true,   // thread katılımcısı olduğu doğrulandı
                    });
                    assetMap[m.media_asset_id] = {
                        asset_id: m.media_asset_id,
                        url: url.url,
                        ready: url.asset.scanResult === 1 && url.asset.mediaStatus === 1,
                        bucket: url.asset.bucketCode,
                        transcoding_status: url.asset.transcodingStatus,
                    };
                } catch (e) {
                    fastify.log.warn({ err: e.message, assetId: m.media_asset_id }, 'DM asset URL üretilemedi');
                }
            }
        }

        const items = page.map((m) => ({
            message_id: m.id,
            sender_user_id: Number(m.sender_user_id),
            message_type: Number(m.message_type),
            message_text: m.message_text,
            is_read: m.is_read,
            read_at: m.read_at,
            expires_at: m.expires_at,
            created_at: m.created_at,
            media: m.media_asset_id ? (assetMap[m.media_asset_id] || { asset_id: m.media_asset_id, url: null, ready: false }) : null,
        }));

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return { items, count: items.length, next_cursor: nextCursor, has_more: hasMore };
    }

    // ============================================================
    // 6) TEK MEDYA ASSET — URL
    // ============================================================
    // GET /api/v1/media/:assetId/url
    async function getAssetUrl({ requesterUserId, assetId }) {
        const { rows } = await pg().query(
            `SELECT id, owner_user_id, category, minio_bucket, minio_object_key,
                    scan_result, media_status, transcoding_status, thumbnail_object_key
             FROM nolbir_flutter.media_assets
             WHERE id = $1 AND media_status IN (0, 1)`,
            [assetId]
        );
        if (!rows[0]) {
            throw Object.assign(new Error('Medya bulunamadı.'), { statusCode: 404 });
        }
        const r = rows[0];
        const bucket = Number(r.minio_bucket);
        if (bucket === 0) {
            throw Object.assign(new Error('Medya henüz taranmadı.'), { statusCode: 423 });
        }
        const owner = Number(r.owner_user_id);
        const isPublic = bucket === 2;
        const isPrivate = bucket === 1;

        let url;
        if (isPublic) {
            url = await files().asset.getUrl(r.id, { requesterUserId });
        } else if (isPrivate) {
            // Private: sahibi veya yetkili görebilir (DM thread katılımcısı vs.)
            const allowed = owner === requesterUserId
                || (await isUserAllowedPrivate(requesterUserId, r.id));
            if (!allowed) {
                throw Object.assign(new Error('Bu medyaya erişim yetkiniz yok.'), { statusCode: 403 });
            }
            url = await files().asset.getUrl(r.id, { requesterUserId, canRead: () => true });
        }

        return {
            asset_id: r.id,
            url: url.url,
            public: url.public,
            expires_in: url.expiresIn,
            ready: Number(r.scan_result) === 1 && Number(r.media_status) === 1,
            transcoding_status: Number(r.transcoding_status),
            thumbnail_available: !!r.thumbnail_object_key,
        };
    }

    // DM thread'de kullanıcı bu asset'i görebilir mi?
    async function isUserAllowedPrivate(requesterUserId, assetId) {
        const { rows } = await pg().query(
            `SELECT 1
             FROM nolbir_flutter.direct_messages dm
             JOIN nolbir_flutter.direct_message_threads t ON t.id = dm.thread_id
             WHERE dm.media_asset_id = $1
               AND (t.user_a_id = $2 OR t.user_b_id = $2)
             LIMIT 1`,
            [assetId, requesterUserId]
        );
        return rows.length > 0;
    }

    // ============================================================
    // İKİNCİ EL İLAN — OKUMA
    // ============================================================

    // Tek ilan detayı — medya URL'leri ile
    async function getSecondHandListing({ listingId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT l.id, l.seller_user_id, l.category_code, l.country_code,
                    l.title, l.description, l.price, l.currency,
                    l.item_condition, l.listing_status,
                    l.location_city, l.location_lat, l.location_lng,
                    l.view_count, l.created_at, l.updated_at, l.expires_at, l.sold_at,
                    u.email AS seller_email, u.user_name AS seller_username,
                    u.full_name AS seller_full_name, u.is_active AS seller_active
             FROM nolbir_flutter.second_hand_listings l
             JOIN nolbir_flutter.users u ON u.id = l.seller_user_id
             WHERE l.id = $1 AND l.deleted_at IS NULL`,
            [listingId]
        );
        if (!rows[0]) {
            throw Object.assign(new Error('İlan bulunamadı.'), { statusCode: 404 });
        }
        const r = rows[0];

        // Medya asset'leri (sıralı)
        const { rows: mediaRows } = await pg().query(
            `SELECT m.media_asset_id, m.media_role, m.sort_order
             FROM nolbir_flutter.second_hand_listing_media m
             WHERE m.listing_id = $1
             ORDER BY m.media_role, m.sort_order`,
            [listingId]
        );
        const assetIds = mediaRows.map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(assetIds, { requesterUserId });

        const media = mediaRows.map((m) => ({
            asset_id: m.media_asset_id,
            role: Number(m.media_role),
            sort_order: Number(m.sort_order),
            ...(assetMap[m.media_asset_id] || { url: null, ready: false }),
        }));

        // Görüntülenme sayısını arttır (fire-and-forget)
        pg().query(
            `UPDATE nolbir_flutter.second_hand_listings SET view_count = view_count + 1 WHERE id = $1`,
            [listingId]
        ).catch((e) => fastify.log.warn({ err: e.message }, 'view_count artırılamadı'));

        return {
            listing_id: r.id,
            seller: {
                user_id: Number(r.seller_user_id),
                email: r.seller_email,
                username: r.seller_username,
                full_name: r.seller_full_name,
                is_active: r.seller_active,
            },
            category_code: Number(r.category_code),
            country_code: Number(r.country_code),
            title: r.title,
            description: r.description,
            price: String(r.price),
            currency: Number(r.currency),
            item_condition: Number(r.item_condition),
            listing_status: Number(r.listing_status),
            location: {
                city: r.location_city,
                lat: r.location_lat ? Number(r.location_lat) : null,
                lng: r.location_lng ? Number(r.location_lng) : null,
            },
            view_count: Number(r.view_count),
            media,
            created_at: r.created_at,
            updated_at: r.updated_at,
            expires_at: r.expires_at,
            sold_at: r.sold_at,
        };
    }

    // İlan listesi — filtreleme + cursor sayfalama
    // Filtreler: category_code, country_code, city, min_price, max_price,
    //            currency, item_condition, q (başlık+açıklama), sort, seller_user_id
    async function listSecondHandListings({
        requesterUserId, filters = {}, limit, cursor,
    }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));
        const decoded = decodeCursor(cursor);

        // WHERE koşulları
        const conds = ['l.deleted_at IS NULL'];
        const params = [];
        let i = 1;

        // Varsayılan: sadece yayındaki ilanlar (1=PUBLISHED)
        // Kullanıcı kendi ilanlarını `mine` endpoint'inden farklı filtreyle görür.
        conds.push(`l.listing_status = 1`);

        if (filters.category_code != null) {
            conds.push(`l.category_code = $${i++}`);
            params.push(Number(filters.category_code));
        }
        if (filters.country_code != null) {
            conds.push(`l.country_code = $${i++}`);
            params.push(Number(filters.country_code));
        }
        if (filters.city) {
            conds.push(`l.location_city ILIKE $${i++}`);
            params.push(`%${String(filters.city).trim()}%`);
        }
        if (filters.currency != null) {
            conds.push(`l.currency = $${i++}`);
            params.push(Number(filters.currency));
        }
        if (filters.item_condition != null) {
            conds.push(`l.item_condition = $${i++}`);
            params.push(Number(filters.item_condition));
        }
        if (filters.min_price != null) {
            conds.push(`l.price >= $${i++}`);
            params.push(String(filters.min_price));
        }
        if (filters.max_price != null) {
            conds.push(`l.price <= $${i++}`);
            params.push(String(filters.max_price));
        }
        if (filters.seller_user_id != null) {
            conds.push(`l.seller_user_id = $${i++}`);
            params.push(Number(filters.seller_user_id));
        }
        if (filters.q) {
            const term = `%${String(filters.q).trim()}%`;
            conds.push(`(l.title ILIKE $${i} OR l.description ILIKE $${i})`);
            params.push(term);
            i++;
        }

        // Cursor filtresi (created_at DESC)
        if (decoded) {
            conds.push(`l.created_at < $${i++}`);
            params.push(decoded.createdAt);
        }

        // Sıralama
        let orderBy = 'l.created_at DESC';
        const sort = String(filters.sort || 'newest').toLowerCase();
        if (sort === 'price_asc') orderBy = 'l.price ASC, l.created_at DESC';
        else if (sort === 'price_desc') orderBy = 'l.price DESC, l.created_at DESC';
        // 'newest' varsayılan

        // Limit + 1 → daha fazla var mı
        params.push(lim + 1);
        const whereClause = conds.join(' AND ');
        const { rows } = await pg().query(
            `SELECT l.id, l.seller_user_id, l.category_code, l.country_code,
                    l.title, l.price, l.currency, l.item_condition,
                    l.listing_status, l.location_city, l.view_count,
                    l.created_at
             FROM nolbir_flutter.second_hand_listings l
             WHERE ${whereClause}
             ORDER BY ${orderBy}
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        if (page.length === 0) {
            return { items: [], count: 0, next_cursor: null, has_more: false };
        }

        // Kapak fotoğrafı (media_role=0) + toplam medya sayısı — toplu
        const listingIds = page.map((r) => r.id);
        const { rows: coverRows } = await pg().query(
            `SELECT DISTINCT ON (listing_id)
                    listing_id, media_asset_id
             FROM nolbir_flutter.second_hand_listing_media
             WHERE listing_id = ANY($1::uuid[]) AND media_role = 0
             ORDER BY listing_id, sort_order`,
            [listingIds]
        );
        const coverByListing = {};
        for (const c of coverRows) coverByListing[c.listing_id] = c.media_asset_id;

        const { rows: countRows } = await pg().query(
            `SELECT listing_id, COUNT(*) AS cnt
             FROM nolbir_flutter.second_hand_listing_media
             WHERE listing_id = ANY($1::uuid[])
             GROUP BY listing_id`,
            [listingIds]
        );
        const countByListing = {};
        for (const c of countRows) countByListing[c.listing_id] = Number(c.cnt);

        // Kapak asset URL'leri
        const coverAssetIds = Object.values(coverByListing);
        const assetMap = await fetchAssetUrls(coverAssetIds, { requesterUserId });

        const items = page.map((r) => {
            const coverAssetId = coverByListing[r.id];
            return {
                listing_id: r.id,
                seller_user_id: Number(r.seller_user_id),
                category_code: Number(r.category_code),
                country_code: Number(r.country_code),
                title: r.title,
                price: String(r.price),
                currency: Number(r.currency),
                item_condition: Number(r.item_condition),
                listing_status: Number(r.listing_status),
                location_city: r.location_city,
                view_count: Number(r.view_count),
                created_at: r.created_at,
                media_count: countByListing[r.id] || 0,
                cover: coverAssetId ? (assetMap[coverAssetId] || { asset_id: coverAssetId, url: null, ready: false }) : null,
            };
        });

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return { items, count: items.length, next_cursor: nextCursor, has_more: hasMore };
    }

    // Kullanıcının kendi ilanları — tüm statüler (draft, published, sold, removed)
    async function listMySecondHandListings({ requesterUserId, limit, cursor }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));
        const decoded = decodeCursor(cursor);
        const params = [requesterUserId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND l.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT l.id, l.category_code, l.country_code, l.title,
                    l.price, l.currency, l.item_condition, l.listing_status,
                    l.location_city, l.view_count, l.created_at,
                    l.sold_at, l.deleted_at, l.expires_at
             FROM nolbir_flutter.second_hand_listings l
             WHERE l.seller_user_id = $1 AND l.deleted_at IS NULL${cursorClause}
             ORDER BY l.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        if (page.length === 0) return { items: [], count: 0, next_cursor: null, has_more: false };

        const listingIds = page.map((r) => r.id);
        const { rows: coverRows } = await pg().query(
            `SELECT DISTINCT ON (listing_id)
                    listing_id, media_asset_id
             FROM nolbir_flutter.second_hand_listing_media
             WHERE listing_id = ANY($1::uuid[]) AND media_role = 0
             ORDER BY listing_id, sort_order`,
            [listingIds]
        );
        const coverByListing = {};
        for (const c of coverRows) coverByListing[c.listing_id] = c.media_asset_id;

        const { rows: countRows } = await pg().query(
            `SELECT listing_id, COUNT(*) AS cnt
             FROM nolbir_flutter.second_hand_listing_media
             WHERE listing_id = ANY($1::uuid[])
             GROUP BY listing_id`,
            [listingIds]
        );
        const countByListing = {};
        for (const c of countRows) countByListing[c.listing_id] = Number(c.cnt);

        const assetMap = await fetchAssetUrls(Object.values(coverByListing), { requesterUserId });

        const items = page.map((r) => ({
            listing_id: r.id,
            category_code: Number(r.category_code),
            country_code: Number(r.country_code),
            title: r.title,
            price: String(r.price),
            currency: Number(r.currency),
            item_condition: Number(r.item_condition),
            listing_status: Number(r.listing_status),
            location_city: r.location_city,
            view_count: Number(r.view_count),
            created_at: r.created_at,
            sold_at: r.sold_at,
            expires_at: r.expires_at,
            media_count: countByListing[r.id] || 0,
            cover: coverByListing[r.id]
                ? (assetMap[coverByListing[r.id]] || { asset_id: coverByListing[r.id], url: null, ready: false })
                : null,
        }));

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return { items, count: items.length, next_cursor: nextCursor, has_more: hasMore };
    }

    // ============================================================
    // FOLLOW SİSTEMİ
    // ============================================================

    // Follow et
    async function followUser({ followerId, followingId }) {
        await assertUserActive(followerId);
        await assertUserActive(followingId);
        if (followerId === followingId) {
            throw Object.assign(new Error('Kendinizi takip edemezsiniz.'), { statusCode: 400 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Upsert: varsa ACTIVE'e çek, yoksa insert
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.user_follows (follower_id, following_id, follow_status)
                 VALUES ($1, $2, 0)
                 ON CONFLICT (follower_id, following_id)
                 DO UPDATE SET follow_status = 0, updated_at = CURRENT_TIMESTAMP
                 RETURNING id, created_at, (xmax = 0) AS inserted`,
                [followerId, followingId]
            );

            await client.query('COMMIT');
            return {
                follow_id: rows[0].id,
                following_id: followingId,
                inserted: rows[0].inserted,   // yeni mi yoksa zaten var mı
                created_at: rows[0].created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Takibi bırak
    async function unfollowUser({ followerId, followingId }) {
        const { rowCount } = await pg().query(
            `DELETE FROM nolbir_flutter.user_follows
             WHERE follower_id = $1 AND following_id = $2`,
            [followerId, followingId]
        );
        // NOT: prevent_hard_delete trigger'ı yok, hard-delete OK (ilişki verisi)
        return { unfollowed: rowCount > 0 };
    }

    // Kullanıcının takip ettikleri
    async function listFollowing({ userId, limit, cursor }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [userId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND f.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT f.id, f.following_id, f.created_at,
                    u.user_name, u.full_name, u.email, u.is_active
             FROM nolbir_flutter.user_follows f
             JOIN nolbir_flutter.users u ON u.id = f.following_id
             WHERE f.follower_id = $1 AND f.follow_status = 0${cursorClause}
             ORDER BY f.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }
        return {
            items: page.map((r) => ({
                follow_id: Number(r.id),
                user_id: Number(r.following_id),
                user_name: r.user_name,
                full_name: r.full_name,
                is_active: r.is_active,
                followed_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Kullanıcının takipçileri
    async function listFollowers({ userId, limit, cursor }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [userId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND f.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT f.id, f.follower_id, f.created_at,
                    u.user_name, u.full_name, u.email, u.is_active
             FROM nolbir_flutter.user_follows f
             JOIN nolbir_flutter.users u ON u.id = f.follower_id
             WHERE f.following_id = $1 AND f.follow_status = 0${cursorClause}
             ORDER BY f.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }
        return {
            items: page.map((r) => ({
                follow_id: Number(r.id),
                user_id: Number(r.follower_id),
                user_name: r.user_name,
                full_name: r.full_name,
                is_active: r.is_active,
                followed_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Follow istatistikleri (follower/following sayıları + ben takip ediyor muyum?)
    async function getFollowStats({ userId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT
                (SELECT COUNT(*) FROM nolbir_flutter.user_follows
                  WHERE following_id = $1 AND follow_status = 0) AS followers_count,
                (SELECT COUNT(*) FROM nolbir_flutter.user_follows
                  WHERE follower_id = $1 AND follow_status = 0) AS following_count,
                (SELECT EXISTS (
                    SELECT 1 FROM nolbir_flutter.user_follows
                    WHERE follower_id = $2 AND following_id = $1 AND follow_status = 0
                )) AS i_follow,
                (SELECT EXISTS (
                    SELECT 1 FROM nolbir_flutter.user_follows
                    WHERE follower_id = $1 AND following_id = $2 AND follow_status = 0
                )) AS follows_me`,
            [userId, requesterUserId || 0]
        );
        const r = rows[0];
        return {
            user_id: userId,
            followers_count: Number(r.followers_count),
            following_count: Number(r.following_count),
            i_follow: r.i_follow,
            follows_me: r.follows_me,
        };
    }

    // ============================================================
    // LIKE / COMMENT / VIEW
    // ============================================================

    // Post var mı kontrolü
    async function assertPostExists(client, postId) {
        const { rows } = await client.query(
            `SELECT id FROM nolbir_flutter.social_posts
             WHERE id = $1 AND deleted_at IS NULL`,
            [postId]
        );
        if (!rows[0]) {
            throw Object.assign(new Error('Post bulunamadı.'), { statusCode: 404 });
        }
    }

    // Beğen (idempotent — zaten beğenmişse hata yok)
    async function likePost({ userId, postId }) {
        await assertUserActive(userId);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await assertPostExists(client, postId);

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.social_post_likes (post_id, user_id)
                 VALUES ($1, $2)
                 ON CONFLICT (post_id, user_id) DO NOTHING
                 RETURNING id, created_at, (xmax = 0) AS inserted`,
                [postId, userId]
            );

            // Post sayaçları (trigger güncelledi → tekrar oku)
            const { rows: post } = await client.query(
                `SELECT like_count, comment_count, view_count
                 FROM nolbir_flutter.social_posts WHERE id = $1`,
                [postId]
            );

            await client.query('COMMIT');
            return {
                liked: true,
                newly_liked: rows[0] ? rows[0].inserted : false,
                like_count: Number(post[0].like_count),
                comment_count: Number(post[0].comment_count),
                view_count: Number(post[0].view_count),
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Beğeniyi geri al
    async function unlikePost({ userId, postId }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rowCount } = await client.query(
                `DELETE FROM nolbir_flutter.social_post_likes
                 WHERE post_id = $1 AND user_id = $2`,
                [postId, userId]
            );
            const { rows: post } = await client.query(
                `SELECT like_count, comment_count, view_count
                 FROM nolbir_flutter.social_posts WHERE id = $1`,
                [postId]
            );
            await client.query('COMMIT');
            return {
                liked: false,
                removed: rowCount > 0,
                like_count: post[0] ? Number(post[0].like_count) : 0,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Post görüntüle (view) — aynı kullanıcı/fingerprint için tek seferlik
    async function recordPostView({ postId, userId, viewerFingerprint }) {
        if (!userId && !viewerFingerprint) {
            throw Object.assign(new Error('userId veya fingerprint gerekli.'), { statusCode: 400 });
        }
        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            let inserted = false;
            if (userId) {
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.social_post_views (post_id, user_id)
                     VALUES ($1, $2)
                     ON CONFLICT (post_id, user_id) WHERE user_id IS NOT NULL DO NOTHING
                     RETURNING id`,
                    [postId, userId]
                );
                inserted = rows.length > 0;
            } else {
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.social_post_views (post_id, viewer_fingerprint)
                     VALUES ($1, $2)
                     ON CONFLICT (post_id, viewer_fingerprint) WHERE viewer_fingerprint IS NOT NULL DO NOTHING
                     RETURNING id`,
                    [postId, viewerFingerprint]
                );
                inserted = rows.length > 0;
            }

            const { rows: post } = await client.query(
                `SELECT view_count FROM nolbir_flutter.social_posts WHERE id = $1`,
                [postId]
            );
            await client.query('COMMIT');
            return { counted: inserted, view_count: post[0] ? Number(post[0].view_count) : 0 };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Yorum yaz
    async function addComment({ userId, postId, text, parentCommentId }) {
        await assertUserActive(userId);
        const comment = String(text || '').trim();
        if (!comment) throw Object.assign(new Error('Yorum boş olamaz.'), { statusCode: 400 });
        if (comment.length > 2000) throw Object.assign(new Error('Yorum 2000 karakteri aşamaz.'), { statusCode: 400 });

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await assertPostExists(client, postId);

            // Parent comment aynı post'a ait olmalı
            if (parentCommentId) {
                const { rows: pc } = await client.query(
                    `SELECT post_id FROM nolbir_flutter.social_post_comments
                     WHERE id = $1 AND comment_status = 0`,
                    [parentCommentId]
                );
                if (!pc[0] || String(pc[0].post_id) !== String(postId)) {
                    throw Object.assign(new Error('Parent yorum bu post\'a ait değil.'), { statusCode: 400 });
                }
            }

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.social_post_comments
                    (post_id, user_id, parent_comment_id, comment_text, comment_status)
                 VALUES ($1, $2, $3, $4, 0)
                 RETURNING id, created_at, updated_at`,
                [postId, userId, parentCommentId || null, comment]
            );

            const { rows: post } = await client.query(
                `SELECT comment_count FROM nolbir_flutter.social_posts WHERE id = $1`,
                [postId]
            );
            await client.query('COMMIT');
            return {
                comment_id: Number(rows[0].id),
                post_id: postId,
                user_id: userId,
                text: comment,
                parent_comment_id: parentCommentId || null,
                created_at: rows[0].created_at,
                comment_count: Number(post[0].comment_count),
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Yorum sil (soft) — yazan veya post sahibi
    async function deleteComment({ userId, commentId }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT c.id, c.post_id, c.user_id, c.comment_status,
                        p.author_user_id AS post_author
                 FROM nolbir_flutter.social_post_comments c
                 JOIN nolbir_flutter.social_posts p ON p.id = c.post_id
                 WHERE c.id = $1 FOR UPDATE`,
                [commentId]
            );
            if (!rows[0]) throw Object.assign(new Error('Yorum bulunamadı.'), { statusCode: 404 });
            if (rows[0].comment_status !== 0) {
                throw Object.assign(new Error('Yorum zaten silinmiş.'), { statusCode: 409 });
            }
            const isCommenter = Number(rows[0].user_id) === userId;
            const isPostOwner = Number(rows[0].post_author) === userId;
            if (!isCommenter && !isPostOwner) {
                throw Object.assign(new Error('Bu yorumu silme yetkiniz yok.'), { statusCode: 403 });
            }

            await client.query(
                `UPDATE nolbir_flutter.social_post_comments
                 SET comment_status = 1, deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
                 WHERE id = $1`,
                [commentId]
            );

            const { rows: post } = await client.query(
                `SELECT comment_count FROM nolbir_flutter.social_posts WHERE id = $1`,
                [rows[0].post_id]
            );
            await client.query('COMMIT');
            return { deleted: true, comment_count: Number(post[0].comment_count) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Yorumları listele
    async function listComments({ postId, limit, cursor, requesterUserId }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [postId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND c.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT c.id, c.user_id, c.parent_comment_id, c.comment_text,
                    c.like_count, c.created_at, c.updated_at,
                    u.user_name, u.full_name
             FROM nolbir_flutter.social_post_comments c
             JOIN nolbir_flutter.users u ON u.id = c.user_id
             WHERE c.post_id = $1 AND c.comment_status = 0${cursorClause}
             ORDER BY c.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((c) => ({
                comment_id: Number(c.id),
                user: {
                    user_id: Number(c.user_id),
                    user_name: c.user_name,
                    full_name: c.full_name,
                },
                parent_comment_id: c.parent_comment_id ? Number(c.parent_comment_id) : null,
                text: c.comment_text,
                like_count: Number(c.like_count),
                created_at: c.created_at,
                updated_at: c.updated_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Ben bu post'u beğendim mi?
    async function checkPostLikeStatus({ userId, postId }) {
        if (!userId) return { liked: false };
        const { rows } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.social_post_likes
             WHERE post_id = $1 AND user_id = $2 LIMIT 1`,
            [postId, userId]
        );
        return { liked: rows.length > 0 };
    }

    // Kimler beğendi (opsiyonel — limit ile)
    async function listPostLikers({ postId, limit, cursor }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [postId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND l.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT l.id, l.user_id, l.created_at,
                    u.user_name, u.full_name
             FROM nolbir_flutter.social_post_likes l
             JOIN nolbir_flutter.users u ON u.id = l.user_id
             WHERE l.post_id = $1${cursorClause}
             ORDER BY l.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }
        return {
            items: page.map((r) => ({
                user_id: Number(r.user_id),
                user_name: r.user_name,
                full_name: r.full_name,
                liked_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // ============================================================
    // BİLDİRİMLER
    // ============================================================

    // Kullanıcının bildirimleri (sayfalama + filtre)
    // filter: 'all' | 'unread' | 'follow' | 'like' | 'comment' | 'dm'
    async function listUserNotifications({ userId, filter = 'all', limit, cursor }) {
        const lim = Math.min(100, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        const conds = ['n.recipient_user_id = $1'];
        const params = [userId];
        let i = 2;

        // filter
        const f = String(filter || 'all').toLowerCase();
        if (f === 'unread') {
            conds.push(`n.notification_status = 0`);
        } else if (f === 'archived') {
            conds.push(`n.notification_status = 2`);
        } else if (['follow', 'like', 'comment', 'dm'].includes(f)) {
            const typeMap = { follow: 0, like: 1, comment: [2, 3], dm: 5 };
            const t = typeMap[f];
            if (Array.isArray(t)) {
                conds.push(`n.notification_type = ANY($${i++}::smallint[])`);
                params.push(t);
            } else {
                conds.push(`n.notification_type = $${i++}::smallint`);
                params.push(t);
            }
        }
        // 'all' → filtre yok

        // Cursor (created_at DESC)
        if (decoded) {
            conds.push(`n.created_at < $${i++}`);
            params.push(decoded.createdAt);
        }

        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT n.id, n.recipient_user_id, n.actor_user_id, n.notification_type,
                    n.notification_status, n.post_id, n.comment_id, n.thread_id,
                    n.payload, n.created_at, n.read_at, n.archived_at,
                    u.user_name AS actor_username, u.full_name AS actor_full_name
             FROM nolbir_flutter.user_notifications n
             LEFT JOIN nolbir_flutter.users u ON u.id = n.actor_user_id
             WHERE ${conds.join(' AND ')}
             ORDER BY n.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        // Okunmamış toplam sayı (filtreden bağımsız)
        const { rows: unreadRows } = await pg().query(
            `SELECT COUNT(*) AS n FROM nolbir_flutter.user_notifications
             WHERE recipient_user_id = $1 AND notification_status = 0`,
            [userId]
        );

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        const typeLabels = ['FOLLOW', 'LIKE', 'COMMENT', 'COMMENT_REPLY', 'MENTION', 'DM'];
        const items = page.map((r) => ({
            notification_id: Number(r.id),
            type: typeLabels[Number(r.notification_type)] || 'UNKNOWN',
            type_code: Number(r.notification_type),
            status: Number(r.notification_status) === 0 ? 'UNREAD' : Number(r.notification_status) === 1 ? 'READ' : 'ARCHIVED',
            actor: r.actor_user_id ? {
                user_id: Number(r.actor_user_id),
                user_name: r.actor_username,
                full_name: r.actor_full_name,
            } : null,
            post_id: r.post_id,
            comment_id: r.comment_id ? Number(r.comment_id) : null,
            thread_id: r.thread_id,
            payload: r.payload,
            created_at: r.created_at,
            read_at: r.read_at,
        }));

        return {
            items,
            count: items.length,
            unread_count: Number(unreadRows[0].n),
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Okundu olarak işaretle
    async function markNotificationRead({ userId, notificationId }) {
        const { rows } = await pg().query(
            `UPDATE nolbir_flutter.user_notifications
             SET notification_status = 1,
                 read_at = COALESCE(read_at, CURRENT_TIMESTAMP)
             WHERE id = $1 AND recipient_user_id = $2 AND notification_status = 0
             RETURNING id, read_at`,
            [notificationId, userId]
        );
        if (!rows[0]) {
            // zaten okunmuş veya yok → idempotent
            return { updated: false };
        }
        return { updated: true, read_at: rows[0].read_at };
    }

    // Hepsini okundu olarak işaretle
    async function markAllNotificationsRead({ userId }) {
        const { rowCount } = await pg().query(
            `UPDATE nolbir_flutter.user_notifications
             SET notification_status = 1,
                 read_at = COALESCE(read_at, CURRENT_TIMESTAMP)
             WHERE recipient_user_id = $1 AND notification_status = 0`,
            [userId]
        );
        return { updated: rowCount };
    }

    // Arşivle
    async function archiveNotification({ userId, notificationId }) {
        const { rows } = await pg().query(
            `UPDATE nolbir_flutter.user_notifications
             SET notification_status = 2,
                 archived_at = CURRENT_TIMESTAMP
             WHERE id = $1 AND recipient_user_id = $2 AND notification_status IN (0, 1)
             RETURNING id`,
            [notificationId, userId]
        );
        return { archived: rows.length > 0 };
    }

    // Okunmamış sayısı (rozet için)
    async function countUnreadNotifications({ userId }) {
        const { rows } = await pg().query(
            `SELECT COUNT(*) AS n FROM nolbir_flutter.user_notifications
             WHERE recipient_user_id = $1 AND notification_status = 0`,
            [userId]
        );
        return { unread_count: Number(rows[0].n) };
    }

    // ============================================================
    //  ARAMA FONKSİYONLARI
    // ============================================================

    // Kullanıcı ara: user_name (unique) veya full_name (partial)
    async function searchUsersV2({ q, limit, cursor }) {
        const term = String(q || '').trim();
        if (term.length < 2) {
            throw Object.assign(new Error('Arama en az 2 karakter olmalı.'), { statusCode: 400 });
        }
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        // WHERE params
        const params = [`%${term}%`, `%${term}%`];
        let i = 3;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND u.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }

        // SELECT sorgusunda $num'lar dinamik: exact, prefix, limit
        const exactIdx = i; const prefixIdx = i + 1; const limitIdx = i + 2;
        const queryParams = [...params, term, `${term}%`, lim + 1];

        const { rows } = await pg().query(
            `SELECT u.id, u.user_name, u.full_name, u.is_active, u.created_at
             FROM nolbir_flutter.users u
             WHERE u.is_active = true
               AND (u.user_name ILIKE $1 OR u.full_name ILIKE $2)
               ${cursorClause}
             ORDER BY
               CASE
                 WHEN LOWER(u.user_name) = LOWER($${exactIdx}) THEN 0
                 WHEN u.user_name ILIKE $${prefixIdx} THEN 1
                 ELSE 2
               END,
               u.created_at DESC
             LIMIT $${limitIdx}`,
            queryParams
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((r) => ({
                user_id: Number(r.id),
                user_name: r.user_name,
                full_name: r.full_name,
                created_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Post/reel ara — Mongo text index (caption)
    async function searchPosts({ q, limit, cursor, postType }) {
        const term = String(q || '').trim();
        if (term.length < 2) {
            throw Object.assign(new Error('Arama en az 2 karakter olmalı.'), { statusCode: 400 });
        }
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        const mongo = fastify.mongo.db;
        const filter = {
            postStatus: 1,
            visibility: { $in: [0, 1] },
            $text: { $search: term },
        };
        if (postType === 0 || postType === 1) {
            filter.postType = postType;
        }
        if (decoded) {
            filter.$or = [
                { createdAt: { $lt: decoded.createdAt } },
                { createdAt: decoded.createdAt, _id: { $lt: decoded.id } },
            ];
        }

        const rows = await mongo.collection('social_posts')
            .find(filter, { projection: { score: { $meta: 'textScore' } } })
            .sort({ score: { $meta: 'textScore' }, createdAt: -1 })
            .limit(lim + 1)
            .toArray();

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        if (page.length === 0) {
            return { items: [], count: 0, next_cursor: null, has_more: false };
        }

        const postIds = page.map((p) => p.id);

        // Post sayaçları (Postgres)
        const { rows: counts } = await pg().query(
            `SELECT id, like_count, comment_count, view_count
             FROM nolbir_flutter.social_posts
             WHERE id = ANY($1::uuid[])`,
            [postIds]
        );
        const countMap = {};
        for (const c of counts) countMap[c.id] = c;

        // Kapak asset (media_role=0)
        const { rows: mediaRows } = await pg().query(
            `SELECT DISTINCT ON (post_id) post_id, media_asset_id
             FROM nolbir_flutter.social_post_media
             WHERE post_id = ANY($1::uuid[]) AND media_role = 0
             ORDER BY post_id, sort_order`,
            [postIds]
        );
        const coverByPost = {};
        for (const m of mediaRows) coverByPost[m.post_id] = m.media_asset_id;

        const assetMap = await fetchAssetUrls(Object.values(coverByPost), { requesterUserId: null });

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.createdAt, last._id.toString());
        }

        return {
            items: page.map((p) => ({
                post_id: p.id,
                author_user_id: Number(p.authorUserId),
                post_type: Number(p.postType),
                caption: p.caption || null,
                created_at: p.createdAt,
                like_count: Number((countMap[p.id] || {}).like_count || 0),
                comment_count: Number((countMap[p.id] || {}).comment_count || 0),
                view_count: Number((countMap[p.id] || {}).view_count || 0),
                cover: coverByPost[p.id]
                    ? (assetMap[coverByPost[p.id]] || { asset_id: coverByPost[p.id], url: null, ready: false })
                    : null,
                score: p.score,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // İlan ara (Postgres ILIKE) — zaten `listSecondHandListings`'te `q` var
    // Bu fonksiyon daha genel bir arama (tüm kategoriler) sunar.
    async function searchSecondHandListings({ q, limit, cursor }) {
        // Zaten listSecondHandListings `q` destekliyor; burada sadece sarmalayıcı
        return listSecondHandListings({
            requesterUserId: null,
            filters: { q },
            limit,
            cursor,
        });
    }

    // Genel arama — 3 kategoride paralel
    async function globalSearch({ q, limit, cursor, types }) {
        const term = String(q || '').trim();
        if (term.length < 2) {
            throw Object.assign(new Error('Arama en az 2 karakter olmalı.'), { statusCode: 400 });
        }
        const lim = Math.min(20, Math.max(1, Number(limit) || 10));
        const wanted = Array.isArray(types) && types.length > 0
            ? new Set(types)
            : new Set(['users', 'posts', 'listings']);

        const tasks = [];
        if (wanted.has('users')) {
            tasks.push(searchUsersV2({ q, limit: lim, cursor: null }).then((r) => ({ type: 'users', result: r })).catch((e) => ({ type: 'users', error: e.message })));
        }
        if (wanted.has('posts')) {
            tasks.push(searchPosts({ q, limit: lim, cursor: null }).then((r) => ({ type: 'posts', result: r })).catch((e) => ({ type: 'posts', error: e.message })));
        }
        if (wanted.has('listings')) {
            tasks.push(searchSecondHandListings({ q, limit: lim, cursor: null }).then((r) => ({ type: 'listings', result: r })).catch((e) => ({ type: 'listings', error: e.message })));
        }

        const results = await Promise.all(tasks);
        const out = {};
        for (const r of results) {
            if (r.error) out[r.type] = { items: [], count: 0, error: r.error };
            else out[r.type] = r.result;
        }
        return out;
    }

    // ============================================================
    // MODERASYON
    // ============================================================

    // Şikayet et
    async function reportContent({ reporterUserId, targetType, targetId, reasonCode, reasonDescription, evidenceMediaIds }) {
        await assertUserActive(reporterUserId);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_report_content($1, $2, $3, $4, $5, $6::uuid[])`,
                [reporterUserId, targetType, String(targetId), reasonCode, reasonDescription || null, evidenceMediaIds || []]
            );
            await client.query('COMMIT');
            return { reported: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            if (err.code === '23505') {  // unique violation (uq_report_reporter_target)
                throw Object.assign(new Error('Bu içeriği zaten şikayet ettiniz.'), { statusCode: 409, code: 'ALREADY_REPORTED' });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    // Şikayetleri listele (moderatör)
    async function listReports({ moderatorUserId, status, targetType, limit, cursor }) {
        // Moderatör yetkisi kontrolü
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1) AS is_mod`,
            [moderatorUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const conds = [];
        const params = [];
        let i = 1;

        if (status != null) {
            conds.push(`r.report_status = $${i++}::smallint`);
            params.push(Number(status));
        }
        if (targetType != null) {
            conds.push(`r.target_type = $${i++}::smallint`);
            params.push(Number(targetType));
        }
        if (decoded) {
            conds.push(`r.created_at < $${i++}`);
            params.push(decoded.createdAt);
        }
        const where = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT r.id, r.reporter_user_id, r.target_type, r.target_id,
                    r.reason_code, r.reason_description, r.report_status,
                    r.reviewed_by_user_id, r.reviewed_at, r.moderation_action_id,
                    r.evidence_media_ids, r.created_at,
                    u.user_name AS reporter_username, u.full_name AS reporter_full_name
             FROM nolbir_flutter.content_reports r
             JOIN nolbir_flutter.users u ON u.id = r.reporter_user_id
             ${where}
             ORDER BY r.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((r) => ({
                report_id: Number(r.id),
                reporter: {
                    user_id: Number(r.reporter_user_id),
                    user_name: r.reporter_username,
                    full_name: r.reporter_full_name,
                },
                target_type: Number(r.target_type),
                target_id: r.target_id,
                reason_code: Number(r.reason_code),
                reason_description: r.reason_description,
                report_status: Number(r.report_status),
                reviewed_by_user_id: r.reviewed_by_user_id ? Number(r.reviewed_by_user_id) : null,
                reviewed_at: r.reviewed_at,
                moderation_action_id: r.moderation_action_id ? Number(r.moderation_action_id) : null,
                evidence_media_ids: r.evidence_media_ids,
                created_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Şikayeti incele (moderatör)
    async function moderateReport({ moderatorUserId, reportId, decision, actionType, reason }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_moderate_report($1, $2, $3, $4, $5)`,
                [reportId, moderatorUserId, decision, actionType || null, reason || null]
            );
            await client.query('COMMIT');
            return { moderated: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcı banla (moderatör)
    async function banUser({ moderatorUserId, userId, banType, reason, expiresAt, metadata }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_ban_user($1, $2, $3, $4, $5, $6::jsonb)`,
                [userId, moderatorUserId, banType, reason, expiresAt || null, metadata || {}]
            );
            const { rows } = await client.query(
                `SELECT id, user_id, ban_type, ban_status, reason, banned_at, expires_at
                 FROM nolbir_flutter.user_bans
                 WHERE user_id = $1 AND ban_status = 0
                 ORDER BY banned_at DESC LIMIT 1`,
                [userId]
            );
            await client.query('COMMIT');
            return rows[0] ? {
                ban_id: Number(rows[0].id),
                user_id: Number(rows[0].user_id),
                ban_type: Number(rows[0].ban_type),
                reason: rows[0].reason,
                banned_at: rows[0].banned_at,
                expires_at: rows[0].expires_at,
            } : { banned: false };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Ban kaldır (moderatör)
    async function unbanUser({ moderatorUserId, banId, revocationReason }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_unban_user($1, $2, $3)`,
                [banId, moderatorUserId, revocationReason || null]
            );
            await client.query('COMMIT');
            return { unbanned: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcının aktif banı var mı? (public kontrol)
    async function checkUserBan({ userId }) {
        const { rows } = await pg().query(
            `SELECT ban_id, ban_type, reason, banned_at, expires_at
             FROM nolbir_flutter.fn_get_active_ban($1)`,
            [userId]
        );
        if (!rows[0]) return { banned: false };
        return {
            banned: true,
            ban_id: Number(rows[0].ban_id),
            ban_type: Number(rows[0].ban_type),
            reason: rows[0].reason,
            banned_at: rows[0].banned_at,
            expires_at: rows[0].expires_at,
        };
    }

    // Moderasyon eylem log'u (moderatör)
    async function listModerationActions({ moderatorUserId, limit, cursor }) {
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1) AS is_mod`,
            [moderatorUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [];
        let i = 1;
        let cursorClause = '';
        if (decoded) {
            cursorClause = `WHERE a.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT a.id, a.moderator_user_id, a.action_type, a.target_type, a.target_id,
                    a.report_id, a.reason, a.metadata, a.created_at,
                    u.user_name AS moderator_username, u.full_name AS moderator_full_name
             FROM nolbir_flutter.moderation_actions a
             JOIN nolbir_flutter.users u ON u.id = a.moderator_user_id
             ${cursorClause}
             ORDER BY a.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((a) => ({
                action_id: Number(a.id),
                moderator: {
                    user_id: Number(a.moderator_user_id),
                    user_name: a.moderator_username,
                    full_name: a.moderator_full_name,
                },
                action_type: Number(a.action_type),
                target_type: a.target_type != null ? Number(a.target_type) : null,
                target_id: a.target_id,
                report_id: a.report_id ? Number(a.report_id) : null,
                reason: a.reason,
                metadata: a.metadata,
                created_at: a.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // ============================================================
    // FRIENDSHIP (TINDER)
    // ============================================================

    // Swipe keşif feed'i — A'nın göreceği kişiler
    async function listSwipeCandidates({ requesterUserId, limit, cursor }) {
        await assertUserActive(requesterUserId);
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));

        // A'nın daha önce swipe ettiği kişileri hariç tut
        const { rows } = await pg().query(
            `SELECT u.id AS user_id, u.user_name, u.full_name, u.is_active,
                    (SELECT COUNT(*) FROM nolbir_flutter.user_gallery_photos g
                     WHERE g.user_id = u.id AND g.slot_status = 0) AS gallery_count,
                    (SELECT g.id FROM nolbir_flutter.user_gallery_photos g
                     WHERE g.user_id = u.id AND g.slot_status = 0 AND g.is_primary = true
                     LIMIT 1) AS primary_gallery_id
             FROM nolbir_flutter.users u
             WHERE u.is_active = true
               AND u.id <> $1
               AND NOT EXISTS (
                   SELECT 1 FROM nolbir_flutter.friendship_swipes s
                   WHERE s.user_id = $1 AND s.target_user_id = u.id
               )
               AND NOT EXISTS (
                   SELECT 1 FROM nolbir_flutter.user_bans b
                   WHERE b.user_id = u.id AND b.ban_status = 0
                     AND (b.ban_type = 1 OR b.expires_at > CURRENT_TIMESTAMP)
               )
               AND EXISTS (
                   SELECT 1 FROM nolbir_flutter.user_gallery_photos g
                   WHERE g.user_id = u.id AND g.slot_status = 0
               )
             ORDER BY u.created_at DESC
             LIMIT $2`,
            [requesterUserId, lim + 1]
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        // Galeri foto URL'leri (toplu)
        const galleryIds = page.map((r) => r.primary_gallery_id).filter(Boolean);
        let galleryAssets = {};
        if (galleryIds.length > 0) {
            const { rows: mediaRows } = await pg().query(
                `SELECT g.user_id, g.media_asset_id
                 FROM nolbir_flutter.user_gallery_photos g
                 WHERE g.id = ANY($1::bigint[])`,
                [galleryIds]
            );
            const assetIds = mediaRows.map((m) => m.media_asset_id);
            const assetMap = await fetchAssetUrls(assetIds, { requesterUserId: null });
            for (const m of mediaRows) {
                galleryAssets[m.user_id] = assetMap[m.media_asset_id] || null;
            }
        }

        // Kullanıcının tüm galeri fotoğraflarını çek (kart için 10 foto)
        const userIds = page.map((r) => r.user_id);
        const { rows: allGalleryRows } = await pg().query(
            `SELECT g.user_id, g.media_asset_id, g.slot_no, g.caption, g.is_primary
             FROM nolbir_flutter.user_gallery_photos g
             WHERE g.user_id = ANY($1::int[]) AND g.slot_status = 0
             ORDER BY g.user_id, g.sort_order, g.slot_no`,
            [userIds]
        );
        const galleryByUser = {};
        for (const r of allGalleryRows) {
            if (!galleryByUser[r.user_id]) galleryByUser[r.user_id] = [];
            galleryByUser[r.user_id].push({
                media_asset_id: r.media_asset_id,
                slot_no: Number(r.slot_no),
                caption: r.caption,
                is_primary: r.is_primary,
            });
        }
        const allAssetIds = allGalleryRows.map((r) => r.media_asset_id);
        const assetMap = await fetchAssetUrls(allAssetIds, { requesterUserId: null });

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at || new Date(), last.user_id);
        }

        return {
            items: page.map((r) => ({
                user_id: Number(r.user_id),
                user_name: r.user_name,
                full_name: r.full_name,
                gallery_count: Number(r.gallery_count),
                photos: (galleryByUser[r.user_id] || []).map((g) => ({
                    ...g,
                    ...(assetMap[g.media_asset_id] || { url: null, ready: false }),
                })),
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Swipe et
    async function swipeUser({ requesterUserId, targetUserId, action }) {
        await assertUserActive(requesterUserId);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT * FROM nolbir_flutter.fn_swipe_user($1, $2, $3)`,
                [requesterUserId, targetUserId, action]
            );
            const { o_matched, o_friendship_id } = rows[0];
            await client.query('COMMIT');
            return {
                swipe_recorded: true,
                matched: o_matched,
                friendship_id: o_friendship_id ? Number(o_friendship_id) : null,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Arkadaşlıktan çık
    async function unfriendUser({ requesterUserId, friendUserId }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT * FROM nolbir_flutter.fn_unfriend_user($1, $2)`,
                [requesterUserId, friendUserId]
            );
            const { o_ended } = rows[0];
            await client.query('COMMIT');
            return { ended: o_ended };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Arkadaş listesi
    async function listFriends({ requesterUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        const params = [requesterUserId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND f.matched_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT f.id AS friendship_id, f.matched_at,
                    CASE WHEN f.user_a_id = $1 THEN f.user_b_id ELSE f.user_a_id END AS friend_user_id,
                    u.user_name, u.full_name, u.is_active
             FROM nolbir_flutter.friendships f
             JOIN nolbir_flutter.users u ON u.id =
                CASE WHEN f.user_a_id = $1 THEN f.user_b_id ELSE f.user_a_id END
             WHERE (f.user_a_id = $1 OR f.user_b_id = $1)
               AND f.status = 0
               ${cursorClause}
             ORDER BY f.matched_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.matched_at, last.friendship_id);
        }

        return {
            items: page.map((r) => ({
                friendship_id: Number(r.friendship_id),
                friend_user_id: Number(r.friend_user_id),
                user_name: r.user_name,
                full_name: r.full_name,
                matched_at: r.matched_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Arkadaşlık durumu (A → B)
    async function checkFriendshipStatus({ requesterUserId, targetUserId }) {
        const a = Math.min(requesterUserId, targetUserId);
        const b = Math.max(requesterUserId, targetUserId);
        const { rows } = await pg().query(
            `SELECT status, matched_at FROM nolbir_flutter.friendships
             WHERE user_a_id = $1 AND user_b_id = $2`,
            [a, b]
        );
        const { rows: swipeRows } = await pg().query(
            `SELECT
                (SELECT action FROM nolbir_flutter.friendship_swipes
                 WHERE user_id = $1 AND target_user_id = $2) AS my_action,
                (SELECT action FROM nolbir_flutter.friendship_swipes
                 WHERE user_id = $2 AND target_user_id = $1) AS their_action`,
            [requesterUserId, targetUserId]
        );
        return {
            is_friend: rows[0] ? Number(rows[0].status) === 0 : false,
            matched_at: rows[0]?.matched_at || null,
            friendship_status: rows[0] ? Number(rows[0].status) : null,
            i_liked: swipeRows[0]?.my_action === 0,
            they_liked: swipeRows[0]?.their_action === 0,
        };
    }

    // ============================================================
    // KANAL SİSTEMİ
    // ============================================================

    async function createChannel({ ownerUserId, channelName, channelHandle, description, countryCode }) {
        await assertUserActive(ownerUserId);
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_create_channel($1, $2, $3, $4, $5) AS channel_id`,
            [ownerUserId, channelName, channelHandle, description || null, countryCode || null]
        );
        return { channel_id: rows[0].channel_id };
    }

    async function getChannel({ channelId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT c.id, c.owner_user_id, c.channel_name, c.channel_handle, c.description,
                    c.avatar_media_id, c.banner_media_id, c.country_code,
                    c.subscriber_count, c.video_count, c.is_active, c.is_public,
                    c.created_at,
                    u.user_name AS owner_username, u.full_name AS owner_full_name
             FROM nolbir_flutter.channels c
             JOIN nolbir_flutter.users u ON u.id = c.owner_user_id
             WHERE c.id = $1`,
            [channelId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kanal bulunamadı.'), { statusCode: 404 });
        const c = rows[0];

        // Private kanal kontrolü
        if (!c.is_public && Number(c.owner_user_id) !== requesterUserId) {
            throw Object.assign(new Error('Bu kanal özel.'), { statusCode: 403, code: 'PRIVATE_CHANNEL' });
        }

        // Abone miyim?
        let isSubscribed = false;
        if (requesterUserId) {
            const { rows: sub } = await pg().query(
                `SELECT 1 FROM nolbir_flutter.channel_subscriptions
                 WHERE channel_id = $1 AND subscriber_user_id = $2 LIMIT 1`,
                [channelId, requesterUserId]
            );
            isSubscribed = sub.length > 0;
        }

        return {
            channel_id: c.id,
            owner: {
                user_id: Number(c.owner_user_id),
                user_name: c.owner_username,
                full_name: c.owner_full_name,
            },
            channel_name: c.channel_name,
            channel_handle: c.channel_handle,
            description: c.description,
            avatar_media_id: c.avatar_media_id,
            banner_media_id: c.banner_media_id,
            country_code: c.country_code ? Number(c.country_code) : null,
            subscriber_count: Number(c.subscriber_count),
            video_count: Number(c.video_count),
            is_active: c.is_active,
            is_public: c.is_public,
            is_subscribed: isSubscribed,
            created_at: c.created_at,
        };
    }

    async function listChannels({ requesterUserId, ownerUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);
        const conds = ['c.is_active = true'];
        const params = [];
        let i = 1;

        if (ownerUserId != null) {
            conds.push(`c.owner_user_id = $${i++}`);
            params.push(Number(ownerUserId));
        } else {
            // Public kanallar (kendi özel kanallarım hariç)
            conds.push(`(c.is_public = true OR c.owner_user_id = $${i++})`);
            params.push(requesterUserId || 0);
        }
        if (decoded) {
            conds.push(`c.created_at < $${i++}`);
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT c.id, c.owner_user_id, c.channel_name, c.channel_handle,
                    c.subscriber_count, c.video_count, c.is_public, c.created_at
             FROM nolbir_flutter.channels c
             WHERE ${conds.join(' AND ')}
             ORDER BY c.subscriber_count DESC, c.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }
        return {
            items: page.map((c) => ({
                channel_id: c.id,
                owner_user_id: Number(c.owner_user_id),
                channel_name: c.channel_name,
                channel_handle: c.channel_handle,
                subscriber_count: Number(c.subscriber_count),
                video_count: Number(c.video_count),
                is_public: c.is_public,
                created_at: c.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Kanal videosu yükle (uzun video — kategori 27)
    async function uploadChannelVideo({ ownerUserId, channelId, title, description, file }) {
        await assertUserActive(ownerUserId);
        if (!file) throw Object.assign(new Error('Video zorunlu.'), { statusCode: 400 });

        // Sahiplik kontrolü
        const { rows: chk } = await pg().query(
            `SELECT owner_user_id, is_active FROM nolbir_flutter.channels WHERE id = $1`,
            [channelId]
        );
        if (!chk[0]) throw Object.assign(new Error('Kanal bulunamadı.'), { statusCode: 404 });
        if (!chk[0].is_active) throw Object.assign(new Error('Kanal aktif değil.'), { statusCode: 403 });
        if (Number(chk[0].owner_user_id) !== ownerUserId) {
            throw Object.assign(new Error('Bu kanal size ait değil.'), { statusCode: 403, code: 'NOT_OWNER' });
        }

        const mimeMap = { 'video/mp4': 3, 'video/webm': 7 };
        const mimeCode = mimeMap[file.mimetype];
        if (mimeCode === undefined) {
            throw Object.assign(new Error('Yalnızca MP4 veya WebM kabul edilir.'), { statusCode: 415 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Media yükle (quarantine → Python worker scan/promote/transcode yapar)
            const assetId = await uploadAndPromote({
                ownerUserId, category: CAT.CHANNEL_VIDEO,
                purpose: PURPOSE.CHANNEL_VIDEO_CONTENT,
                fileName: file.fileName, buffer: file.buffer,
                contentType: file.mimetype, mimeTypeCode: mimeCode,
                entityType: 35, entityId: channelId,   // entity_type: CHANNEL (yeni)
                visibility: 1,
                maxBytes: LIMITS.channelVideoMaxBytes,
            });

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.channel_videos
                    (channel_id, media_asset_id, title, description, video_status)
                 VALUES ($1, $2, $3, $4, 1)
                 RETURNING id, published_at`,
                [channelId, assetId, title || null, description || null]
            );

            await client.query('COMMIT');
            return {
                video_id: rows[0].id,
                media_asset_id: assetId,
                channel_id: channelId,
                published_at: rows[0].published_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kanal videolarını listele (playlist)
    async function listChannelVideos({ channelId, limit, cursor, requesterUserId }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        // Kanal erişim kontrolü
        const { rows: chk } = await pg().query(
            `SELECT owner_user_id, is_public FROM nolbir_flutter.channels WHERE id = $1 AND is_active = true`,
            [channelId]
        );
        if (!chk[0]) throw Object.assign(new Error('Kanal bulunamadı.'), { statusCode: 404 });
        if (!chk[0].is_public && Number(chk[0].owner_user_id) !== requesterUserId) {
            throw Object.assign(new Error('Bu kanal özel.'), { statusCode: 403 });
        }

        const conds = ['v.channel_id = $1', 'v.video_status = 1'];
        const params = [channelId];
        let i = 2;
        if (decoded) {
            conds.push(`v.published_at < $${i++}`);
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT v.id, v.media_asset_id, v.title, v.description, v.duration_seconds,
                    v.thumbnail_object_key, v.view_count, v.like_count, v.comment_count,
                    v.published_at
             FROM nolbir_flutter.channel_videos v
             WHERE ${conds.join(' AND ')}
             ORDER BY v.published_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        const assetIds = page.map((v) => v.media_asset_id);
        const assetMap = await fetchAssetUrls(assetIds, { requesterUserId });

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.published_at, last.id);
        }

        return {
            items: page.map((v) => ({
                video_id: v.id,
                title: v.title,
                description: v.description,
                duration_seconds: v.duration_seconds ? Number(v.duration_seconds) : null,
                view_count: Number(v.view_count),
                like_count: Number(v.like_count),
                comment_count: Number(v.comment_count),
                published_at: v.published_at,
                media: assetMap[v.media_asset_id] || { asset_id: v.media_asset_id, url: null, ready: false },
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Video detay (view count artırır)
    async function getChannelVideo({ videoId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT v.id, v.channel_id, v.media_asset_id, v.title, v.description,
                    v.duration_seconds, v.thumbnail_object_key,
                    v.view_count, v.like_count, v.dislike_count, v.comment_count,
                    v.video_status, v.published_at,
                    c.owner_user_id, c.channel_name, c.channel_handle, c.is_public
             FROM nolbir_flutter.channel_videos v
             JOIN nolbir_flutter.channels c ON c.id = v.channel_id
             WHERE v.id = $1`,
            [videoId]
        );
        if (!rows[0]) throw Object.assign(new Error('Video bulunamadı.'), { statusCode: 404 });
        const v = rows[0];
        if (!v.is_public && Number(v.owner_user_id) !== requesterUserId) {
            throw Object.assign(new Error('Bu video özel kanalda.'), { statusCode: 403 });
        }

        // View count artır (fire-and-forget)
        pg().query(`SELECT nolbir_flutter.fn_increment_channel_video_view($1)`, [videoId])
            .catch((e) => fastify.log.warn({ err: e.message }, 'view artırılamadı'));

        const assetMap = await fetchAssetUrls([v.media_asset_id], { requesterUserId });

        return {
            video_id: v.id,
            channel: {
                channel_id: v.channel_id,
                channel_name: v.channel_name,
                channel_handle: v.channel_handle,
            },
            title: v.title,
            description: v.description,
            duration_seconds: v.duration_seconds ? Number(v.duration_seconds) : null,
            view_count: Number(v.view_count) + 1,
            like_count: Number(v.like_count),
            comment_count: Number(v.comment_count),
            video_status: Number(v.video_status),
            published_at: v.published_at,
            media: assetMap[v.media_asset_id] || { asset_id: v.media_asset_id, url: null, ready: false },
        };
    }

    // Abone ol
    async function subscribeChannel({ requesterUserId, channelId }) {
        await assertUserActive(requesterUserId);
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_subscribe_channel($1, $2) AS subscribed`,
            [requesterUserId, channelId]
        );
        return { subscribed: rows[0].subscribed };
    }

    // Abonelikten çık
    async function unsubscribeChannel({ requesterUserId, channelId }) {
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_unsubscribe_channel($1, $2) AS unsubscribed`,
            [requesterUserId, channelId]
        );
        return { unsubscribed: rows[0].unsubscribed };
    }

    // Kullanıcının abone olduğu kanallar
    async function listMySubscriptions({ requesterUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);
        const params = [requesterUserId];
        let i = 2;
        let cursorClause = '';
        if (decoded) {
            cursorClause = ` AND s.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT s.id AS subscription_id, s.channel_id, s.created_at,
                    c.channel_name, c.channel_handle, c.subscriber_count, c.video_count
             FROM nolbir_flutter.channel_subscriptions s
             JOIN nolbir_flutter.channels c ON c.id = s.channel_id
             WHERE s.subscriber_user_id = $1 AND c.is_active = true
               ${cursorClause}
             ORDER BY s.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.subscription_id);
        }
        return {
            items: page.map((r) => ({
                subscription_id: Number(r.subscription_id),
                channel_id: r.channel_id,
                channel_name: r.channel_name,
                channel_handle: r.channel_handle,
                subscriber_count: Number(r.subscriber_count),
                video_count: Number(r.video_count),
                subscribed_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Playlist oluştur
    async function createPlaylist({ requesterUserId, channelId, playlistName, description, visibility }) {
        const { rows: chk } = await pg().query(
            `SELECT owner_user_id FROM nolbir_flutter.channels WHERE id = $1 AND is_active = true`,
            [channelId]
        );
        if (!chk[0]) throw Object.assign(new Error('Kanal bulunamadı.'), { statusCode: 404 });
        if (Number(chk[0].owner_user_id) !== requesterUserId) {
            throw Object.assign(new Error('Bu kanal size ait değil.'), { statusCode: 403 });
        }
        const { rows } = await pg().query(
            `INSERT INTO nolbir_flutter.channel_playlists
                (channel_id, playlist_name, description, playlist_visibility)
             VALUES ($1, $2, $3, $4)
             RETURNING id, created_at`,
            [channelId, playlistName, description || null, visibility ?? 0]
        );
        return { playlist_id: rows[0].id, channel_id: channelId, created_at: rows[0].created_at };
    }

    // Playlist'e video ekle
    async function addPlaylistItem({ requesterUserId, playlistId, videoId, sortOrder }) {
        const { rows: chk } = await pg().query(
            `SELECT p.channel_id, c.owner_user_id
             FROM nolbir_flutter.channel_playlists p
             JOIN nolbir_flutter.channels c ON c.id = p.channel_id
             WHERE p.id = $1`,
            [playlistId]
        );
        if (!chk[0] || Number(chk[0].owner_user_id) !== requesterUserId) {
            throw Object.assign(new Error('Playlist bulunamadı veya size ait değil.'), { statusCode: 403 });
        }
        const { rows } = await pg().query(
            `INSERT INTO nolbir_flutter.channel_playlist_items (playlist_id, video_id, sort_order)
             VALUES ($1, $2, $3)
             ON CONFLICT (playlist_id, video_id) DO UPDATE SET sort_order = EXCLUDED.sort_order
             RETURNING id, added_at`,
            [playlistId, videoId, sortOrder || 0]
        );
        return { item_id: Number(rows[0].id), added_at: rows[0].added_at };
    }

    // Playlist listesi (kanal bazlı)
    async function listChannelPlaylists({ channelId, requesterUserId }) {
        const { rows: chk } = await pg().query(
            `SELECT owner_user_id, is_public FROM nolbir_flutter.channels WHERE id = $1`,
            [channelId]
        );
        if (!chk[0]) throw Object.assign(new Error('Kanal bulunamadı.'), { statusCode: 404 });
        const isOwner = Number(chk[0].owner_user_id) === requesterUserId;
        const { rows } = await pg().query(
            `SELECT id, playlist_name, description, playlist_visibility, item_count, sort_order, created_at
             FROM nolbir_flutter.channel_playlists
             WHERE channel_id = $1 AND is_active = true
               AND (playlist_visibility <> 2 OR $2 = true)
             ORDER BY sort_order, created_at DESC`,
            [channelId, isOwner]
        );
        return {
            items: rows.map((p) => ({
                playlist_id: p.id,
                playlist_name: p.playlist_name,
                description: p.description,
                visibility: Number(p.playlist_visibility),
                item_count: Number(p.item_count),
                created_at: p.created_at,
            })),
            count: rows.length,
        };
    }

    return {
        CAT, PURPOSE,
        createReel, createPhotoPost, createStory, setProfilePhoto,
        sendDirectMessage, createSecondHandListing, deleteMediaAsset,
        addGalleryPhoto, removeGalleryPhoto, replaceGalleryPhoto,
        reorderGalleryPhotos, setPrimaryGalleryPhoto, getGallery,
        listReelsFeed, listPostsFeed, listStoriesFeed,
        listDmThreads, listDmMessages, getAssetUrl,
        getSecondHandListing, listSecondHandListings, listMySecondHandListings,
        followUser, unfollowUser, listFollowing, listFollowers, getFollowStats,
        likePost, unlikePost, recordPostView, addComment, deleteComment,
        listComments, checkPostLikeStatus, listPostLikers,
        listUserNotifications, markNotificationRead, markAllNotificationsRead,
        archiveNotification, countUnreadNotifications, searchUsers: searchUsersV2,
        searchPosts, searchSecondHandListings, globalSearch,
        reportContent, listReports, moderateReport,
        banUser, unbanUser, checkUserBan, listModerationActions,
        listSwipeCandidates, swipeUser, unfriendUser, listFriends, checkFriendshipStatus,
        createChannel, getChannel, listChannels,
        uploadChannelVideo, listChannelVideos, getChannelVideo,
        subscribeChannel, unsubscribeChannel, listMySubscriptions,
        createPlaylist, addPlaylistItem, listChannelPlaylists,
    };
}

module.exports = mediaService;