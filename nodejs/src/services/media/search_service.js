// src/services/media/search_service.js
//
// Arama: kullanıcı, post, ikinci el ilan, global.

const { assertUserActive, encodeCursor, decodeCursor, fetchAssetUrls } = require('./helper');

function searchService(fastify) {
    const pg = () => fastify.pg;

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

        const assetMap = await fetchAssetUrls(pg(), files(), Object.values(coverByPost), { requesterUserId: null });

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

    return {
        searchUsersV2,
        searchPosts,
        globalSearch,
    };
}

module.exports = searchService;