// src/services/media/social_service.js
//
// Sosyal akış: reels/posts/stories feed, follow, like, comment, view,
// bildirimler.

const { assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls, MAX_FEED_LIMIT, DEFAULT_FEED_LIMIT } = require('./helper');

function socialService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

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

        // Kullanıcı adları
        const { rows: authorRows } = await pg().query(
            `SELECT id, user_name, full_name FROM nolbir_flutter.users WHERE id = ANY($1::int[])`,
            [page.map((p) => Number(p.authorUserId))]
        );
        const authorMap = {};
        for (const a of authorRows) authorMap[a.id] = a;

        const mediaByPost = {};
        for (const m of mediaRows) {
            if (!mediaByPost[m.post_id]) mediaByPost[m.post_id] = [];
            mediaByPost[m.post_id].push({ media_asset_id: m.media_asset_id, media_role: Number(m.media_role) });
        }

        // Asset URL'lerini toplu çek
        const allAssetIds = Object.values(mediaByPost).flat().map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(pg(), files(), allAssetIds, { requesterUserId });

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
            author_username: authorMap[Number(p.authorUserId)]?.user_name ?? '',
            author_full_name: authorMap[Number(p.authorUserId)]?.full_name ?? '',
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

        // Kullanıcı adları — feed'de @username için
        const { rows: authorRows } = await pg().query(
            `SELECT id, user_name, full_name FROM nolbir_flutter.users WHERE id = ANY($1::int[])`,
            [page.map((p) => Number(p.authorUserId))]
        );
        const authorMap = {};
        for (const a of authorRows) authorMap[a.id] = a;

        const mediaByPost = {};
        for (const m of mediaRows) {
            if (!mediaByPost[m.post_id]) mediaByPost[m.post_id] = [];
            mediaByPost[m.post_id].push({ media_asset_id: m.media_asset_id, media_role: Number(m.media_role) });
        }

        const allAssetIds = Object.values(mediaByPost).flat().map((m) => m.media_asset_id);
        const assetMap = await fetchAssetUrls(pg(), files(), allAssetIds, { requesterUserId });
        let likedPostIds = new Set();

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
            author_username: authorMap[Number(p.authorUserId)]?.user_name ?? '',
            author_full_name: authorMap[Number(p.authorUserId)]?.full_name ?? '',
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

        const { rows: authorRows } = await pg().query(
            `SELECT id, user_name, full_name FROM nolbir_flutter.users WHERE id = ANY($1::int[])`,
            [authorIds]
        );
        const authorMap = {};
        for (const a of authorRows) authorMap[a.id] = a;

        const assetIds = rows.map((s) => s.mediaAssetId).filter(Boolean);
        const assetMap = await fetchAssetUrls(pg(), files(), assetIds, { requesterUserId });

        const stories = rows.map((s) => ({
            story_id: s.id,
            author_user_id: Number(s.authorUserId),
            author_username: authorMap[Number(s.authorUserId)]?.user_name ?? '',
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
    // FOLLOW SİSTEMİ
    // ============================================================

    // Follow et
    async function followUser({ followerId, followingId }) {
        await assertUserActive(pg(), followerId);
        await assertUserActive(pg(), followingId);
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
        await assertUserActive(pg(), userId);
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
        await assertUserActive(pg(), userId);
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

    // src/services/media/social_service.js — suggestUsersToFollow
    //
    // Kullanıcı keşfi — public profilleri rastgele/limitli döndür.
    // Mevcut takipler ve kendi hariç. İleride filtre (ülke, yaş, ilgi alanı)
    // eklenebilir; şimdilik sadece public + aktif kullanıcılar.
    async function listDiscoverUsers({ requesterUserId, limit = 20 }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));

        const { rows } = await pg().query(
            `SELECT u.id, u.user_name, u.full_name, u.is_private, u.created_at,
                (SELECT COUNT(*) FROM nolbir_flutter.user_follows
                 WHERE following_id = u.id AND follow_status = 0) AS follower_count,
                (SELECT COUNT(*) FROM nolbir_flutter.user_follows
                 WHERE follower_id = u.id AND follow_status = 0) AS following_count,
                (SELECT COUNT(*) FROM nolbir_flutter.social_posts
                 WHERE author_user_id = u.id AND deleted_at IS NULL) AS post_count
         FROM nolbir_flutter.users u
         WHERE u.is_active = true
           AND u.is_private = false
           AND u.id <> $1
           AND NOT EXISTS (
               SELECT 1 FROM nolbir_flutter.user_follows
               WHERE follower_id = $1 AND following_id = u.id AND follow_status = 0
           )
         ORDER BY RANDOM()
         LIMIT $2`,
            [requesterUserId, lim]
        );

        return {
            items: rows.map((r) => ({
                user_id: Number(r.id),
                user_name: r.user_name,
                full_name: r.full_name,
                is_private: r.is_private,
                follower_count: Number(r.follower_count),
                following_count: Number(r.following_count),
                post_count: Number(r.post_count),
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    return {
        listReelsFeed, listPostsFeed, listStoriesFeed,
        followUser, unfollowUser, listFollowing, listFollowers, getFollowStats,
        likePost, unlikePost, recordPostView, listDiscoverUsers,
        addComment, deleteComment, listComments, checkPostLikeStatus, listPostLikers,
        listUserNotifications, markNotificationRead, markAllNotificationsRead,
        archiveNotification, countUnreadNotifications,
    };
}

module.exports = socialService;