// src/routes/media_dm_routes.js
//
// Direct message: gönderme, thread listesi, mesaj listesi.

const { sendResponse } = require('../utils/response_handler');
const dmService = require('../services/media/dm_service');
const authService = require('../services/auth_service');
const { parseMultipart } = require('../utils/multipart');

async function mediaDmRoutes(fastify) {
    const svc = dmService(fastify);
    const auth = authService(fastify);

    // POST /api/v1/media/dm
    fastify.post('/api/v1/media/dm', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.file?.[0] || null;
            const threadType = fields.thread_type != null ? Number(fields.thread_type) : 0;
            const relatedListingId = fields.related_listing_id || null;
            const out = await svc.sendDirectMessage({
                senderUserId: req.userId,
                recipientUserId: Number(fields.recipient_user_id),
                messageText: fields.message_text,
                file,
                threadType,
                relatedListingId,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Mesaj gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/dm
    fastify.get('/api/v1/media/dm', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listDmThreads({
                requesterUserId: req.userId,
                limit: req.query.limit,
                threadType: req.query.thread_type != null ? Number(req.query.thread_type) : null,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/dm/:threadId/messages
    fastify.get('/api/v1/media/dm/:threadId/messages', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listDmMessages({
                requesterUserId: req.userId,
                threadId: req.params.threadId,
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

module.exports = mediaDmRoutes;