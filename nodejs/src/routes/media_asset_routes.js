// src/routes/media_asset_routes.js
//
// Tek medya asset URL'i.

const { sendResponse } = require('../utils/response_handler');
const assetService = require('../services/media/asset_service');

async function mediaAssetRoutes(fastify) {
    const svc = assetService(fastify);

    // GET /api/v1/media/:assetId/url — auth OPSIYONEL
    // NOT: Bu endpoint diğer media route'larından SONRA register edilmeli;
    // ':assetId' wildcard'ı 'gallery', 'reels' gibi literal path'leri yakalamasın.
    fastify.get('/api/v1/media/:assetId/url', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getAssetUrl({ requesterUserId, assetId: req.params.assetId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/media/:assetId/hls/:fileName', {
        // Her segment ayrı istek olduğu için global 300/dk sınırı yetmez
        config: { rateLimit: { max: 3000, timeWindow: '1 minute' } },
    }, async (req, reply) => {
        const { assetId, fileName } = req.params;
        const notFound = () => sendResponse(reply, { statusCode: 404, message: 'Bulunamadı.' });

        if (!/^[0-9a-f-]{36}$/i.test(assetId) || !/^(index\.m3u8|segment_\d+\.ts)$/.test(fileName)) {
            return notFound();
        }
        const { rows } = await fastify.pg.query(
            `SELECT 1 FROM nolbir_flutter.media_assets
             WHERE id = $1 AND minio_bucket = 2 AND media_status = 1 AND transcoding_status = 2`,
            [assetId]
        );
        if (!rows[0]) return notFound();

        try {
            const stream = await fastify.files.asset.getHlsStream(assetId, fileName);
            reply.header('Content-Type', fileName.endsWith('.m3u8')
                ? 'application/vnd.apple.mpegurl' : 'video/mp2t');
            reply.header('Cache-Control', 'public, max-age=300');
            reply.header('Cross-Origin-Resource-Policy', 'cross-origin');
            return reply.send(stream);
        } catch (err) {
            if (err.code === 'NoSuchKey') return notFound();
            throw err;
        }
    });
}

module.exports = mediaAssetRoutes;