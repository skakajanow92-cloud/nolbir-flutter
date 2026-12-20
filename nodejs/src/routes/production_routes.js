// src/routes/production_routes.js
// Work centers, production operations, MTO, BOM versiyon

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function productionRoutes(fastify) {
    const auth = authService(fastify);

    async function assertPartnerOrModerator(userId, institutionId) {
        const { rows } = await fastify.pg.query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }
    }

    // ============================================================
    // 1) WORK CENTERS
    // ============================================================

    fastify.get('/api/v1/institutions/:id/work-centers', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);
            const { rows } = await fastify.pg.query(
                `SELECT * FROM nolbir_flutter.work_centers
                  WHERE institution_id = $1::int AND is_active = true
                  ORDER BY work_center_code`,
                [institutionId]
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.post('/api/v1/institutions/:id/work-centers', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['work_center_code', 'work_center_name'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    work_center_code: { type: 'string', minLength: 1, maxLength: 30 },
                    work_center_name: { type: 'string', minLength: 1, maxLength: 150 },
                    work_center_type: { type: 'integer', enum: [0, 1, 2, 3] },
                    cost_rate_per_hour: { type: 'number', minimum: 0 },
                    parallel_stations: { type: 'integer', minimum: 1 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);
            const { rows } = await fastify.pg.query(
                `INSERT INTO nolbir_flutter.work_centers
                    (institution_id, branch_id, work_center_code, work_center_name, work_center_type, cost_rate_per_hour, parallel_stations)
                 VALUES ($1::int, $2::uuid, $3::text, $4::text, $5::smallint, $6::numeric, $7::int)
                 RETURNING *`,
                [institutionId, req.body.branch_id || null, req.body.work_center_code,
                    req.body.work_center_name, req.body.work_center_type ?? 0,
                    req.body.cost_rate_per_hour || null, req.body.parallel_stations ?? 1]
            );
            return sendResponse(reply, { statusCode: 201, message: 'İş merkezi oluşturuldu.', data: { work_center: rows[0] } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 2) PRODUCTION OPERATIONS
    // ============================================================

    // GET /api/v1/production-runs/:runId/operations
    fastify.get('/api/v1/production-runs/:runId/operations', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const runId = req.params.runId;
            const { rows } = await fastify.pg.query(
                `SELECT po.*, wc.work_center_name, wc.work_center_code
                   FROM nolbir_flutter.production_operations po
                   LEFT JOIN nolbir_flutter.work_centers wc ON wc.id = po.work_center_id
                  WHERE po.production_run_id = $1::uuid
                  ORDER BY po.operation_sequence`,
                [runId]
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/production-runs/:runId/operations
    fastify.post('/api/v1/production-runs/:runId/operations', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['operation_sequence', 'operation_name'],
                properties: {
                    operation_sequence: { type: 'integer', minimum: 1 },
                    operation_name: { type: 'string', minLength: 1, maxLength: 100 },
                    work_center_id: { type: 'string', format: 'uuid' },
                    planned_start: { type: 'string', format: 'date-time' },
                    planned_end: { type: 'string', format: 'date-time' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const runId = req.params.runId;
            const { rows } = await fastify.pg.query(
                `INSERT INTO nolbir_flutter.production_operations
                    (production_run_id, operation_sequence, operation_name, work_center_id, planned_start, planned_end)
                 VALUES ($1::uuid, $2::smallint, $3::text, $4::uuid, $5::timestamptz, $6::timestamptz)
                 RETURNING *`,
                [runId, req.body.operation_sequence, req.body.operation_name,
                    req.body.work_center_id || null, req.body.planned_start || null, req.body.planned_end || null]
            );
            return sendResponse(reply, { statusCode: 201, message: 'Operasyon eklendi.', data: { operation: rows[0] } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // PATCH /api/v1/production-operations/:operationId/status
    fastify.patch('/api/v1/production-operations/:operationId/status', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['operation_status'],
                properties: {
                    operation_status: { type: 'integer', enum: [0, 1, 2, 3, 4] },
                    qty_good: { type: 'integer', minimum: 0 },
                    qty_scrap: { type: 'integer', minimum: 0 },
                    notes: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const opId = req.params.operationId;
            const b = req.body;
            const sets = ['operation_status = $1::smallint', 'updated_at = CURRENT_TIMESTAMP'];
            const vals = [b.operation_status];
            let i = 2;

            if (b.operation_status === 1) {
                sets.push(`actual_start = COALESCE(actual_start, CURRENT_TIMESTAMP)`);
            }
            if (b.operation_status === 2 || b.operation_status === 3) {
                sets.push(`actual_end = COALESCE(actual_end, CURRENT_TIMESTAMP)`);
            }
            if (b.qty_good !== undefined) { sets.push(`qty_good = $${i++}::int`); vals.push(b.qty_good); }
            if (b.qty_scrap !== undefined) { sets.push(`qty_scrap = $${i++}::int`); vals.push(b.qty_scrap); }
            if (b.notes !== undefined) { sets.push(`notes = $${i++}::text`); vals.push(b.notes); }

            const { rows } = await fastify.pg.query(
                `UPDATE nolbir_flutter.production_operations
                    SET ${sets.join(', ')}
                  WHERE id = $${i}::uuid
                  RETURNING *`,
                [...vals, opId]
            );
            if (!rows[0]) return sendResponse(reply, { statusCode: 404, message: 'Operasyon bulunamadı.' });
            return sendResponse(reply, { statusCode: 200, message: 'Operasyon güncellendi.', data: { operation: rows[0] } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 3) MTO — ÖZEL SİPARİŞ ÜRETİMİ
    // ============================================================

    // GET /api/v1/institutions/:id/mto-runs — MTO üretim partileri
    fastify.get('/api/v1/institutions/:id/mto-runs', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);
            const { rows } = await fastify.pg.query(
                `SELECT pr.*, oi.order_id, oi.listing_id, oi.quantity AS order_quantity
                   FROM nolbir_flutter.production_runs pr
                   LEFT JOIN nolbir_flutter.order_items oi ON oi.id = pr.order_item_id
                  WHERE pr.institution_id = $1::int AND pr.production_type = 1
                  ORDER BY pr.created_at DESC
                  LIMIT 100`,
                [institutionId]
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 4) BOM VERSİYONLAMA
    // ============================================================

    // GET /api/v1/listings/:listingId/recipes — tüm versiyonlar
    fastify.get('/api/v1/listings/:listingId/recipes', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const listingId = req.params.listingId;
            const { rows } = await fastify.pg.query(
                `SELECT pr.*, (SELECT COUNT(*) FROM nolbir_flutter.production_recipe_components prc WHERE prc.recipe_id = pr.id) AS component_count
                   FROM nolbir_flutter.production_recipes pr
                  WHERE pr.listing_id = $1::uuid
                  ORDER BY pr.version DESC`,
                [listingId]
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/listings/:listingId/recipes — yeni versiyon oluştur
    fastify.post('/api/v1/listings/:listingId/recipes', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['institution_id', 'recipe_name', 'output_quantity', 'output_unit_type'],
                properties: {
                    institution_id: { type: 'integer' },
                    recipe_name: { type: 'string', minLength: 1, maxLength: 150 },
                    output_quantity: { type: 'number', minimum: 0.01 },
                    output_unit_type: { type: 'integer' },
                    effective_from: { type: 'string', format: 'date' },
                    effective_until: { type: 'string', format: 'date' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const listingId = req.params.listingId;
            const institutionId = Number(req.body.institution_id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // Mevcut versiyon max
                const { rows: vRow } = await client.query(
                    `SELECT COALESCE(MAX(version), 0) + 1 AS next_version
                       FROM nolbir_flutter.production_recipes WHERE listing_id = $1::uuid`,
                    [listingId]
                );
                const nextVersion = Number(vRow[0].next_version);

                // Eski aktif versiyonu pasife al + effective_until
                await client.query(
                    `UPDATE nolbir_flutter.production_recipes
                        SET is_active = false,
                            effective_until = COALESCE(effective_until, $1::date - INTERVAL '1 day'),
                            updated_at = CURRENT_TIMESTAMP
                      WHERE listing_id = $2::uuid AND is_active = true`,
                    [req.body.effective_from || new Date().toISOString().slice(0, 10), listingId]
                );

                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.production_recipes
                        (institution_id, listing_id, recipe_name, version, output_quantity, output_unit_type, is_active, effective_from, effective_until)
                     VALUES ($1::int, $2::uuid, $3::text, $4::int, $5::numeric, $6::smallint, true, $7::date, $8::date)
                     RETURNING *`,
                    [institutionId, listingId, req.body.recipe_name, nextVersion,
                        String(req.body.output_quantity), req.body.output_unit_type,
                        req.body.effective_from || new Date().toISOString().slice(0, 10),
                        req.body.effective_until || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: `Yeni reçete versiyonu oluşturuldu (v${nextVersion}).`, data: { recipe: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // GET /api/v1/listings/:listingId/recipes/active?date=YYYY-MM-DD — tarihe göre aktif reçete
    fastify.get('/api/v1/listings/:listingId/recipes/active', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const listingId = req.params.listingId;
            const date = req.query.date || new Date().toISOString().slice(0, 10);
            const institutionId = req.query.institution_id != null ? Number(req.query.institution_id) : null;
            const { rows } = await fastify.pg.query(
                `SELECT pr.*,
                        (SELECT COUNT(*) FROM nolbir_flutter.production_recipe_components prc WHERE prc.recipe_id = pr.id) AS component_count
                   FROM nolbir_flutter.production_recipes pr
                  WHERE pr.listing_id = $1::uuid
                    AND ($2::int IS NULL OR pr.institution_id = $2::int)
                    AND pr.is_active = true
                    AND pr.effective_from <= $3::date
                    AND (pr.effective_until IS NULL OR pr.effective_until >= $3::date)
                  ORDER BY pr.version DESC
                  LIMIT 1`,
                [listingId, institutionId, date]
            );
            if (!rows[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Bu tarihte aktif reçete yok.' });
            }
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { recipe: rows[0] } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = productionRoutes;