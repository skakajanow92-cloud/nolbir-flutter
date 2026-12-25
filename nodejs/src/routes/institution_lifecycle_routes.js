// src/routes/lifecycle_routes.js
const lifecycleService = require('../services/institution/lifecycle_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function lifecycleRoutes(fastify) {
    const svc = lifecycleService(fastify);
    const auth = authService(fastify);

    // POST /api/v1/institutions/:id/closure-applications
    fastify.post('/api/v1/institutions/:id/closure-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason', 'closure_path'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    closure_path: { type: 'integer', enum: [0, 2, 3, 4] },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitInstitutionClosure({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                closurePath: req.body.closure_path,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Kapatma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/closure-applications
    fastify.get('/api/v1/institutions/:id/closure-applications', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listInstitutionClosures({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/closure-applications/:id/finalize
    fastify.post('/api/v1/institutions/closure-applications/:id/finalize', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.finalizeInstitutionClosure({
                executorUserId: req.userId,
                applicationId: req.params.id,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Kapatma kesinleştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/suspension
    fastify.post('/api/v1/institutions/:id/suspension', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    effective_until: { type: 'string' },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openInstitutionSuspension({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                effectiveUntil: req.body.effective_until || null,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Askıya alma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/reactivation
    fastify.post('/api/v1/institutions/:id/reactivation', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openInstitutionReactivation({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Askıdan çıkarma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/suspension-log
    fastify.get('/api/v1/institutions/:id/suspension-log', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listSuspensionLog({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    
}

module.exports = lifecycleRoutes;