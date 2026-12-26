// src/routes/media_friendship_routes.js
//
// Friendship (Tinder): swipe adayları, swipe, unfriend, arkadaş listesi,
// durum kontrolü.

const { sendResponse } = require('../utils/response_handler');
const friendshipService = require('../services/media/friendship_service');
const authService = require('../services/auth_service');

async function mediaFriendshipRoutes(fastify) {
    const svc = friendshipService(fastify);
    const auth = authService(fastify);

    // GET /api/v1/media/friends/swipe-candidates
    fastify.get('/api/v1/media/friends/swipe-candidates', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listSwipeCandidates({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/media/friends/swipe
    fastify.post('/api/v1/media/friends/swipe', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['target_user_id', 'action'],
                properties: {
                    target_user_id: { type: 'integer' },
                    action: { type: 'integer', enum: [0, 1] },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.swipeUser({
                requesterUserId: req.userId,
                targetUserId: req.body.target_user_id,
                action: req.body.action,
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.matched ? 'Eşleşme!' : 'Swipe kaydedildi.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // DELETE /api/v1/media/friends/:friendUserId — unfriend
    fastify.delete('/api/v1/media/friends/:friendUserId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unfriendUser({
                requesterUserId: req.userId,
                friendUserId: Number(req.params.friendUserId),
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.ended ? 'Arkadaşlıktan çıkıldı.' : 'Zaten arkadaş değilsiniz.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/friends — arkadaş listesi
    fastify.get('/api/v1/media/friends', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFriends({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/friends/:targetUserId/status
    fastify.get('/api/v1/media/friends/:targetUserId/status', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.checkFriendshipStatus({
                requesterUserId: req.userId,
                targetUserId: Number(req.params.targetUserId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = mediaFriendshipRoutes;