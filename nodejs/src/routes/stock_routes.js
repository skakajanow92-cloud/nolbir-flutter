// src/routes/stock_routes.js
// Stok lokasyonları, durum katmanları, sayım, transfer, rezervasyon

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function stockRoutes(fastify) {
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
    // 1) STOK LOKASYONLARI
    // ============================================================

    // GET /api/v1/institutions/:id/stock-locations
    fastify.get('/api/v1/institutions/:id/stock-locations', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const conds = ['institution_id = $1::int', 'is_active = true'];
            const params = [institutionId];
            let i = 2;
            if (req.query.branch_id) {
                conds.push(`branch_id = $${i++}::uuid`);
                params.push(req.query.branch_id);
            }
            if (req.query.location_type != null) {
                conds.push(`location_type = $${i++}::smallint`);
                params.push(Number(req.query.location_type));
            }
            const { rows } = await fastify.pg.query(
                `SELECT * FROM nolbir_flutter.stock_locations
                  WHERE ${conds.join(' AND ')}
                  ORDER BY branch_id, location_code`,
                params
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/institutions/:id/stock-locations
    fastify.post('/api/v1/institutions/:id/stock-locations', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['branch_id', 'location_code'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    parent_location_id: { type: 'string', format: 'uuid' },
                    location_code: { type: 'string', minLength: 1, maxLength: 50 },
                    location_name: { type: 'string', maxLength: 150 },
                    location_type: { type: 'integer', enum: [0, 1, 2, 3, 4, 5] },
                    capacity_units: { type: 'number', minimum: 0 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_locations
                        (institution_id, branch_id, parent_location_id, location_code, location_name, location_type, capacity_units)
                     VALUES ($1::int, $2::uuid, $3::uuid, $4::text, $5::text, $6::smallint, $7::numeric)
                     RETURNING *`,
                    [institutionId, req.body.branch_id, req.body.parent_location_id || null,
                     req.body.location_code, req.body.location_name || null,
                     req.body.location_type ?? 0, req.body.capacity_units || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Lokasyon oluşturuldu.', data: { location: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 2) STOK DURUM KATMANLARI (available, reserved, wip, qc, damaged)
    // ============================================================

    // GET /api/v1/institutions/:id/stock-status
    fastify.get('/api/v1/institutions/:id/stock-status', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const lim = Math.min(200, Math.max(1, Number(req.query.limit) || 100));
            const conds = ['institution_id = $1::int', 'stock_quantity > 0'];
            const params = [institutionId];
            let i = 2;
            if (req.query.branch_id) {
                conds.push(`branch_id = $${i++}::uuid`);
                params.push(req.query.branch_id);
            }
            params.push(lim);
            const { rows } = await fastify.pg.query(
                `SELECT lbs.*,
                        l.listing_title,
                        b.branch_name,
                        sl.location_code, sl.location_name,
                        (stock_quantity - reserved_quantity - wip_quantity - qc_hold_quantity - damaged_quantity) AS available
                   FROM nolbir_flutter.listing_branch_stock lbs
                   JOIN nolbir_flutter.listings l ON l.id = lbs.listing_id
                   JOIN nolbir_flutter.institution_branches b ON b.id = lbs.branch_id
                   LEFT JOIN nolbir_flutter.stock_locations sl ON sl.id = lbs.location_id
                  WHERE ${conds.join(' AND ')}
                  ORDER BY l.listing_title, b.branch_name, lbs.lot_no
                  LIMIT $${i}`,
                params
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/institutions/:id/stock-status/adjust
    // Durum katmanlarını ayarla (wip, qc_hold, damaged)
    fastify.post('/api/v1/institutions/:id/stock-status/adjust', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['listing_id', 'branch_id'],
                properties: {
                    listing_id: { type: 'string', format: 'uuid' },
                    branch_id: { type: 'string', format: 'uuid' },
                    lot_no: { type: 'string' },
                    location_id: { type: 'string', format: 'uuid' },
                    wip_quantity: { type: 'integer', minimum: 0 },
                    qc_hold_quantity: { type: 'integer', minimum: 0 },
                    damaged_quantity: { type: 'integer', minimum: 0 },
                    reason: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const b = req.body;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `UPDATE nolbir_flutter.listing_branch_stock
                        SET wip_quantity = COALESCE($1, wip_quantity),
                            qc_hold_quantity = COALESCE($2, qc_hold_quantity),
                            damaged_quantity = COALESCE($3, damaged_quantity),
                            updated_at = CURRENT_TIMESTAMP
                      WHERE listing_id = $4::uuid
                        AND branch_id = $5::uuid
                        AND institution_id = $6::int
                        AND COALESCE(lot_no, '') = COALESCE($7::text, '')
                        AND COALESCE(location_id, '00000000-0000-0000-0000-000000000000'::uuid)
                            = COALESCE($8::uuid, '00000000-0000-0000-0000-000000000000'::uuid)
                      RETURNING *`,
                    [b.wip_quantity ?? null, b.qc_hold_quantity ?? null, b.damaged_quantity ?? null,
                     b.listing_id, b.branch_id, institutionId, b.lot_no || null, b.location_id || null]
                );
                await client.query('COMMIT');
                if (!rows[0]) {
                    return sendResponse(reply, { statusCode: 404, message: 'Stok satırı bulunamadı.' });
                }
                return sendResponse(reply, { statusCode: 200, message: 'Stok durum katmanları güncellendi.', data: { stock: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 3) STOK SAYIM BELGESİ
    // ============================================================

    // POST /api/v1/institutions/:id/stock-counts
    fastify.post('/api/v1/institutions/:id/stock-counts', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['branch_id', 'document_number'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    document_number: { type: 'string', minLength: 1, maxLength: 50 },
                    count_date: { type: 'string', format: 'date' },
                    notes: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_count_documents
                        (institution_id, branch_id, document_number, count_date, performed_by_user_id, notes)
                     VALUES ($1::int, $2::uuid, $3::text, $4::date, $5::int, $6::text)
                     RETURNING *`,
                    [institutionId, req.body.branch_id, req.body.document_number,
                     req.body.count_date || new Date().toISOString().slice(0, 10),
                     req.userId, req.body.notes || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Sayım belgesi oluşturuldu.', data: { document: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/stock-counts/:documentId/lines — sayım satırı ekle (sistem stoğu otomatik alınır)
    fastify.post('/api/v1/stock-counts/:documentId/lines', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['listing_id', 'counted_quantity'],
                properties: {
                    listing_id: { type: 'string', format: 'uuid' },
                    lot_no: { type: 'string' },
                    location_id: { type: 'string', format: 'uuid' },
                    counted_quantity: { type: 'integer', minimum: 0 },
                    notes: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const documentId = req.params.documentId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows: docRows } = await client.query(
                    `SELECT institution_id, branch_id, count_status
                       FROM nolbir_flutter.stock_count_documents
                      WHERE id = $1::uuid FOR UPDATE`,
                    [documentId]
                );
                if (!docRows[0]) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 404, message: 'Sayım belgesi bulunamadı.' });
                }
                if (Number(docRows[0].count_status) !== 0) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 409, message: 'Sadece DRAFT durumundaki belgeye satır eklenebilir.' });
                }

                // Sistem stoğu
                const { rows: sysRows } = await client.query(
                    `SELECT COALESCE(SUM(stock_quantity), 0)::INTEGER AS sys_qty
                       FROM nolbir_flutter.listing_branch_stock
                      WHERE listing_id = $1::uuid
                        AND branch_id = $2::uuid
                        AND institution_id = $3::int
                        AND COALESCE(lot_no, '') = COALESCE($4::text, '')
                        AND COALESCE(location_id, '00000000-0000-0000-0000-000000000000'::uuid)
                            = COALESCE($5::uuid, '00000000-0000-0000-0000-000000000000'::uuid)`,
                    [req.body.listing_id, docRows[0].branch_id, docRows[0].institution_id,
                     req.body.lot_no || null, req.body.location_id || null]
                );
                const sysQty = Number(sysRows[0].sys_qty);

                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_count_lines
                        (document_id, listing_id, institution_id, branch_id, lot_no, location_id, system_quantity, counted_quantity, notes)
                     VALUES ($1::uuid, $2::uuid, $3::int, $4::uuid, $5::text, $6::uuid, $7::int, $8::int, $9::text)
                     RETURNING *`,
                    [documentId, req.body.listing_id, docRows[0].institution_id, docRows[0].branch_id,
                     req.body.lot_no || null, req.body.location_id || null, sysQty,
                     req.body.counted_quantity, req.body.notes || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Sayım satırı eklendi.', data: { line: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/stock-counts/:documentId/post — sayımı kesinleştir (stok düzeltme hareketleri)
    fastify.post('/api/v1/stock-counts/:documentId/post', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const documentId = req.params.documentId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows: docRows } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_count_documents
                      WHERE id = $1::uuid FOR UPDATE`,
                    [documentId]
                );
                if (!docRows[0]) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 404, message: 'Sayım belgesi bulunamadı.' });
                }
                if (Number(docRows[0].count_status) !== 1) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 409, message: 'Sayım belgesi COUNTED durumunda olmalı.' });
                }
                const doc = docRows[0];

                // Farklı satırlar için stok düzeltme hareketi (movement_type=4 ADJUSTMENT)
                const { rows: lines } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_count_lines
                      WHERE document_id = $1::uuid AND difference <> 0`,
                    [documentId]
                );

                for (const line of lines) {
                    await client.query(
                        `INSERT INTO nolbir_flutter.stock_movements
                            (institution_id, listing_id, branch_id, lot_no, movement_type, quantity_delta, reference_type, reference_id, performed_by_user_id, notes)
                         VALUES ($1::int, $2::uuid, $3::uuid, $4::text, 4, $5::int, 18, $6::uuid, $7::int, $8::text)`,
                        [doc.institution_id, line.listing_id, doc.branch_id, line.lot_no,
                         Number(line.difference), documentId, req.userId,
                         `Stok sayım düzeltmesi: ${doc.document_number}`]
                    );
                }

                // Sayım belgesi POSTED
                await client.query(
                    `UPDATE nolbir_flutter.stock_count_documents
                        SET count_status = 2, approved_by_user_id = $1::int, posted_at = CURRENT_TIMESTAMP
                      WHERE id = $2::uuid`,
                    [req.userId, documentId]
                );
                await client.query('COMMIT');
                return sendResponse(reply, {
                    statusCode: 200, message: `Sayım kesinleştirildi. ${lines.length} düzeltme hareketi oluşturuldu.`,
                    data: { document_id: documentId, adjusted_lines: lines.length },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 4) ŞUBELER ARASI TRANSFER
    // ============================================================

    // POST /api/v1/institutions/:id/stock-transfers
    fastify.post('/api/v1/institutions/:id/stock-transfers', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['transfer_number', 'from_branch_id', 'to_branch_id'],
                properties: {
                    transfer_number: { type: 'string', minLength: 1, maxLength: 50 },
                    from_branch_id: { type: 'string', format: 'uuid' },
                    to_branch_id: { type: 'string', format: 'uuid' },
                    notes: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_transfers
                        (institution_id, transfer_number, from_branch_id, to_branch_id, requested_by_user_id, notes)
                     VALUES ($1::int, $2::text, $3::uuid, $4::uuid, $5::int, $6::text)
                     RETURNING *`,
                    [institutionId, req.body.transfer_number, req.body.from_branch_id, req.body.to_branch_id,
                     req.userId, req.body.notes || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Transfer belgesi oluşturuldu.', data: { transfer: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/stock-transfers/:transferId/lines
    fastify.post('/api/v1/stock-transfers/:transferId/lines', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['listing_id', 'quantity'],
                properties: {
                    listing_id: { type: 'string', format: 'uuid' },
                    lot_no: { type: 'string' },
                    quantity: { type: 'integer', minimum: 1 },
                    notes: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const transferId = req.params.transferId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows: tRows } = await client.query(
                    `SELECT institution_id, transfer_status FROM nolbir_flutter.stock_transfers
                      WHERE id = $1::uuid FOR UPDATE`,
                    [transferId]
                );
                if (!tRows[0] || Number(tRows[0].transfer_status) !== 0) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 409, message: 'Transfer DRAFT durumunda değil.' });
                }
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_transfer_lines
                        (transfer_id, listing_id, institution_id, lot_no, quantity, notes)
                     VALUES ($1::uuid, $2::uuid, $3::int, $4::text, $5::int, $6::text)
                     RETURNING *`,
                    [transferId, req.body.listing_id, tRows[0].institution_id,
                     req.body.lot_no || null, req.body.quantity, req.body.notes || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Transfer satırı eklendi.', data: { line: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/stock-transfers/:transferId/ship — transferi sevk et
    fastify.post('/api/v1/stock-transfers/:transferId/ship', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const transferId = req.params.transferId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows: tRows } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_transfers WHERE id = $1::uuid FOR UPDATE`,
                    [transferId]
                );
                if (!tRows[0] || Number(tRows[0].transfer_status) !== 0) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 409, message: 'Transfer DRAFT durumunda değil.' });
                }
                const t = tRows[0];
                const { rows: lines } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_transfer_lines WHERE transfer_id = $1::uuid`,
                    [transferId]
                );

                // Kaynak şubeden çıkış (TRANSFER_OUT = 5)
                for (const line of lines) {
                    await client.query(
                        `INSERT INTO nolbir_flutter.stock_movements
                            (institution_id, listing_id, branch_id, lot_no, movement_type, quantity_delta, reference_type, reference_id, performed_by_user_id)
                         VALUES ($1::int, $2::uuid, $3::uuid, $4::text, 5, $5::int, 19, $6::uuid, $7::int)`,
                        [t.institution_id, line.listing_id, t.from_branch_id, line.lot_no,
                         -Number(line.quantity), transferId, req.userId]
                    );
                }

                await client.query(
                    `UPDATE nolbir_flutter.stock_transfers
                        SET transfer_status = 1, shipped_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
                      WHERE id = $1::uuid`,
                    [transferId]
                );
                await client.query('COMMIT');
                return sendResponse(reply, {
                    statusCode: 200, message: `Transfer sevk edildi. ${lines.length} kalem çıkış yapıldı.`,
                    data: { transfer_id: transferId, status: 'IN_TRANSIT', line_count: lines.length },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/stock-transfers/:transferId/receive — transferi teslim al
    fastify.post('/api/v1/stock-transfers/:transferId/receive', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const transferId = req.params.transferId;
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows: tRows } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_transfers WHERE id = $1::uuid FOR UPDATE`,
                    [transferId]
                );
                if (!tRows[0] || Number(tRows[0].transfer_status) !== 1) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 409, message: 'Transfer IN_TRANSIT durumunda değil.' });
                }
                const t = tRows[0];
                const { rows: lines } = await client.query(
                    `SELECT * FROM nolbir_flutter.stock_transfer_lines WHERE transfer_id = $1::uuid`,
                    [transferId]
                );

                // Hedef şubeye giriş (TRANSFER_IN = 6)
                for (const line of lines) {
                    await client.query(
                        `INSERT INTO nolbir_flutter.stock_movements
                            (institution_id, listing_id, branch_id, lot_no, movement_type, quantity_delta, reference_type, reference_id, performed_by_user_id)
                         VALUES ($1::int, $2::uuid, $3::uuid, $4::text, 6, $5::int, 19, $6::uuid, $7::int)`,
                        [t.institution_id, line.listing_id, t.to_branch_id, line.lot_no,
                         Number(line.quantity), transferId, req.userId]
                    );
                    await client.query(
                        `UPDATE nolbir_flutter.stock_transfer_lines
                            SET received_quantity = quantity WHERE id = $1::uuid`,
                        [line.id]
                    );
                }

                await client.query(
                    `UPDATE nolbir_flutter.stock_transfers
                        SET transfer_status = 2, received_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
                      WHERE id = $1::uuid`,
                    [transferId]
                );
                await client.query('COMMIT');
                return sendResponse(reply, {
                    statusCode: 200, message: `Transfer teslim alındı. ${lines.length} kalem giriş yapıldı.`,
                    data: { transfer_id: transferId, status: 'RECEIVED', line_count: lines.length },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // ============================================================
    // 5) STOK REZERVASYONLARI
    // ============================================================

    // GET /api/v1/institutions/:id/stock-reservations
    fastify.get('/api/v1/institutions/:id/stock-reservations', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const conds = ['institution_id = $1::int'];
            const params = [institutionId];
            let i = 2;
            if (req.query.reservation_status != null) {
                conds.push(`reservation_status = $${i++}::smallint`);
                params.push(Number(req.query.reservation_status));
            } else {
                conds.push(`reservation_status = 0`);
            }
            const { rows } = await fastify.pg.query(
                `SELECT * FROM nolbir_flutter.stock_reservations
                  WHERE ${conds.join(' AND ')}
                  ORDER BY created_at DESC`,
                params
            );
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items: rows, count: rows.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/institutions/:id/stock-reservations
    fastify.post('/api/v1/institutions/:id/stock-reservations', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['branch_id', 'listing_id', 'quantity'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    listing_id: { type: 'string', format: 'uuid' },
                    lot_no: { type: 'string' },
                    order_item_id: { type: 'string', format: 'uuid' },
                    reservation_type: { type: 'integer', enum: [0, 1, 2] },
                    quantity: { type: 'integer', minimum: 1 },
                    expires_at: { type: 'string', format: 'date-time' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `INSERT INTO nolbir_flutter.stock_reservations
                        (institution_id, branch_id, listing_id, lot_no, order_item_id, reservation_type, quantity, expires_at)
                     VALUES ($1::int, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::smallint, $7::int, $8::timestamptz)
                     RETURNING *`,
                    [institutionId, req.body.branch_id, req.body.listing_id, req.body.lot_no || null,
                     req.body.order_item_id || null, req.body.reservation_type ?? 0,
                     req.body.quantity, req.body.expires_at || null]
                );
                await client.query('COMMIT');
                return sendResponse(reply, { statusCode: 201, message: 'Rezervasyon oluşturuldu.', data: { reservation: rows[0] } });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => {});
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // DELETE /api/v1/stock-reservations/:reservationId — serbest bırak
    fastify.delete('/api/v1/stock-reservations/:reservationId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const reservationId = req.params.reservationId;
            const { rows } = await fastify.pg.query(
                `UPDATE nolbir_flutter.stock_reservations
                    SET reservation_status = 1, resolved_at = CURRENT_TIMESTAMP
                  WHERE id = $1::uuid AND reservation_status = 0
                  RETURNING id, reservation_status, resolved_at`,
                [reservationId]
            );
            if (!rows[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Aktif rezervasyon bulunamadı.' });
            }
            return sendResponse(reply, { statusCode: 200, message: 'Rezervasyon serbest bırakıldı.', data: { reservation: rows[0] } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });
}

module.exports = stockRoutes;