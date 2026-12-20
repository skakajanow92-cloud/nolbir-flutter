// src/routes/permission_routes.js
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function permissionRoutes(fastify) {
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
    // YETKİ KATALOĞU
    // ============================================================

    // GET /api/v1/permissions/catalog — tüm yetki kataloğu (auth gerekmez)
    fastify.get('/api/v1/permissions/catalog', async (req, reply) => {
        try {
            const { rows } = await fastify.pg.query(
                `SELECT id, permission_key, screen_key, description, required_license_type,
                        is_sensitive, is_default_for_employee, is_active
                   FROM nolbir_flutter.worker_permission_catalog
                  WHERE is_active = true
                  ORDER BY permission_key`
            );
            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    items: rows.map(r => ({
                        id: Number(r.id),
                        permission_key: Number(r.permission_key),
                        screen_key: r.screen_key,
                        description: r.description,
                        required_license_type: r.required_license_type != null ? Number(r.required_license_type) : null,
                        is_sensitive: r.is_sensitive,
                        is_default_for_employee: r.is_default_for_employee,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // GET /api/v1/permissions/catalog/:permissionKey — tek yetki detayı
    fastify.get('/api/v1/permissions/catalog/:permissionKey', async (req, reply) => {
        try {
            const key = Number(req.params.permissionKey);
            if (!Number.isInteger(key)) {
                return sendResponse(reply, { statusCode: 400, message: 'Geçersiz permission_key.' });
            }
            const { rows } = await fastify.pg.query(
                `SELECT id, permission_key, screen_key, description, required_license_type,
                        is_sensitive, is_default_for_employee, is_active
                   FROM nolbir_flutter.worker_permission_catalog
                  WHERE permission_key = $1::smallint`,
                [key]
            );
            if (!rows[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Yetki bulunamadı.' });
            }
            const r = rows[0];
            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    permission: {
                        id: Number(r.id),
                        permission_key: Number(r.permission_key),
                        screen_key: r.screen_key,
                        description: r.description,
                        required_license_type: r.required_license_type != null ? Number(r.required_license_type) : null,
                        is_sensitive: r.is_sensitive,
                        is_default_for_employee: r.is_default_for_employee,
                        is_active: r.is_active,
                    },
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // ============================================================
    // POZİSYON YETKİLERİ (liste)
    // ============================================================

    // GET /api/v1/institutions/:id/positions/:positionId/permissions
    fastify.get('/api/v1/institutions/:id/positions/:positionId/permissions', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            // Pozisyon bu kuruma mı ait?
            const { rows: pos } = await fastify.pg.query(
                `SELECT id, user_id, position_type
                   FROM nolbir_flutter.worker_institution_positions
                  WHERE id = $1::int AND institution_id = $2::int`,
                [Number(req.params.positionId), institutionId]
            );
            if (!pos[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Pozisyon bulunamadı.' });
            }

            // Aktif yetkiler + iptal edilmiş yetkiler
            const { rows } = await fastify.pg.query(
                `SELECT wpp.id, wpp.permission_id, wpp.is_active,
                        wpp.granted_by_user_id, wpp.granted_at,
                        wpp.revoked_at, wpp.revoked_by_user_id,
                        wpc.permission_key, wpc.description, wpc.screen_key,
                        wpc.required_license_type, wpc.is_sensitive, wpc.is_default_for_employee
                   FROM nolbir_flutter.worker_position_permissions wpp
                   JOIN nolbir_flutter.worker_permission_catalog wpc ON wpc.id = wpp.permission_id
                  WHERE wpp.position_id = $1::int
                  ORDER BY wpc.permission_key`,
                [Number(req.params.positionId)]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    position_id: Number(req.params.positionId),
                    institution_id: institutionId,
                    permissions: rows.map(r => ({
                        id: Number(r.id),
                        permission_id: Number(r.permission_id),
                        permission_key: Number(r.permission_key),
                        description: r.description,
                        screen_key: r.screen_key,
                        required_license_type: r.required_license_type != null ? Number(r.required_license_type) : null,
                        is_sensitive: r.is_sensitive,
                        is_default_for_employee: r.is_default_for_employee,
                        is_active: r.is_active,
                        granted_by_user_id: r.granted_by_user_id ? Number(r.granted_by_user_id) : null,
                        granted_at: r.granted_at,
                        revoked_at: r.revoked_at,
                        revoked_by_user_id: r.revoked_by_user_id ? Number(r.revoked_by_user_id) : null,
                    })),
                    count: rows.length,
                    active_count: rows.filter(r => r.is_active).length,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // ETKİN YETKİLER (kullanıcının fiili yetkileri)
    // ============================================================

    // GET /api/v1/institutions/:id/users/:userId/effective-permissions
    fastify.get('/api/v1/institutions/:id/users/:userId/effective-permissions', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const userId = Number(req.params.userId);
            await assertPartnerOrModerator(req.userId, institutionId);

            const { rows } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_effective_permission_keys($1::int, $2::int) AS keys`,
                [userId, institutionId]
            );
            const keys = rows[0]?.keys || [];

            // Katalog detaylarını al
            const { rows: catalog } = await fastify.pg.query(
                `SELECT permission_key, screen_key, description, is_sensitive
                   FROM nolbir_flutter.worker_permission_catalog
                  WHERE permission_key = ANY($1::smallint[])`,
                [keys]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    user_id: userId,
                    institution_id: institutionId,
                    effective_permission_keys: keys,
                    effective_permissions: catalog.map(r => ({
                        permission_key: Number(r.permission_key),
                        screen_key: r.screen_key,
                        description: r.description,
                        is_sensitive: r.is_sensitive,
                    })),
                    count: keys.length,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/users/:userId/permission/:permissionKey — tek yetki sorgusu
    fastify.get('/api/v1/institutions/:id/users/:userId/permission/:permissionKey', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const userId = Number(req.params.userId);
            const permissionKey = Number(req.params.permissionKey);
            await assertPartnerOrModerator(req.userId, institutionId);

            const { rows } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_user_has_permission($1::int, $2::int, $3::smallint) AS has`,
                [userId, institutionId, permissionKey]
            );
            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    user_id: userId,
                    institution_id: institutionId,
                    permission_key: permissionKey,
                    has_permission: rows[0]?.has === true,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // YETKİ VERME / GERİ ALMA
    // ============================================================

    // POST /api/v1/institutions/:id/positions/:positionId/permissions
    // Body: { permission_keys: [101, 102, ...] }
    fastify.post('/api/v1/institutions/:id/positions/:positionId/permissions', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['permission_keys'],
                properties: {
                    permission_keys: {
                        type: 'array',
                        items: { type: 'integer' },
                        minItems: 1,
                        maxItems: 50,
                    },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const positionId = Number(req.params.positionId);

            // Pozisyon bu kuruma mı ait?
            const { rows: pos } = await fastify.pg.query(
                `SELECT id, institution_id, is_active
                   FROM nolbir_flutter.worker_institution_positions
                  WHERE id = $1::int AND institution_id = $2::int`,
                [positionId, institutionId]
            );
            if (!pos[0] || !pos[0].is_active) {
                return sendResponse(reply, { statusCode: 404, message: 'Pozisyon bulunamadı veya aktif değil.' });
            }

            const granted = [];
            const errors = [];
            for (const key of req.body.permission_keys) {
                try {
                    const client = await fastify.pg.connect();
                    try {
                        await client.query('BEGIN');
                        // permission_key → permission_id
                        const { rows: permRows } = await client.query(
                            `SELECT id FROM nolbir_flutter.worker_permission_catalog
                              WHERE permission_key = $1::smallint AND is_active`,
                            [key]
                        );
                        if (!permRows[0]) {
                            await client.query('ROLLBACK');
                            errors.push({ permission_key: key, error: 'PERMISSION_NOT_FOUND' });
                            continue;
                        }
                        await client.query(
                            `CALL nolbir_flutter.sp_grant_worker_permission($1::int, $2::int, $3::int)`,
                            [positionId, permRows[0].id, req.userId]
                        );
                        await client.query('COMMIT');
                        granted.push(key);
                    } catch (err) {
                        await client.query('ROLLBACK').catch(() => { });
                        errors.push({ permission_key: key, error: err.message });
                    } finally {
                        client.release();
                    }
                } catch (err) {
                    errors.push({ permission_key: key, error: err.message });
                }
            }

            return sendResponse(reply, {
                statusCode: errors.length === 0 ? 200 : 207,
                message: `${granted.length} yetki verildi${errors.length > 0 ? `, ${errors.length} hata` : ''}.`,
                data: {
                    granted_permission_keys: granted,
                    errors,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/institutions/:id/positions/:positionId/permissions/:permissionKey
    fastify.delete('/api/v1/institutions/:id/positions/:positionId/permissions/:permissionKey', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const positionId = Number(req.params.positionId);
            const permissionKey = Number(req.params.permissionKey);

            const { rows: pos } = await fastify.pg.query(
                `SELECT id, institution_id, is_active
                   FROM nolbir_flutter.worker_institution_positions
                  WHERE id = $1::int AND institution_id = $2::int`,
                [positionId, institutionId]
            );
            if (!pos[0] || !pos[0].is_active) {
                return sendResponse(reply, { statusCode: 404, message: 'Pozisyon bulunamadı veya aktif değil.' });
            }

            // permission_key → permission_id
            const { rows: permRows } = await fastify.pg.query(
                `SELECT id FROM nolbir_flutter.worker_permission_catalog
                  WHERE permission_key = $1::smallint`,
                [permissionKey]
            );
            if (!permRows[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Yetki bulunamadı.' });
            }

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_revoke_worker_permission($1::int, $2::int, $3::int)`,
                    [positionId, permRows[0].id, req.userId]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200, message: 'Yetki geri alındı.',
                data: { position_id: positionId, permission_key: permissionKey },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // TOPLU YETKİ İŞLEMLERİ
    // ============================================================

    // POST /api/v1/institutions/:id/positions/:positionId/permissions/bulk-grant
    // Body: { permission_keys: [101, 102, ...], skip_errors: true }
    // (Yukarıdaki POST ile aynı — tek fark: bulk-grant alias)
    // Aslında aynı endpoint yeterli; bu alias sadece netlik için.

    // POST /api/v1/institutions/:id/positions/:positionId/permissions/clear-all
    // Tüm aktif yetkileri geri al
    fastify.post('/api/v1/institutions/:id/positions/:positionId/permissions/clear-all', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            const positionId = Number(req.params.positionId);

            const { rows: pos } = await fastify.pg.query(
                `SELECT id, institution_id, is_active
                   FROM nolbir_flutter.worker_institution_positions
                  WHERE id = $1::int AND institution_id = $2::int`,
                [positionId, institutionId]
            );
            if (!pos[0] || !pos[0].is_active) {
                return sendResponse(reply, { statusCode: 404, message: 'Pozisyon bulunamadı veya aktif değil.' });
            }

            const client = await fastify.pg.connect();
            let revoked = 0;
            try {
                await client.query('BEGIN');
                const { rows: activePerms } = await client.query(
                    `SELECT permission_id
                       FROM nolbir_flutter.worker_position_permissions
                      WHERE position_id = $1::int AND is_active`,
                    [positionId]
                );
                for (const p of activePerms) {
                    await client.query(
                        `CALL nolbir_flutter.sp_revoke_worker_permission($1::int, $2::int, $3::int)`,
                        [positionId, p.permission_id, req.userId]
                    );
                    revoked++;
                }
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            return sendResponse(reply, {
                statusCode: 200, message: `${revoked} yetki geri alındı.`,
                data: { position_id: positionId, revoked },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // SENSITIVE YETKİ AUDIT (audit_logs'tan)
    // ============================================================

    // GET /api/v1/institutions/:id/permission-audit — hassas yetki değişiklikleri
    fastify.get('/api/v1/institutions/:id/permission-audit', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const lim = Math.min(200, Math.max(1, Number(req.query.limit) || 50));

            const { rows } = await fastify.pg.query(
                `SELECT al.id, al.table_name, al.record_id, al.action,
                        al.old_data, al.new_data, al.changed_at
                   FROM nolbir_flutter.audit_logs al
                  WHERE al.table_name = 'worker_position_permissions'
                    AND al.changed_at >= CURRENT_TIMESTAMP - INTERVAL '30 days'
                  ORDER BY al.changed_at DESC
                  LIMIT $1`,
                [lim]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    items: rows.map(r => ({
                        id: Number(r.id),
                        table_name: r.table_name,
                        record_id: r.record_id,
                        action: Number(r.action),
                        action_label: ['INSERT', 'UPDATE', 'DELETE'][Number(r.action)] || 'UNKNOWN',
                        old_data: r.old_data,
                        new_data: r.new_data,
                        changed_at: r.changed_at,
                    })),
                    count: rows.length,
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

module.exports = permissionRoutes;