// src/services/media/second_hand_service.js
//
// İkinci el ilanlar: oluşturma, detay, listeleme, kendi ilanlar.

const {
    CAT, PURPOSE, LIMITS, MAX_FEED_LIMIT, DEFAULT_FEED_LIMIT,
    assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls
} = require('./helper');

function secondHandService(fastify, upload) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    // ============================================================
    // İKİNCİ EL İLAN
    // ============================================================
    async function createSecondHandListing({ userId, fields, files: fileList }) {
        await assertUserActive(pg(), userId);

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
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId });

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
        const assetMap = await fetchAssetUrls(pg(), files(), coverAssetIds, { requesterUserId });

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

        const assetMap = await fetchAssetUrls(pg(), files(), Object.values(coverByListing), { requesterUserId });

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

    // İlan güncelle (sadece sahibi)
    async function updateSecondHandListing({ userId, listingId, fields }) {
        await assertUserActive(pg(), userId);

        const { rows: chk } = await pg().query(
            `SELECT id, seller_user_id, listing_status FROM nolbir_flutter.second_hand_listings
             WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
            [listingId]
        );
        if (!chk[0]) throw Object.assign(new Error('İlan bulunamadı.'), { statusCode: 404 });
        if (Number(chk[0].seller_user_id) !== userId) {
            throw Object.assign(new Error('Bu ilan size ait değil.'), { statusCode: 403, code: 'NOT_OWNER' });
        }
        if (Number(chk[0].listing_status) === 3 || Number(chk[0].listing_status) === 4) {
            throw Object.assign(new Error('Bu ilan artık düzenlenemez.'), { statusCode: 409 });
        }

        const allowed = {
            title: 'string:200',
            description: 'string:5000',
            category_code: 'int',
            country_code: 'int',
            price: 'string:30',
            currency: 'int',
            item_condition: 'int',
            location_city: 'string:150',
            location_lat: 'string:20',
            location_lng: 'string:20',
        };
        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`),
                    { statusCode: 400, code: 'FIELD_NOT_ALLOWED', details: { field: k } });
            }
            if (v === undefined) continue;
            if (v === null || v === '') {
                updates[k] = null;
            } else if (allowed[k].startsWith('string:')) {
                const max = Number(allowed[k].split(':')[1]);
                const s = String(v);
                if (s.length > max) {
                    throw Object.assign(new Error(`${k} en fazla ${max} karakter.`), { statusCode: 400 });
                }
                updates[k] = s;
            } else {
                updates[k] = Number(v);
            }
        }
        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }

        const cols = Object.keys(updates);
        const vals = Object.values(updates);
        const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
        await pg().query(
            `UPDATE nolbir_flutter.second_hand_listings
             SET ${setClause}, updated_at = CURRENT_TIMESTAMP
             WHERE id = $${cols.length + 1}`,
            [...vals, listingId]
        );

        return getSecondHandListing({ listingId, requesterUserId: userId });
    }

    // İlan sil (soft delete — sahibi)
    async function deleteSecondHandListing({ userId, listingId }) {
        await assertUserActive(pg(), userId);

        const { rows: chk } = await pg().query(
            `SELECT id, seller_user_id, listing_status FROM nolbir_flutter.second_hand_listings
             WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`,
            [listingId]
        );
        if (!chk[0]) throw Object.assign(new Error('İlan bulunamadı.'), { statusCode: 404 });
        if (Number(chk[0].seller_user_id) !== userId) {
            throw Object.assign(new Error('Bu ilan size ait değil.'), { statusCode: 403, code: 'NOT_OWNER' });
        }

        // Soft delete: deleted_at + listing_status = 4 (REMOVED)
        await pg().query(
            `UPDATE nolbir_flutter.second_hand_listings
             SET deleted_at = CURRENT_TIMESTAMP,
                 listing_status = 4,
                 updated_at = CURRENT_TIMESTAMP
             WHERE id = $1`,
            [listingId]
        );
        return { deleted: true };
    }

    return {
        createSecondHandListing,
        getSecondHandListing,
        listSecondHandListings,
        listMySecondHandListings,
        searchSecondHandListings,
        updateSecondHandListing,
        deleteSecondHandListing
    };
}

module.exports = secondHandService;