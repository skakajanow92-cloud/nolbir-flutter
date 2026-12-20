// src/routes/department_routes.js
const departmentService = require('../services/department_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function departmentRoutes(fastify) {
    const svc = departmentService(fastify);
    const auth = authService(fastify);

    // GET /api/v1/departments/types — departman türleri
    fastify.get('/api/v1/departments/types', async (req, reply) => {
        try {
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: svc.listDepartmentTypes() });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // src/routes/department_routes.js — GET endpoint'leri güncelle

    fastify.get('/api/v1/institutions/:id/departments', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

            const filter = { institutionId, isActive: req.query.is_active !== 'false' };
            if (req.query.branch_id === 'null') {
                filter.branchId = { $exists: false };
            } else if (req.query.branch_id) {
                filter.branchId = req.query.branch_id;
            }
            if (req.query.department_type != null) filter.departmentType = Number(req.query.department_type);

            const docs = await fastify.docs.read.find('institution_departments', filter, {
                limit: 200,
                sort: { departmentType: 1, departmentName: 1 },
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: docs, count: docs.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.get('/api/v1/institutions/:id/departments/:departmentId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
            const doc = await fastify.docs.read.getByKey('institution_departments', req.params.departmentId);
            if (!doc || Number(doc.institutionId) !== institutionId) {
                return sendResponse(reply, { statusCode: 404, message: 'Departman bulunamadı.' });
            }
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { department: doc } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/:id/departments
    fastify.post('/api/v1/institutions/:id/departments', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['department_code', 'department_name'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    department_code: { type: 'string', minLength: 1, maxLength: 30 },
                    department_name: { type: 'string', minLength: 1, maxLength: 150 },
                    department_type: { type: 'integer', minimum: 0, maximum: 9 },
                    parent_department_id: { type: 'string', format: 'uuid' },
                    manager_user_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.createDepartment({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                branchId: req.body.branch_id || null,
                departmentCode: req.body.department_code,
                departmentName: req.body.department_name,
                departmentType: req.body.department_type ?? 0,
                parentDepartmentId: req.body.parent_department_id || null,
                managerUserId: req.body.manager_user_id || null,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Departman oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PATCH /api/v1/institutions/:id/departments/:departmentId
    fastify.patch('/api/v1/institutions/:id/departments/:departmentId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.updateDepartment({
                institutionId: Number(req.params.id),
                departmentId: req.params.departmentId,
                requesterUserId: req.userId,
                fields: req.body || {},
            });
            return sendResponse(reply, { statusCode: 200, message: 'Departman güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/institutions/:id/departments/:departmentId — soft-deactivate
    fastify.delete('/api/v1/institutions/:id/departments/:departmentId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.deactivateDepartment({
                institutionId: Number(req.params.id),
                departmentId: req.params.departmentId,
                requesterUserId: req.userId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Departman pasife alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = departmentRoutes;