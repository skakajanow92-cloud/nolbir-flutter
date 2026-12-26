// src/routes/media_moderation_routes.js
//
// Moderasyon: şikayet, inceleme, ban, eylem log'u.

const { sendResponse } = require('../utils/response_handler');
const moderationService = require('../services/media/moderation_service');
const authService = require('../services/auth_service');

async function mediaModerationRoutes(fastify) {
    const svc = moderationService(fastify);
    const auth = authService(fastify);

    // POST /api/v1/media/reports — içerik şikayet
    fastify.post('/api/v1/media/reports', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['target_type', 'target_id', 'reason_code'],
                properties: {
                    target_type: { type: 'integer', minimum: 0, maximum: 4 },
                    target_id: { type: 'string', minLength: 1 },
                    reason_code: { type: 'integer', minimum: 0, maximum: 7 },
                    reason_description: { type: 'string', maxLength: 1000 },
                    evidence_media_ids: { type: 'array', items: { type: 'string', format: 'uuid' }, maxItems: 5 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.reportContent({
                reporterUserId: req.userId,
                targetType: req.body.target_type,
                targetId: req.body.target_id,
                reasonCode: req.body.reason_code,
                reasonDescription: req.body.reason_description,
                evidenceMediaIds: req.body.evidence_media_ids || [],
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şikayet alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/reports — moderatör listesi
    fastify.get('/api/v1/media/reports', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listReports({
                moderatorUserId: req.userId,
                status: req.query.status != null ? Number(req.query.status) : null,
                targetType: req.query.target_type != null ? Number(req.query.target_type) : null,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PUT /api/v1/media/reports/:reportId/moderate
    fastify.put('/api/v1/media/reports/:reportId/moderate', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['decision'],
                properties: {
                    decision: { type: 'integer', enum: [1, 2] },
                    action_type: { type: 'integer', minimum: 0, maximum: 11 },
                    reason: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.moderateReport({
                moderatorUserId: req.userId,
                reportId: Number(req.params.reportId),
                decision: req.body.decision,
                actionType: req.body.action_type,
                reason: req.body.reason,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Karar uygulandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/media/users/:userId/ban — kullanıcı banla
    fastify.post('/api/v1/media/users/:userId/ban', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['ban_type', 'reason'],
                properties: {
                    ban_type: { type: 'integer', enum: [0, 1] },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    expires_at: { type: 'string', format: 'date-time' },
                    metadata: { type: 'object' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.banUser({
                moderatorUserId: req.userId,
                userId: Number(req.params.userId),
                banType: req.body.ban_type,
                reason: req.body.reason,
                expiresAt: req.body.expires_at,
                metadata: req.body.metadata,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Kullanıcı banlandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/media/bans/:banId — banı kaldır
    fastify.delete('/api/v1/media/bans/:banId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unbanUser({
                moderatorUserId: req.userId,
                banId: Number(req.params.banId),
                revocationReason: req.query.reason || null,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Ban kaldırıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/users/:userId/ban-status — public
    fastify.get('/api/v1/media/users/:userId/ban-status', async (req, reply) => {
        try {
            const out = await svc.checkUserBan({ userId: Number(req.params.userId) });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/moderation/actions — eylem log'u
    fastify.get('/api/v1/media/moderation/actions', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listModerationActions({
                moderatorUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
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

module.exports = mediaModerationRoutes;