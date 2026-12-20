// src/services/position_service.js
// Pozisyon yönetimi: CRUD + work_mode + department + job_title
// Mevcut: işe alım başvurusu, işten çıkarma akışları zaten var.
// Bu servis: mevcut pozisyonları listeleme, güncelleme, yeni pozisyon açma.

function positionService(fastify) {
    const pg = () => fastify.pg;

    const POSITION_TYPES = {
        0: 'SALARIED_EMPLOYEE',
        1: 'COMMISSION_WORKER',
        2: 'EQUITY_PARTNER',
        3: 'MANAGING_PARTNER',
    };

    const WORK_MODES = {
        0: 'ONSITE',
        1: 'REMOTE',
        2: 'HYBRID',
    };

    async function assertUserActive(userId) {
        const { rows } = await pg().query(
            `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
    }

    async function assertPartnerOrModerator(userId, institutionId) {
        const { rows } = await pg().query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }
    }

    function normalizePosition(r) {
        return {
            position_id: Number(r.id),
            user_id: Number(r.user_id),
            institution_id: Number(r.institution_id),
            branch_id: r.branch_id || null,
            department_id: r.department_id || null,
            position_type: Number(r.position_type),
            position_type_label: POSITION_TYPES[Number(r.position_type)] || 'UNKNOWN',
            job_title: r.job_title || null,
            work_mode: Number(r.work_mode),
            work_mode_label: WORK_MODES[Number(r.work_mode)] || 'UNKNOWN',
            monthly_salary: String(r.monthly_salary),
            commission_rate: String(r.commission_rate),
            currency: Number(r.currency),
            is_active: r.is_active,
            started_at: r.started_at,
            ended_at: r.ended_at,
            termination_type: r.termination_type ? Number(r.termination_type) : null,
            termination_reason: r.termination_reason,
            created_at: r.created_at,
            updated_at: r.updated_at,
        };
    }

    // ============================================================
    // LİSTELEME
    // ============================================================
    async function listPositions({
        institutionId, requesterUserId, branchId, departmentId, workMode,
        positionType, isActive = true, limit,
    }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const lim = Math.min(200, Math.max(1, Number(limit) || 100));
        const conds = ['p.institution_id = $1::int'];
        const params = [institutionId];
        let i = 2;
        if (branchId !== undefined) {
            if (branchId === null) {
                conds.push('p.branch_id IS NULL');
            } else {
                conds.push(`p.branch_id = $${i++}::uuid`);
                params.push(branchId);
            }
        }
        if (departmentId !== undefined) {
            if (departmentId === null) {
                conds.push('p.department_id IS NULL');
            } else {
                conds.push(`p.department_id = $${i++}::uuid`);
                params.push(departmentId);
            }
        }
        if (workMode != null) {
            conds.push(`p.work_mode = $${i++}::smallint`);
            params.push(Number(workMode));
        }
        if (positionType != null) {
            conds.push(`p.position_type = $${i++}::smallint`);
            params.push(Number(positionType));
        }
        if (isActive != null) {
            conds.push(`p.is_active = $${i++}`);
            params.push(Boolean(isActive));
        }
        params.push(lim);

        const { rows } = await pg().query(
            `SELECT p.*,
                    u.email AS user_email, u.full_name AS user_full_name, u.user_name AS user_username,
                    b.branch_name, b.branch_code,
                    d.department_name, d.department_code
               FROM nolbir_flutter.worker_institution_positions p
               JOIN nolbir_flutter.users u ON u.id = p.user_id
               LEFT JOIN nolbir_flutter.institution_branches b ON b.id = p.branch_id
               LEFT JOIN nolbir_flutter.institution_departments d ON d.id = p.department_id
              WHERE ${conds.join(' AND ')}
              ORDER BY p.position_type, u.full_name
              LIMIT $${i}`,
            params
        );

        return {
            items: rows.map((r) => ({
                ...normalizePosition(r),
                user: {
                    user_id: Number(r.user_id),
                    email: r.user_email,
                    full_name: r.user_full_name,
                    user_name: r.user_username,
                },
                branch: r.branch_id ? { branch_id: r.branch_id, branch_code: r.branch_code, branch_name: r.branch_name } : null,
                department: r.department_id ? { department_id: r.department_id, department_code: r.department_code, department_name: r.department_name } : null,
            })),
            count: rows.length,
        };
    }

    async function getPosition({ institutionId, positionId, requesterUserId }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const { rows } = await pg().query(
            `SELECT p.*,
                    u.email AS user_email, u.full_name AS user_full_name, u.user_name AS user_username,
                    b.branch_name, b.branch_code,
                    d.department_name, d.department_code
               FROM nolbir_flutter.worker_institution_positions p
               JOIN nolbir_flutter.users u ON u.id = p.user_id
               LEFT JOIN nolbir_flutter.institution_branches b ON b.id = p.branch_id
               LEFT JOIN nolbir_flutter.institution_departments d ON d.id = p.department_id
              WHERE p.id = $1::int AND p.institution_id = $2::int`,
            [positionId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Pozisyon bulunamadı.'), { statusCode: 404 });
        const r = rows[0];
        return {
            position: {
                ...normalizePosition(r),
                user: {
                    user_id: Number(r.user_id),
                    email: r.user_email,
                    full_name: r.user_full_name,
                    user_name: r.user_username,
                },
                branch: r.branch_id ? { branch_id: r.branch_id, branch_code: r.branch_code, branch_name: r.branch_name } : null,
                department: r.department_id ? { department_id: r.department_id, department_code: r.department_code, department_name: r.department_name } : null,
            },
        };
    }

    // ============================================================
    // POZİSYON GÜNCELLEME (work_mode, department, job_title, salary)
    // ============================================================
    async function updatePosition({ institutionId, positionId, requesterUserId, fields }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        const allowed = {
            department_id: 'uuid',
            job_title: 'string',
            work_mode: 'int',
            branch_id: 'uuid',
            monthly_salary: 'numeric',
            commission_rate: 'numeric',
            currency: 'int',
        };
        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`), { statusCode: 400 });
            }
            if (v === undefined) continue;
            if (v === null || v === '') {
                updates[k] = null;
            } else if (allowed[k] === 'int') {
                updates[k] = Number(v);
            } else if (allowed[k] === 'numeric') {
                updates[k] = String(v);
            } else if (allowed[k] === 'uuid') {
                updates[k] = String(v);
            } else {
                updates[k] = String(v).slice(0, 200);
            }
        }
        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }
        if (updates.work_mode !== undefined && updates.work_mode !== null) {
            const wm = Number(updates.work_mode);
            if (wm < 0 || wm > 2) {
                throw Object.assign(new Error('work_mode 0-2 arası olmalı.'), { statusCode: 400 });
            }
        }

        const cols = Object.keys(updates);
        const vals = Object.values(updates);
        const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
        const { rows } = await pg().query(
            `UPDATE nolbir_flutter.worker_institution_positions
                SET ${setClause}, updated_at = CURRENT_TIMESTAMP
              WHERE id = $${cols.length + 1}::int AND institution_id = $${cols.length + 2}::int
              RETURNING *`,
            [...vals, positionId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Pozisyon bulunamadı.'), { statusCode: 404 });
        return { position: normalizePosition(rows[0]) };
    }

    // ============================================================
    // POZİSYON OLUŞTURMA (doğrudan — başvuru akışı dışında)
    // ============================================================
    // NOT: Normal akışta işe alım başvurusu + sp_decide_employment_application kullanılır.
    // Bu fonksiyon genesis/admin doğrudan ekleme için.
    async function createPosition({
        institutionId, requesterUserId, userId, positionType = 0,
        branchId = null, departmentId = null, jobTitle = null,
        workMode = 0, monthlySalary = 0, commissionRate = 0, currency = 0,
    }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Kullanıcı aktif mi?
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1::int FOR UPDATE`,
                [userId]
            );
            if (!u[0] || !u[0].is_active) {
                throw Object.assign(new Error('Kullanıcı bulunamadı veya aktif değil.'), { statusCode: 404 });
            }

            // Aynı kurumda aktif pozisyon var mı?
            const { rows: existing } = await client.query(
                `SELECT 1 FROM nolbir_flutter.worker_institution_positions
                  WHERE user_id = $1::int AND institution_id = $2::int AND is_active LIMIT 1`,
                [userId, institutionId]
            );
            if (existing[0]) {
                throw Object.assign(new Error('Kullanıcının bu kurumda zaten aktif pozisyonu var.'), { statusCode: 409, code: 'ALREADY_ACTIVE_POSITION' });
            }

            // branch_id verilmişse aynı kuruma ait olmalı
            if (branchId) {
                const { rows: br } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.institution_branches
                      WHERE id = $1::uuid AND institution_id = $2::int`,
                    [branchId, institutionId]
                );
                if (!br[0]) throw Object.assign(new Error('Şube bu kuruma ait değil.'), { statusCode: 400 });
            }

            // department_id verilmişse aynı kuruma ait olmalı
            if (departmentId) {
                const { rows: dept } = await client.query(
                    `SELECT branch_id FROM nolbir_flutter.institution_departments
                      WHERE id = $1::uuid AND institution_id = $2::int AND is_active`,
                    [departmentId, institutionId]
                );
                if (!dept[0]) throw Object.assign(new Error('Departman bulunamadı veya bu kuruma ait değil.'), { statusCode: 400 });
                // Departman şubeye özel ve çalışan şubesizse → hata
                if (dept[0].branch_id && !branchId) {
                    throw Object.assign(new Error('Departman şubeye özel; çalışan aynı şubede olmalı.'), { statusCode: 400 });
                }
                if (dept[0].branch_id && branchId && dept[0].branch_id !== branchId) {
                    throw Object.assign(new Error('Departman farklı şubede; çalışanın şubesi departmanla eşleşmeli.'), { statusCode: 400 });
                }
            }

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.worker_institution_positions
                    (user_id, institution_id, branch_id, department_id, position_type,
                     job_title, work_mode, monthly_salary, commission_rate, currency, is_active)
                 VALUES ($1::int, $2::int, $3::uuid, $4::uuid, $5::smallint,
                         $6::text, $7::smallint, $8::numeric, $9::numeric, $10::smallint, true)
                 RETURNING *`,
                [
                    userId, institutionId, branchId, departmentId, Number(positionType),
                    jobTitle, Number(workMode), String(monthlySalary || 0),
                    String(commissionRate || 0), Number(currency || 0),
                ]
            );
            await client.query('COMMIT');
            return { position: normalizePosition(rows[0]) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => {});
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // SABİTLER
    // ============================================================
    function listPositionTypes() {
        return { types: Object.entries(POSITION_TYPES).map(([c, l]) => ({ code: Number(c), label: l })) };
    }
    function listWorkModes() {
        return { modes: Object.entries(WORK_MODES).map(([c, l]) => ({ code: Number(c), label: l })) };
    }

    return {
        listPositions,
        getPosition,
        updatePosition,
        createPosition,
        listPositionTypes,
        listWorkModes,
        POSITION_TYPES,
        WORK_MODES,
    };
}

module.exports = positionService;