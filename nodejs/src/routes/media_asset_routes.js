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
}

module.exports = mediaAssetRoutes;