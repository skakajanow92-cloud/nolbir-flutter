// src/services/media/friendship_service.js
//
// Friendship (Tinder): swipe adayları, swipe, unfriend, arkadaş listesi,
// durum kontrolü.

const { assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls } = require('./helper');

function friendshipService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    // ============================================================
    // FRIENDSHIP (TINDER)
    // ============================================================

    // Swipe keşif feed'i — A'nın göreceği kişiler
    async function listSwipeCandidates({ requesterUserId, limit, cursor }) {
        await assertUserActive(pg(), requesterUserId);
        // A2 (telefon) doğrulama kontrolü — swipe/arkadaşlık için gerekli
        const { rows: a2 } = await pg().query(
            `SELECT EXISTS (
                SELECT 1 FROM nolbir_flutter.user_verification_levels
                WHERE user_id = $1 AND verification_level = 1 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
            ) AS has_a2`,
            [requesterUserId]
        );
        if (!a2[0]?.has_a2) {
            throw Object.assign(
                new Error('Bu sayfa sadece telefon doğrulaması (A2) yapmış kullanıcılar içindir.'),
                { statusCode: 403, code: 'A2_REQUIRED' }
            );
        }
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
                 WHERE g.id = ANY($1::uuid[])`,
                [galleryIds]
            );
            const assetIds = mediaRows.map((m) => m.media_asset_id);
            const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId: null });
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
        const assetMap = await fetchAssetUrls(pg(), files(), allAssetIds, { requesterUserId: null });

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
        await assertUserActive(pg(), requesterUserId);
        // A2 (telefon) doğrulama kontrolü — swipe/arkadaşlık için gerekli
        const { rows: a2 } = await pg().query(
            `SELECT EXISTS (
                SELECT 1 FROM nolbir_flutter.user_verification_levels
                WHERE user_id = $1 AND verification_level = 1 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
            ) AS has_a2`,
            [requesterUserId]
        );
        if (!a2[0]?.has_a2) {
            throw Object.assign(
                new Error('Bu sayfa sadece telefon doğrulaması (A2) yapmış kullanıcılar içindir.'),
                { statusCode: 403, code: 'A2_REQUIRED' }
            );
        }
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

    return {
        listSwipeCandidates,
        swipeUser,
        unfriendUser,
        listFriends,
        checkFriendshipStatus,
    };
}

module.exports = friendshipService;