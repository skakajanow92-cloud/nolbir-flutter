// src/services/media/channel_service.js
//
// Kanal sistemi: kanal oluşturma, video yükleme, abonelik, playlist.

const { CAT, PURPOSE, LIMITS, assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls } = require('./helper');

function channelService(fastify, upload) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    // ============================================================
    // KANAL SİSTEMİ
    // ============================================================

    async function createChannel({ ownerUserId, channelName, channelHandle, description, countryCode }) {
        await assertUserActive(pg(), ownerUserId);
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
    async function uploadChannelVideo({ ownerUserId, channelId, title, description, file, thumbnail }) {
        await assertUserActive(pg(), ownerUserId);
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

        if (thumbnail) {
            const thumbMime = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 }[thumbnail.mimetype];
            if (thumbMime === undefined) {
                throw Object.assign(new Error('Thumbnail yalnızca JPEG/PNG/WebP olabilir.'), { statusCode: 415 });
            }
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Media yükle (quarantine → Python worker scan/promote/transcode yapar)
            const assetId = await upload.uploadAndPromote({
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

            // Opsiyonel manuel thumbnail — video yüklendikten sonra, ayrı bağlantıyla
            let thumbnailUploaded = false;
            if (thumbnail) {
                const thumbMime = { 'image/jpeg': 0, 'image/png': 1, 'image/webp': 2 }[thumbnail.mimetype];
                if (thumbMime === undefined) {
                    throw Object.assign(new Error('Thumbnail yalnızca JPEG/PNG/WebP olabilir.'), { statusCode: 415 });
                }
                try {
                    const ext = (thumbnail.fileName.split('.').pop() || 'jpg').toLowerCase();
                    const up = await files().asset.putThumbnail(
                        assetId,
                        `${assetId}.${ext}`,
                        thumbnail.buffer,
                        { contentType: thumbnail.mimetype, key: `${assetId}/${assetId}.${ext}` },
                    );
                    thumbnailUploaded = true;
                } catch (e) {
                    fastify.log.warn({ err: e.message, assetId }, 'manuel thumbnail yüklenemedi, otomatik üretilecek');
                }
            }

            return {
                video_id: rows[0].id,
                media_asset_id: assetId,
                channel_id: channelId,
                published_at: rows[0].published_at,
                thumbnail_uploaded: thumbnailUploaded,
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
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId });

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
                thumbnail_url: assetMap[v.media_asset_id]?.thumbnail_url ?? null,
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

        const assetMap = await fetchAssetUrls(pg(), files(), [v.media_asset_id], { requesterUserId });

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
            thumbnail_url: assetMap[v.media_asset_id]?.thumbnail_url ?? null,
        };
    }

    // Abone ol
    async function subscribeChannel({ requesterUserId, channelId }) {
        await assertUserActive(pg(), requesterUserId);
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

    // Playlist'teki videoları listele
    async function listPlaylistItems({ playlistId, requesterUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);

        // Playlist erişim kontrolü (kanal sahibi veya public playlist)
        const { rows: chk } = await pg().query(
            `SELECT p.channel_id, p.playlist_visibility, c.owner_user_id
             FROM nolbir_flutter.channel_playlists p
             JOIN nolbir_flutter.channels c ON c.id = p.channel_id
             WHERE p.id = $1 AND p.is_active = true`,
            [playlistId]
        );
        if (!chk[0]) throw Object.assign(new Error('Oynatma listesi bulunamadı.'), { statusCode: 404 });
        const isOwner = Number(chk[0].owner_user_id) === requesterUserId;
        if (Number(chk[0].playlist_visibility) === 2 && !isOwner) {
            throw Object.assign(new Error('Bu oynatma listesi özel.'), { statusCode: 403 });
        }

        const conds = ['pi.playlist_id = $1', 'v.video_status = 1'];
        const params = [playlistId];
        let i = 2;
        if (decoded) {
            conds.push(`pi.added_at < $${i++}`);
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT pi.id AS playlist_item_id, pi.sort_order, pi.added_at,
                    v.id AS video_id, v.media_asset_id, v.title, v.description,
                    v.duration_seconds, v.view_count, v.like_count, v.comment_count,
                    v.published_at
             FROM nolbir_flutter.channel_playlist_items pi
             JOIN nolbir_flutter.channel_videos v ON v.id = pi.video_id
             WHERE ${conds.join(' AND ')}
             ORDER BY pi.sort_order ASC, pi.added_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        const assetIds = page.map((v) => v.media_asset_id).filter(Boolean);
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId });

        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.added_at, last.playlist_item_id);
        }

        return {
            items: page.map((v) => ({
                playlist_item_id: Number(v.playlist_item_id),
                sort_order: Number(v.sort_order),
                added_at: v.added_at,
                video_id: v.video_id,
                title: v.title,
                description: v.description,
                duration_seconds: v.duration_seconds ? Number(v.duration_seconds) : null,
                view_count: Number(v.view_count),
                like_count: Number(v.like_count),
                comment_count: Number(v.comment_count),
                published_at: v.published_at,
                media: assetMap[v.media_asset_id] || { asset_id: v.media_asset_id, url: null, ready: false },
                thumbnail_url: assetMap[v.media_asset_id]?.thumbnail_url ?? null,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Video akışı — login: abone kanallar öncelikli (published_at DESC),
    // login değil: popüler videolar (view_count DESC)
    async function listVideoFeed({ requesterUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const decoded = decodeCursor(cursor);

        let rows;
        let nextCursor = null;

        if (requesterUserId) {
            // Login: abone kanallar öncelikli, sonra yeni videolar
            const params = [requesterUserId];
            let i = 2;
            let cursorClause = '';
            if (decoded) {
                cursorClause = ` AND v.published_at < $${i++}`;
                params.push(decoded.createdAt);
            }
            params.push(lim + 1);
            const { rows: r } = await pg().query(
                `SELECT v.id, v.channel_id, v.media_asset_id, v.title, v.description,
                        v.duration_seconds, v.thumbnail_object_key,
                        v.view_count, v.like_count, v.comment_count, v.published_at,
                        c.channel_name, c.channel_handle, c.avatar_media_id, c.subscriber_count,
                        EXISTS (
                            SELECT 1 FROM nolbir_flutter.channel_subscriptions s
                            WHERE s.channel_id = v.channel_id AND s.subscriber_user_id = $1
                        ) AS is_subscribed
                 FROM nolbir_flutter.channel_videos v
                 JOIN nolbir_flutter.channels c ON c.id = v.channel_id
                 WHERE v.video_status = 1 AND c.is_active = true
                   ${cursorClause}
                 ORDER BY is_subscribed DESC, v.published_at DESC, v.id DESC
                 LIMIT $${i}`,
                params
            );
            rows = r;
        } else {
            // Login değil: popüler videolar
            const params = [];
            let i = 1;
            let cursorClause = '';
            if (decoded) {
                cursorClause = ` AND (v.view_count, v.id) < ($${i}::int, $${i + 1}::uuid)`;
                params.push(Number(decoded.createdAt), decoded.id);
                i += 2;
            }
            params.push(lim + 1);
            const { rows: r } = await pg().query(
                `SELECT v.id, v.channel_id, v.media_asset_id, v.title, v.description,
                        v.duration_seconds, v.thumbnail_object_key,
                        v.view_count, v.like_count, v.comment_count, v.published_at,
                        c.channel_name, c.channel_handle, c.avatar_media_id, c.subscriber_count,
                        false AS is_subscribed
                 FROM nolbir_flutter.channel_videos v
                 JOIN nolbir_flutter.channels c ON c.id = v.channel_id
                 WHERE v.video_status = 1 AND c.is_active = true
                   ${cursorClause}
                 ORDER BY v.view_count DESC, v.id DESC
                 LIMIT $${i}`,
                params
            );
            rows = r;
        }

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        const assetIds = page.map((v) => v.media_asset_id).filter(Boolean);
        const avatarIds = [...new Set(page.map((v) => v.avatar_media_id).filter(Boolean))];
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId });
        const avatarMap = await fetchAssetUrls(pg(), files(), avatarIds, { requesterUserId });

        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            if (requesterUserId) {
                nextCursor = encodeCursor(last.published_at, last.id);
            } else {
                nextCursor = encodeCursor(last.view_count, last.id);
            }
        }

        return {
            items: page.map((v) => ({
                video_id: v.id,
                channel: {
                    channel_id: v.channel_id,
                    channel_name: v.channel_name,
                    channel_handle: v.channel_handle,
                    avatar_url: avatarMap[v.avatar_media_id]?.url ?? null,
                    subscriber_count: Number(v.subscriber_count),
                },
                title: v.title,
                description: v.description,
                duration_seconds: v.duration_seconds ? Number(v.duration_seconds) : null,
                view_count: Number(v.view_count),
                like_count: Number(v.like_count),
                comment_count: Number(v.comment_count),
                published_at: v.published_at,
                is_subscribed: v.is_subscribed === true,
                media: assetMap[v.media_asset_id] || { asset_id: v.media_asset_id, url: null, ready: false },
                thumbnail_url: assetMap[v.media_asset_id]?.thumbnail_url ?? null,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    return {
        createChannel, getChannel, listChannels,
        uploadChannelVideo, listChannelVideos, getChannelVideo,
        subscribeChannel, unsubscribeChannel, listMySubscriptions,
        createPlaylist, addPlaylistItem, listChannelPlaylists,
        listVideoFeed, listPlaylistItems
    };
}

module.exports = channelService;