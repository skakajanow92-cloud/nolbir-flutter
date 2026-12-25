// src/routes/partnership_routes.js
const partnershipService = require('../services/institution/partnership_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function partnershipRoutes(fastify) {
    const svc = partnershipService(fastify);
    const auth = authService(fastify);

    // ============================================================
    // ORTAKLIK BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/:id/partner-applications
    fastify.post('/api/v1/institutions/:id/partner-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['application_kind', 'currency_code', 'company_value', 'contributions'],
                properties: {
                    application_kind: { type: 'integer', enum: [0, 1] },
                    position_type: { type: 'integer', enum: [2, 3] },
                    currency_code: { type: 'integer', minimum: 0 },
                    company_value: { type: 'number', minimum: 0 },
                    contributions: { type: 'array', items: { type: 'object' } },
                    motivation: { type: 'string', maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitPartnerApplication({
                applicantUserId: req.userId,
                institutionId: Number(req.params.id),
                applicationKind: req.body.application_kind,
                positionType: req.body.position_type,
                currencyCode: req.body.currency_code,
                companyValue: req.body.company_value,
                contributions: req.body.contributions,
                motivation: req.body.motivation,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Ortaklık başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/institutions/:id/partner-applications', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);

            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod) {
                return reply.code(403).send({ success: false, message: 'Yetkiniz yok.' });
            }

            const { rows } = await fastify.pg.query(
                `SELECT a.id AS approval_id,
                    a.approval_status, a.approval_threshold,
                    a.approve_weight, a.reject_weight, a.total_weight,
                    a.request_data, a.created_at, a.expires_at, a.decided_at,
                    d.offered_total_value, d.company_value_snapshot,
                    d.projected_equity_percentage,
                    d.application_kind, d.position_type, d.is_open,
                    d.motivation_text, d.resulting_shareholder_id,
                    (SELECT count(*) FROM nolbir_flutter.approval_votes v WHERE v.approval_id = a.id) AS vote_count,
                    (SELECT count(*) FROM nolbir_flutter.approval_eligible_voters ev WHERE ev.approval_id = a.id) AS voter_count
             FROM nolbir_flutter.approvals a
             LEFT JOIN nolbir_flutter.institution_partner_application_details d ON d.approval_id = a.id
             WHERE a.approval_type IN (4, 5)
               AND (a.request_data->>'institution_id')::int = $1::int
             ORDER BY a.created_at DESC`,
                [institutionId]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        approval_id: r.approval_id,
                        approval_status: Number(r.approval_status),
                        approval_threshold: Number(r.approval_threshold),
                        approve_weight: Number(r.approve_weight),
                        reject_weight: Number(r.reject_weight),
                        total_weight: Number(r.total_weight),
                        request_data: r.request_data,
                        created_at: r.created_at,
                        expires_at: r.expires_at,
                        decided_at: r.decided_at,
                        detail: r.offered_total_value != null ? {
                            offered_total_value: Number(r.offered_total_value),
                            company_value_snapshot: Number(r.company_value_snapshot),
                            projected_equity_percentage: Number(r.projected_equity_percentage),
                            application_kind: Number(r.application_kind),
                            position_type: r.position_type != null ? Number(r.position_type) : null,
                            is_open: r.is_open,
                            motivation_text: r.motivation_text,
                            resulting_shareholder_id: r.resulting_shareholder_id != null ? Number(r.resulting_shareholder_id) : null,
                        } : null,
                        vote_count: Number(r.vote_count),
                        voter_count: Number(r.voter_count),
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

    // POST /api/v1/institutions/:id/partner-exits
    fastify.post('/api/v1/institutions/:id/partner-exits', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['shareholder_id', 'redistribution_mode', 'reason'],
                properties: {
                    shareholder_id: { type: 'integer' },
                    redistribution_mode: { type: 'integer', enum: [0, 1] },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitPartnerExit({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                shareholderId: req.body.shareholder_id,
                redistributionMode: req.body.redistribution_mode,
                reason: req.body.reason,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Ortak çıkış başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/institutions/:id/partner-exits', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { rows } = await fastify.pg.query(
                `SELECT a.id AS approval_id,
                    a.approval_type, a.approval_status, a.approval_threshold,
                    a.approve_weight, a.reject_weight, a.total_weight,
                    a.request_data, a.created_at, a.expires_at, a.decided_at,
                    d.internal_approval_id, d.external_approval_id,
                    d.shareholder_id, d.exit_type, d.redistribution_mode,
                    d.reason, d.is_open
             FROM nolbir_flutter.approvals a
             LEFT JOIN nolbir_flutter.institution_partner_exit_details d ON d.approval_id = a.id
             WHERE a.approval_type IN (5, 16)
               AND (a.request_data->>'institution_id')::int = $1::int
             ORDER BY a.created_at DESC`,
                [req.params.id]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        approval_id: r.approval_id,
                        approval_type: Number(r.approval_type),
                        approval_status: Number(r.approval_status),
                        approval_threshold: Number(r.approval_threshold),
                        approve_weight: Number(r.approve_weight),
                        reject_weight: Number(r.reject_weight),
                        total_weight: Number(r.total_weight),
                        request_data: r.request_data,
                        created_at: r.created_at,
                        expires_at: r.expires_at,
                        decided_at: r.decided_at,
                        internal_approval_id: r.internal_approval_id,
                        external_approval_id: r.external_approval_id,
                        shareholder_id: r.shareholder_id,
                        exit_type: r.exit_type,
                        redistribution_mode: r.redistribution_mode,
                        reason: r.reason,
                        is_open: r.is_open,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(500).send({
                success: false, statusCode: 500, message: err.message
            });
        }
    });
}

module.exports = partnershipRoutes;