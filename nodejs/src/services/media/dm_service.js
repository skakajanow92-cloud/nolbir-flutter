// src/services/media/dm_service.js
//
// Direct message: gönderme, thread listesi, mesaj listesi.

const { CAT, PURPOSE, assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls } = require('./helper');

function dmService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    // ============================================================
    // DM DOSYA
    // ============================================================
    // threadType: 0=GENERAL, 1=LISTING_NEGOTIATION, 2=COLD_DM, 3=FRIEND_DM
    async function sendDirectMessage({
        senderUserId, recipientUserId, messageText, file,
        threadType = 0, relatedListingId = null,
    }) {
        await assertUserActive(pg(), senderUserId);
        await assertUserActive(pg(), recipientUserId);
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
    // 4) DM — THREAD LIST
    // ============================================================
    // GET /api/v1/media/dm?limit=20
    // Kullanıcının thread'leri (karşı tarafın bilgisiyle)
    async function listDmThreads({ requesterUserId, limit }) {
        const lim = Math.min(MAX_FEED_LIMIT, Math.max(1, Number(limit) || DEFAULT_FEED_LIMIT));

        const { rows } = await pg().query(
            `SELECT t.id, t.user_a_id, t.user_b_id, t.thread_status, t.related_listing_id, 
                    t.thread_type, t.last_message_at, t.created_at,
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
                thread_type: Number(t.thread_type),
                related_listing_id: t.related_listing_id,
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
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, {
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

    return {
        sendDirectMessage,
        listDmThreads,
        listDmMessages,
    };
}

module.exports = dmService;