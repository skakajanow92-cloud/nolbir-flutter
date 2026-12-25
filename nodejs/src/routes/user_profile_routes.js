// src/routes/user_profile_routes.js
const profileService = require('../services/profile_service');
const { sendResponse } = require('../utils/response_handler');

async function userProfileRoutes(fastify) {
    const svc = profileService(fastify);

    // GET /api/v1/users/:id/profile — public
    fastify.get('/api/v1/users/:id/profile', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getPublicUserProfile({
                userId: Number(req.params.id),
                requesterUserId,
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

module.exports = userProfileRoutes;