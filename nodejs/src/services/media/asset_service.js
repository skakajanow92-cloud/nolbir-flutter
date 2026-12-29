function assetService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    const { hlsUrlFor } = require('./helper');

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
            // Private: sahibi veya DM thread katılımcısı görebilir
            const allowed = owner === requesterUserId
                || (await isUserAllowedPrivate(requesterUserId, r.id));
            if (!allowed) {
                throw Object.assign(new Error('Bu medyaya erişim yetkiniz yok.'), { statusCode: 403 });
            }
            url = await files().asset.getUrl(r.id, { requesterUserId, canRead: () => true });
        }

        const hlsUrl = hlsUrlFor(r);

        return {
            asset_id: r.id,
            url: hlsUrl ?? url.url,
            is_hls: !!hlsUrl,
            public: url.public,
            expires_in: url.expiresIn,
            ready: Number(r.scan_result) === 1 && Number(r.media_status) === 1,
            transcoding_status: Number(r.transcoding_status),
            thumbnail_available: !!r.thumbnail_object_key,
        };
    }

    return { getAssetUrl };
}

module.exports = assetService;