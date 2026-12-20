// src/routes/position_routes.js
const positionService = require('../services/position_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function positionRoutes(fastify) {
    const svc = positionService(fastify);
    const auth = authService(fastify);

    // GET /api/v1/positions/types — pozisyon türleri
    fastify.get('/api/v1/positions/types', async (req, reply) => {
        try {
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: svc.listPositionTypes() });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // GET /api/v1/positions/work-modes — çalışma modları
    fastify.get('/api/v1/positions/work-modes', async (req, reply) => {
        try {
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: svc.listWorkModes() });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // src/routes/position_routes.js — GET endpoint'leri güncelle

    fastify.get('/api/v1/institutions/:id/positions', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
            if (req.query.branch_id === 'null') filter.branchId = { $exists: false };
            else if (req.query.branch_id) filter.branchId = req.query.branch_id;
            if (req.query.department_id === 'null') filter.departmentId = { $exists: false };
            else if (req.query.department_id) filter.departmentId = req.query.department_id;
            if (req.query.work_mode != null) filter.workMode = Number(req.query.work_mode);
            if (req.query.position_type != null) filter.positionType = Number(req.query.position_type);

            const docs = await fastify.docs.read.find('worker_institution_positions', filter, {
                limit: Math.min(200, Number(req.query.limit) || 100),
                sort: { positionType: 1, userId: 1 },
            });

            // Kullanıcı adlarını toplu çek (Postgres — küçük sorgu)
            const userIds = [...new Set(docs.map(d => d.userId).filter(Boolean))];
            let userMap = {};
            if (userIds.length > 0) {
                const { rows: users } = await fastify.pg.query(
                    `SELECT id, email, full_name, user_name FROM nolbir_flutter.users WHERE id = ANY($1::int[])`,
                    [userIds]
                );
                for (const u of users) userMap[u.id] = u;
            }

            const items = docs.map(d => ({
                position_id: Number(d.id),
                user_id: d.userId,
                institution_id: d.institutionId,
                branch_id: d.branchId || null,
                department_id: d.departmentId || null,
                position_type: d.positionType,
                job_title: d.jobTitle || null,
                work_mode: d.workMode,
                monthly_salary: d.monthlySalary,
                commission_rate: d.commissionRate,
                currency: d.currency,
                is_active: d.isActive,
                started_at: d.startedAt,
                user: userMap[d.userId] ? {
                    user_id: userMap[d.userId].id,
                    email: userMap[d.userId].email,
                    full_name: userMap[d.userId].full_name,
                    user_name: userMap[d.userId].user_name,
                } : null,
            }));

            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { items, count: items.length } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.get('/api/v1/institutions/:id/positions/:positionId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
            const doc = await fastify.docs.read.getByKey('worker_institution_positions', Number(req.params.positionId));
            if (!doc || Number(doc.institutionId) !== institutionId) {
                return sendResponse(reply, { statusCode: 404, message: 'Pozisyon bulunamadı.' });
            }
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { position: doc } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/:id/positions — doğrudan oluşturma (admin/genesis)
    fastify.post('/api/v1/institutions/:id/positions', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['user_id'],
                properties: {
                    user_id: { type: 'integer' },
                    position_type: { type: 'integer', enum: [0, 1, 2, 3] },
                    branch_id: { type: 'string', format: 'uuid' },
                    department_id: { type: 'string', format: 'uuid' },
                    job_title: { type: 'string', maxLength: 100 },
                    work_mode: { type: 'integer', enum: [0, 1, 2] },
                    monthly_salary: { type: 'number', minimum: 0 },
                    commission_rate: { type: 'number', minimum: 0, maximum: 1 },
                    currency: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.createPosition({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                userId: req.body.user_id,
                positionType: req.body.position_type ?? 0,
                branchId: req.body.branch_id || null,
                departmentId: req.body.department_id || null,
                jobTitle: req.body.job_title || null,
                workMode: req.body.work_mode ?? 0,
                monthlySalary: req.body.monthly_salary ?? 0,
                commissionRate: req.body.commission_rate ?? 0,
                currency: req.body.currency ?? 0,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Pozisyon oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PATCH /api/v1/institutions/:id/positions/:positionId
    fastify.patch('/api/v1/institutions/:id/positions/:positionId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.updatePosition({
                institutionId: Number(req.params.id),
                positionId: Number(req.params.positionId),
                requesterUserId: req.userId,
                fields: req.body || {},
            });
            return sendResponse(reply, { statusCode: 200, message: 'Pozisyon güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/positions/:positionId/apply-preset
    fastify.post('/api/v1/institutions/:id/positions/:positionId/apply-preset', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['preset_key'],
                properties: {
                    preset_key: { type: 'string', minLength: 1, maxLength: 50 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            // permission_screen_map.json'dan preset'i bul
            const presetKey = req.body.preset_key;
            const path = require('path');
            const fs = require('fs');
            const mapPath = process.env.PERMISSION_SCREEN_MAP_PATH
                || path.join(process.env.REGISTRY_ROOT || '', 'enum_maps', 'permission_screen_map.json');
            const raw = JSON.parse(fs.readFileSync(mapPath, 'utf8'));
            const preset = (raw.role_presets || []).find(p => p.key === presetKey);
            if (!preset) {
                return sendResponse(reply, {
                    statusCode: 404, message: `Preset bulunamadı: ${presetKey}`,
                    error: { code: 'PRESET_NOT_FOUND' },
                });
            }

            // Preset'in yetkilerini permission_key'lardan permission_id'lere çevir
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // Pozisyonu kilitle
                const { rows: pos } = await client.query(
                    `SELECT id, institution_id, user_id, is_active
                   FROM nolbir_flutter.worker_institution_positions
                  WHERE id = $1::int AND institution_id = $2::int FOR UPDATE`,
                    [Number(req.params.positionId), Number(req.params.id)]
                );
                if (!pos[0] || !pos[0].is_active) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, {
                        statusCode: 404, message: 'Pozisyon bulunamadı veya aktif değil.',
                        error: { code: 'POSITION_NOT_FOUND' },
                    });
                }

                // Yetki key'lerini ID'lere çevir
                const { rows: perms } = await client.query(
                    `SELECT id, permission_key FROM nolbir_flutter.worker_permission_catalog
                  WHERE permission_key = ANY($1::smallint[]) AND is_active`,
                    [preset.permissions.map(p => Number(p))]
                );
                // Not: permission_key smallint, preset.permissions içindeki string key'ler
                // permission_screen_map'teki code'lar. Bu eşleme için permissions dizisinden
                // key → code map'i gerekir. Aşağıdaki alternatif: tüm permissions'ı oku, key ile eşle.

                // Daha güvenli: permission_screen_map'teki permissions dizisinden key → code bul
                const keyToCode = new Map();
                for (const p of (raw.permissions || [])) {
                    keyToCode.set(p.key, p.code);
                }
                const codes = preset.permissions.map(k => keyToCode.get(k)).filter(Boolean);
                if (codes.length === 0) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, {
                        statusCode: 400, message: 'Preset yetkileri çözümlenemedi.',
                        error: { code: 'PRESET_PERMISSIONS_EMPTY' },
                    });
                }

                const { rows: permRows } = await client.query(
                    `SELECT id, permission_key FROM nolbir_flutter.worker_permission_catalog
                  WHERE permission_key = ANY($1::smallint[]) AND is_active`,
                    [codes]
                );

                // Mevcut yetkileri al (silinecek olanlar)
                const { rows: existing } = await client.query(
                    `SELECT permission_id, is_active
                   FROM nolbir_flutter.worker_position_permissions
                  WHERE position_id = $1::int AND is_active`,
                    [Number(req.params.positionId)]
                );
                const existingIds = new Set(existing.map(e => e.permission_id));
                const newIds = new Set(permRows.map(p => p.id));

                // Verilecek yetkiler
                let granted = 0;
                for (const p of permRows) {
                    if (existingIds.has(p.id)) continue;
                    await client.query(
                        `INSERT INTO nolbir_flutter.worker_position_permissions
                        (position_id, permission_id, granted_by_user_id, is_active)
                     VALUES ($1::int, $2::int, $3::int, true)
                     ON CONFLICT (position_id, permission_id) DO UPDATE
                     SET is_active = true, revoked_at = NULL, revoked_by_user_id = NULL,
                         granted_by_user_id = EXCLUDED.granted_by_user_id, granted_at = CURRENT_TIMESTAMP
                     WHERE worker_position_permissions.is_active = false`,
                        [Number(req.params.positionId), p.id, req.userId]
                    );
                    granted++;
                }

                // Preset dışındaki yetkileri kaldır
                let revoked = 0;
                for (const e of existing) {
                    if (newIds.has(e.permission_id)) continue;
                    await client.query(
                        `UPDATE nolbir_flutter.worker_position_permissions
                        SET is_active = false, revoked_at = CURRENT_TIMESTAMP, revoked_by_user_id = $1::int
                      WHERE position_id = $2::int AND permission_id = $3::int`,
                        [req.userId, Number(req.params.positionId), e.permission_id]
                    );
                    revoked++;
                }

                await client.query('COMMIT');
                return sendResponse(reply, {
                    statusCode: 200,
                    message: `Preset uygulandı: ${preset.name} (${granted} verildi, ${revoked} geri alındı).`,
                    data: {
                        preset_key: presetKey,
                        preset_name: preset.name,
                        granted,
                        revoked,
                        total_permissions: permRows.length,
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = positionRoutes;