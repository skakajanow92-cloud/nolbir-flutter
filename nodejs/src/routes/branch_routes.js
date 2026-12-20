// src/routes/branch_routes.js
const branchService = require('../services/branch_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function branchRoutes(fastify) {
    const svc = branchService(fastify);
    const auth = authService(fastify);

    // GET /api/v1/branches/types — şube türleri (auth gerekmez)
    fastify.get('/api/v1/branches/types', async (req, reply) => {
        try {
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: svc.listBranchTypes() });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // src/routes/branch_routes.js — GET endpoint'leri güncelle

    // GET /api/v1/institutions/:id/branches — MongoDB'den oku
    fastify.get('/api/v1/institutions/:id/branches', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            // Yetki kontrolü (Postgres — hafif)
            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                    nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                    nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Yetkiniz yok.', error: { code: 'NOT_AUTHORIZED' } });
            }

            // MongoDB'den oku (read model)
            const filter = { institutionId, isActive: req.query.is_active !== 'false' };
            if (req.query.branch_type != null) filter.branchType = Number(req.query.branch_type);
            const docs = await fastify.docs.read.find('institution_branches', filter, {
                limit: Math.min(200, Number(req.query.limit) || 100),
                sort: { isHeadquarters: -1, branchType: 1, branchName: 1 },
            });

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: { items: docs, count: docs.length },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/:id/branches/:branchId — MongoDB'den oku
    fastify.get('/api/v1/institutions/:id/branches/:branchId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                    nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                    nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Yetkiniz yok.' });
            }
            const doc = await fastify.docs.read.getByKey('institution_branches', req.params.branchId);
            if (!doc || Number(doc.institutionId) !== institutionId) {
                return sendResponse(reply, { statusCode: 404, message: 'Şube bulunamadı.' });
            }
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { branch: doc } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/:id/branches — doğrudan oluşturma (admin/genesis)
    fastify.post('/api/v1/institutions/:id/branches', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['branch_code', 'branch_name', 'country_code'],
                properties: {
                    branch_code: { type: 'string', minLength: 1, maxLength: 30 },
                    branch_name: { type: 'string', minLength: 1, maxLength: 150 },
                    branch_type: { type: 'integer', minimum: 0, maximum: 7 },
                    country_code: { type: 'integer' },
                    address: { type: 'string', maxLength: 500 },
                    latitude: { type: 'number' },
                    longitude: { type: 'number' },
                    is_headquarters: { type: 'boolean' },
                    manager_user_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.createBranch({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                branchCode: req.body.branch_code,
                branchName: req.body.branch_name,
                branchType: req.body.branch_type,
                countryCode: req.body.country_code,
                address: req.body.address,
                latitude: req.body.latitude,
                longitude: req.body.longitude,
                isHeadquarters: req.body.is_headquarters || false,
                managerUserId: req.body.manager_user_id,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şube oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PATCH /api/v1/institutions/:id/branches/:branchId
    fastify.patch('/api/v1/institutions/:id/branches/:branchId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.updateBranch({
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                requesterUserId: req.userId,
                fields: req.body || {},
            });
            return sendResponse(reply, { statusCode: 200, message: 'Şube güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = branchRoutes;