// src/routes/media_search_routes.js
//
// Arama: kullanıcı, post, ikinci el ilan, global.

const { sendResponse } = require('../utils/response_handler');
const uploadService = require('../services/media/upload_service');
const searchService = require('../services/media/search_service');

async function mediaSearchRoutes(fastify) {
    const upload = uploadService(fastify);
    const svc = searchService(fastify, upload);

    // GET /api/v1/media/search — genel arama
    fastify.get('/api/v1/media/search', async (req, reply) => {
        try {
            const typesParam = req.query.types;
            const types = typesParam
                ? String(typesParam).split(',').map((t) => t.trim()).filter(Boolean)
                : null;
            const out = await svc.globalSearch({
                q: req.query.q,
                limit: req.query.limit,
                cursor: req.query.cursor,
                types,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/search/users
    fastify.get('/api/v1/media/search/users', async (req, reply) => {
        try {
            const out = await svc.searchUsersV2({
                q: req.query.q, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/search/posts
    fastify.get('/api/v1/media/search/posts', async (req, reply) => {
        try {
            const postTypeRaw = req.query.post_type;
            const postType = postTypeRaw != null ? Number(postTypeRaw) : null;
            const out = await svc.searchPosts({
                q: req.query.q,
                limit: req.query.limit,
                cursor: req.query.cursor,
                postType: (postType === 0 || postType === 1) ? postType : null,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = mediaSearchRoutes;