// src/routes/employment_routes.js
const employmentService = require('../services/institution/employment_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function employmentRoutes(fastify) {
    const svc = employmentService(fastify);
    const auth = authService(fastify);

    // ============================================================
    // İŞE ALIM BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/:id/employment-applications
    fastify.post('/api/v1/institutions/:id/employment-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['position_type'],
                properties: {
                    position_type: { type: 'integer', enum: [0, 1] },
                    proposed_monthly_salary: { type: 'number', minimum: 0 },
                    proposed_commission_rate: { type: 'number', minimum: 0, maximum: 1 },
                    currency_code: { type: 'integer' },
                    cover_note: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitEmploymentApplication({
                applicantUserId: req.userId,
                institutionId: Number(req.params.id),
                positionType: req.body.position_type,
                proposedMonthlySalary: req.body.proposed_monthly_salary,
                proposedCommissionRate: req.body.proposed_commission_rate,
                currencyCode: req.body.currency_code,
                coverNote: req.body.cover_note,
            });
            return sendResponse(reply, { statusCode: 201, message: 'İş başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/employment-applications/:id/decide
    fastify.post('/api/v1/institutions/employment-applications/:id/decide', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['approve'],
                properties: {
                    approve: { type: 'boolean' },
                    review_note: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.decideEmploymentApplication({
                reviewerUserId: req.userId,
                applicationId: req.params.id,
                approve: req.body.approve,
                reviewNote: req.body.review_note,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Karar uygulandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/institutions/:id/employment-applications', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);

            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod,
                nolbir_flutter.fn_user_has_permission($1::int, $2::int, 304::smallint) AS can_review`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod && !authRows[0].can_review) {
                return reply.code(403).send({ success: false, message: 'Yetkiniz yok.' });
            }

            const { rows } = await fastify.pg.query(
                `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                    a.proposed_monthly_salary, a.proposed_commission_rate, a.currency,
                    a.cover_note, a.institution_employment_application_status,
                    a.reviewed_by_user_id, a.review_note, a.resulting_position_id,
                    a.decided_at, a.created_at,
                    u.email AS applicant_email, u.full_name AS applicant_full_name,
                    u.user_name AS applicant_user_name
             FROM nolbir_flutter.institution_employment_applications a
             JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
             WHERE a.institution_id = $1::int
             ORDER BY a.created_at DESC`,
                [institutionId]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        id: r.id,
                        institution_id: Number(r.institution_id),
                        applicant: {
                            user_id: Number(r.applicant_user_id),
                            email: r.applicant_email,
                            full_name: r.applicant_full_name,
                            user_name: r.applicant_user_name,
                        },
                        position_type: Number(r.position_type),
                        proposed_monthly_salary: Number(r.proposed_monthly_salary),
                        proposed_commission_rate: Number(r.proposed_commission_rate),
                        currency: Number(r.currency),
                        cover_note: r.cover_note,
                        status: Number(r.institution_employment_application_status),
                        status_label: ['PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'][Number(r.institution_employment_application_status)],
                        reviewed_by_user_id: r.reviewed_by_user_id != null ? Number(r.reviewed_by_user_id) : null,
                        review_note: r.review_note,
                        resulting_position_id: r.resulting_position_id != null ? Number(r.resulting_position_id) : null,
                        decided_at: r.decided_at,
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500, message: err.message
            });
        }
    });

    fastify.get('/api/v1/institutions/employment-applications/pending', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            // Kullanıcının yetkili olduğu kurumları bul
            const { rows: authorizedInsts } = await fastify.pg.query(
                `SELECT i.id AS institution_id
             FROM nolbir_flutter.institutions i
             WHERE i.is_active
               AND (
                 EXISTS (SELECT 1 FROM nolbir_flutter.institution_shareholders s
                         WHERE s.institution_id = i.id AND s.user_id = $1::int
                           AND s.is_active AND s.board_member)
                 OR nolbir_flutter.fn_user_has_permission($1::int, i.id, 304::smallint)
               )`,
                [req.userId]
            );
            const instIds = authorizedInsts.map(r => Number(r.institution_id));

            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`, [req.userId]
            );
            const isMod = mod[0].is_mod;

            if (!isMod && instIds.length === 0) {
                return reply.code(403).send({
                    success: false, message: 'Bu liste için yetkiniz yok.'
                });
            }

            let sql, params;
            if (isMod) {
                // Moderatör tüm pending'leri görür
                sql = `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                          a.institution_employment_application_status AS status, a.created_at,
                          i.institution_name,
                          u.email AS applicant_email, u.full_name AS applicant_full_name
                   FROM nolbir_flutter.institution_employment_applications a
                   JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
                   JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                   WHERE a.institution_employment_application_status = 0
                   ORDER BY a.created_at ASC
                   LIMIT 200`;
                params = [];
            } else {
                // Yetkili personel sadece kendi kurumlarının pending'lerini görür
                sql = `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                          a.institution_employment_application_status AS status, a.created_at,
                          i.institution_name,
                          u.email AS applicant_email, u.full_name AS applicant_full_name
                   FROM nolbir_flutter.institution_employment_applications a
                   JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
                   JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                   WHERE a.institution_employment_application_status = 0
                     AND a.institution_id = ANY($1::int[])
                   ORDER BY a.created_at ASC
                   LIMIT 200`;
                params = [instIds];
            }

            const { rows } = await fastify.pg.query(sql, params);

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        id: r.id,
                        institution: { id: Number(r.institution_id), name: r.institution_name },
                        applicant: {
                            user_id: Number(r.applicant_user_id),
                            email: r.applicant_email,
                            full_name: r.applicant_full_name,
                        },
                        position_type: Number(r.position_type),
                        status: Number(r.status),
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500, message: err.message
            });
        }
    });

    // POST /api/v1/institutions/:id/worker-terminations
    fastify.post('/api/v1/institutions/:id/worker-terminations', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['position_id', 'reason'],
                properties: {
                    position_id: { type: 'integer' },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openWorkerTermination({
                initiatorUserId: req.userId,
                positionId: req.body.position_id,
                reason: req.body.reason,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'İşten çıkarma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/worker-terminations
    fastify.get('/api/v1/institutions/:id/worker-terminations', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listWorkerTerminations({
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

module.exports = employmentRoutes;