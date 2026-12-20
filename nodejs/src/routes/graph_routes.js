// src/routes/graph_routes.js
const graphService = require('../services/graph_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function graphRoutes(fastify) {
    const svc = graphService(fastify);
    const auth = authService(fastify);

    // ============================================================
    // 1) ORTAK ARKADAŞLAR
    // ============================================================
    fastify.get('/api/v1/graph/mutual-friends/:targetUserId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.mutualFriends({
                requesterUserId: req.userId,
                targetUserId: Number(req.params.targetUserId),
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 2) ARKADAŞ ÖNERİSİ
    // ============================================================
    fastify.get('/api/v1/graph/suggest/friends', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.suggestFriends({
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 3) TAKİP ÖNERİSİ
    // ============================================================
    fastify.get('/api/v1/graph/suggest/follows', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.suggestFollows({
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 4) KANAL ÖNERİSİ
    // ============================================================
    fastify.get('/api/v1/graph/suggest/channels', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.suggestChannels({
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 5) VİDEO ÖNERİSİ
    // ============================================================
    fastify.get('/api/v1/graph/suggest/videos', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.suggestVideos({
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 6) ORTAK KANALLAR
    // ============================================================
    fastify.get('/api/v1/graph/mutual-channels/:targetUserId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.mutualChannels({
                requesterUserId: req.userId,
                targetUserId: Number(req.params.targetUserId),
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 7) N-HOP GRAF GEZİNTİSİ
    // ============================================================
    fastify.get('/api/v1/graph/neighborhood', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.neighborhood({
                requesterUserId: req.userId,
                maxHops: req.query.max_hops,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 8) GRAF İSTATİSTİKLERİ
    // ============================================================
    fastify.get('/api/v1/graph/stats/:userId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.graphStats({ userId: Number(req.params.userId) });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = graphRoutes;