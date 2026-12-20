// src/routes/lifecycle_routes.js
// Kurum yaşam döngüsü: red, finalize, sonlandırma, mutabakat, elden çıkarma, kuruluş sermayesi

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function lifecycleRoutes(fastify) {
    const auth = authService(fastify);

    async function assertPartnerOrModerator(userId, institutionId) {
        const { rows } = await fastify.pg.query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403, code: 'NOT_AUTHORIZED' });
        }
    }

    // ============================================================
    // 1) KURULUŞ BAŞVURUSU REDDİ
    // ============================================================
    // POST /api/v1/institutions/applications/:id/reject
    fastify.post('/api/v1/institutions/applications/:id/reject', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const applicationId = req.params.id;

            // Başvuruyu oku (yetki için)
            const { rows: app } = await fastify.pg.query(
                `SELECT applicant_user_id, institution_formation_application_status
                   FROM nolbir_flutter.institution_formation_applications
                  WHERE id = $1::uuid`,
                [applicationId]
            );
            if (!app[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Başvuru bulunamadı.' });
            }

            // Platform moderatörü yetkisi gerekli
            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId]
            );
            if (!mod[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Moderatör değilsiniz.' });
            }

            // Platform kurumu (OPERATIONS_UI_MANAGEMENT lisanslı)
            const { rows: plt } = await fastify.pg.query(
                `SELECT i.id FROM nolbir_flutter.institutions i
                   JOIN nolbir_flutter.institution_licenses l ON l.institution_id = i.id
                  WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active
                  LIMIT 1`
            );
            if (!plt[0]) {
                return sendResponse(reply, { statusCode: 409, message: 'Platform kurumu yok.' });
            }

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_reject_institution_formation($1::uuid, $2::int, $3::int, $4::text)`,
                    [applicationId, req.userId, plt[0].id, req.body.reason]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Kuruluş başvurusu reddedildi.',
                data: { application_id: applicationId, status: 'REJECTED', reason: req.body.reason },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 2) ŞUBE BAŞVURUSU REDDİ
    // ============================================================
    // POST /api/v1/institutions/branch-applications/:id/reject
    fastify.post('/api/v1/institutions/branch-applications/:id/reject', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const applicationId = req.params.id;

            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId]
            );
            if (!mod[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Moderatör değilsiniz.' });
            }

            const { rows: plt } = await fastify.pg.query(
                `SELECT i.id FROM nolbir_flutter.institutions i
                   JOIN nolbir_flutter.institution_licenses l ON l.institution_id = i.id
                  WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active
                  LIMIT 1`
            );
            if (!plt[0]) {
                return sendResponse(reply, { statusCode: 409, message: 'Platform kurumu yok.' });
            }

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_reject_branch_application($1::uuid, $2::int, $3::int, $4::text)`,
                    [applicationId, req.userId, plt[0].id, req.body.reason]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Şube başvurusu reddedildi.',
                data: { application_id: applicationId, status: 'REJECTED', reason: req.body.reason },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 3) ŞUBE KAPATMA KESİNLEŞTİR
    // ============================================================
    // POST /api/v1/institutions/:id/branch-closures/:approvalId/finalize
    fastify.post('/api/v1/institutions/:id/branch-closures/:approvalId/finalize', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const approvalId = req.params.approvalId;
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_finalize_branch_closure($1::uuid, $2::int)`,
                    [approvalId, req.userId]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Şube kapatma kesinleştirildi.',
                data: { institution_id: institutionId, approval_id: approvalId, status: 'CLOSED' },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 4) ÇALIŞAN POZİSYONU SONLANDIR
    // ============================================================
    // POST /api/v1/institutions/:id/worker-positions/:positionId/terminate
    fastify.post('/api/v1/institutions/:id/worker-positions/:positionId/terminate', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const positionId = Number(req.params.positionId);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_terminate_worker_position($1::int, $2::text, $3::int)`,
                    [positionId, req.body.reason, req.userId]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Pozisyon sonlandırıldı.',
                data: { institution_id: institutionId, position_id: positionId, status: 'TERMINATED' },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 5) ÇALIŞAN CÜZDAN MUTABAKATI (settle)
    // ============================================================
    // POST /api/v1/exit-settlements/:sweepId/settle
    fastify.post('/api/v1/exit-settlements/:sweepId/settle', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                properties: {
                    adjustment_amount: { type: 'number', default: 0 },
                    notes: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const sweepId = req.params.sweepId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_settle_worker_wallet_sweep($1::uuid, $2::int, $3::numeric, $4::text)`,
                    [sweepId, req.userId, String(req.body.adjustment_amount ?? 0), req.body.notes || null]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Çalışan cüzdan mutabakatı tamamlandı.',
                data: { sweep_id: sweepId, adjustment_amount: req.body.adjustment_amount ?? 0, status: 'SETTLED' },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 6) MADDİ VARLIK ELDEN ÇIKARMA
    // ============================================================
    // POST /api/v1/fixed-assets/:assetId/dispose
    fastify.post('/api/v1/fixed-assets/:assetId/dispose', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['disposal_status', 'disposal_reason'],
                properties: {
                    disposal_status: { type: 'integer', enum: [2, 3, 4] },
                    disposal_reason: { type: 'string', minLength: 3, maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const assetId = req.params.assetId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_dispose_fixed_asset($1::uuid, $2::smallint, $3::text, $4::int)`,
                    [assetId, req.body.disposal_status, req.body.disposal_reason, req.userId]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Varlık elden çıkarıldı.',
                data: { asset_id: assetId, disposal_status: req.body.disposal_status, status: 'DISPOSED' },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 7) KURULUŞ SERMAYESİ KAYDI
    // ============================================================
    // POST /api/v1/institutions/:id/founding-contribution
    fastify.post('/api/v1/institutions/:id/founding-contribution', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['contribution_type'],
                properties: {
                    contribution_type: { type: 'integer', enum: [0, 1] },
                    cash_amount: { type: 'number', minimum: 0.01 },
                    fixed_asset_id: { type: 'string', format: 'uuid' },
                    valuation_id: { type: 'string', format: 'uuid' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_record_founding_contribution(
                        $1::int, $2::int, $3::smallint, $4::numeric, $5::uuid, $6::uuid
                    )`,
                    [
                        institutionId,
                        req.userId,
                        req.body.contribution_type,
                        req.body.cash_amount != null ? String(req.body.cash_amount) : null,
                        req.body.fixed_asset_id || null,
                        req.body.valuation_id || null,
                    ]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 201,
                message: 'Kuruluş sermayesi kaydedildi.',
                data: {
                    institution_id: institutionId,
                    contribution_type: req.body.contribution_type,
                    cash_amount: req.body.cash_amount ? String(req.body.cash_amount) : null,
                    fixed_asset_id: req.body.fixed_asset_id || null,
                    valuation_id: req.body.valuation_id || null,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = lifecycleRoutes;