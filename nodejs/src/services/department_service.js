// src/services/department_service.js
// Departman yönetimi: CRUD + hiyerarşi + yönetici atama

function departmentService(fastify) {
    const pg = () => fastify.pg;

    const DEPARTMENT_TYPES = {
        0: 'OPERATIONS',
        1: 'SALES',
        2: 'FINANCE',
        3: 'HR',
        4: 'PRODUCTION',
        5: 'LOGISTICS',
        6: 'IT',
        7: 'COMPLIANCE',
        8: 'MANAGEMENT',
        9: 'OTHER',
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

    function normalizeDept(r) {
        return {
            department_id: r.id,
            institution_id: Number(r.institution_id),
            branch_id: r.branch_id || null,
            department_code: r.department_code,
            department_name: r.department_name,
            department_type: Number(r.department_type),
            department_type_label: DEPARTMENT_TYPES[Number(r.department_type)] || 'UNKNOWN',
            parent_department_id: r.parent_department_id || null,
            manager_user_id: r.manager_user_id ? Number(r.manager_user_id) : null,
            is_active: r.is_active,
            created_at: r.created_at,
            updated_at: r.updated_at,
        };
    }

    // ============================================================
    // LİSTELEME
    // ============================================================
    async function listDepartments({ institutionId, requesterUserId, branchId, departmentType, isActive = true }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const conds = ['institution_id = $1::int'];
        const params = [institutionId];
        let i = 2;
        if (branchId !== undefined) {
            if (branchId === null) {
                conds.push('branch_id IS NULL');
            } else {
                conds.push(`branch_id = $${i++}::uuid`);
                params.push(branchId);
            }
        }
        if (departmentType != null) {
            conds.push(`department_type = $${i++}::smallint`);
            params.push(Number(departmentType));
        }
        if (isActive != null) {
            conds.push(`is_active = $${i++}`);
            params.push(Boolean(isActive));
        }
        const { rows } = await pg().query(
            `SELECT * FROM nolbir_flutter.institution_departments
             WHERE ${conds.join(' AND ')}
             ORDER BY department_type, department_name`,
            params
        );
        return { items: rows.map(normalizeDept), count: rows.length };
    }

    async function getDepartment({ institutionId, departmentId, requesterUserId }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const { rows } = await pg().query(
            `SELECT * FROM nolbir_flutter.institution_departments
              WHERE id = $1::uuid AND institution_id = $2::int`,
            [departmentId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Departman bulunamadı.'), { statusCode: 404 });
        return { department: normalizeDept(rows[0]) };
    }

    // ============================================================
    // DEPARTMAN OLUŞTURMA
    // ============================================================
    async function createDepartment({
        institutionId, requesterUserId, branchId = null, departmentCode, departmentName,
        departmentType = 0, parentDepartmentId = null, managerUserId = null,
    }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        if (!departmentCode || !departmentName) {
            throw Object.assign(new Error('department_code, department_name zorunlu.'), { statusCode: 400 });
        }
        const dt = Number(departmentType);
        if (!Number.isInteger(dt) || dt < 0 || dt > 9) {
            throw Object.assign(new Error('department_type 0-9 arası olmalı.'), { statusCode: 400 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows: inst } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.institutions WHERE id = $1::int FOR UPDATE`,
                [institutionId]
            );
            if (!inst[0]) throw Object.assign(new Error('Kurum bulunamadı.'), { statusCode: 404 });
            if (!inst[0].is_active) throw Object.assign(new Error('Kurum aktif değil.'), { statusCode: 403 });

            // branch_id verilmişse aynı kuruma ait olmalı
            if (branchId) {
                const { rows: br } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.institution_branches
                      WHERE id = $1::uuid AND institution_id = $2::int`,
                    [branchId, institutionId]
                );
                if (!br[0]) {
                    throw Object.assign(new Error('Şube bu kuruma ait değil.'), { statusCode: 400, code: 'BRANCH_MISMATCH' });
                }
            }

            // parent_department_id verilmişse aynı kuruma ait olmalı
            if (parentDepartmentId) {
                const { rows: p } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.institution_departments
                      WHERE id = $1::uuid AND institution_id = $2::int AND is_active`,
                    [parentDepartmentId, institutionId]
                );
                if (!p[0]) {
                    throw Object.assign(new Error('Üst departman bulunamadı veya bu kuruma ait değil.'), { statusCode: 400, code: 'PARENT_NOT_FOUND' });
                }
            }

            // department_code çakışması (aynı kurum + aynı branch_code)
            const { rows: clash } = await client.query(
                `SELECT 1 FROM nolbir_flutter.institution_departments
                  WHERE institution_id = $1::int
                    AND COALESCE(branch_id, '00000000-0000-0000-0000-000000000000'::uuid)
                        = COALESCE($2::uuid, '00000000-0000-0000-0000-000000000000'::uuid)
                    AND department_code = $3::text
                  LIMIT 1`,
                [institutionId, branchId, departmentCode]
            );
            if (clash[0]) {
                throw Object.assign(new Error('Bu departman kodu bu kapsamda zaten kullanılıyor.'), { statusCode: 409, code: 'DEPT_CODE_TAKEN' });
            }

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.institution_departments
                    (institution_id, branch_id, department_code, department_name,
                     department_type, parent_department_id, manager_user_id, is_active)
                 VALUES ($1::int, $2::uuid, $3::text, $4::text, $5::smallint, $6::uuid, $7::int, true)
                 RETURNING *`,
                [institutionId, branchId, departmentCode, departmentName, dt, parentDepartmentId, managerUserId]
            );
            await client.query('COMMIT');
            return { department: normalizeDept(rows[0]) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => {});
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // DEPARTMAN GÜNCELLEME
    // ============================================================
    async function updateDepartment({ institutionId, departmentId, requesterUserId, fields }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        const allowed = {
            department_name: 'string',
            department_type: 'int',
            parent_department_id: 'uuid',
            manager_user_id: 'int',
            is_active: 'boolean',
        };
        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`), { statusCode: 400 });
            }
            if (v === undefined) continue;
            if (allowed[k] === 'int') {
                updates[k] = v === null || v === '' ? null : Number(v);
            } else if (allowed[k] === 'boolean') {
                updates[k] = Boolean(v);
            } else if (allowed[k] === 'uuid') {
                updates[k] = v === null || v === '' ? null : v;
            } else {
                updates[k] = v === null ? null : String(v).slice(0, 200);
            }
        }
        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }
        if (updates.department_type !== undefined && updates.department_type !== null) {
            const dt = Number(updates.department_type);
            if (dt < 0 || dt > 9) {
                throw Object.assign(new Error('department_type 0-9 arası olmalı.'), { statusCode: 400 });
            }
        }

        const cols = Object.keys(updates);
        const vals = Object.values(updates);
        const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
        const { rows } = await pg().query(
            `UPDATE nolbir_flutter.institution_departments
                SET ${setClause}, updated_at = CURRENT_TIMESTAMP
              WHERE id = $${cols.length + 1}::uuid AND institution_id = $${cols.length + 2}::int
              RETURNING *`,
            [...vals, departmentId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Departman bulunamadı.'), { statusCode: 404 });
        return { department: normalizeDept(rows[0]) };
    }

    // ============================================================
    // DEPARTMAN SİLME (soft-delete)
    // ============================================================
    async function deactivateDepartment({ institutionId, departmentId, requesterUserId }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            // Aktif çalışan var mı?
            const { rows: workers } = await client.query(
                `SELECT 1 FROM nolbir_flutter.worker_institution_positions
                  WHERE department_id = $1::uuid AND is_active LIMIT 1`,
                [departmentId]
            );
            if (workers[0]) {
                await client.query('ROLLBACK');
                throw Object.assign(
                    new Error('Bu departmanda aktif çalışan var. Önce çalışanları taşıyın veya sonlandırın.'),
                    { statusCode: 409, code: 'DEPT_HAS_ACTIVE_WORKERS' }
                );
            }
            const { rows } = await client.query(
                `UPDATE nolbir_flutter.institution_departments
                    SET is_active = false, updated_at = CURRENT_TIMESTAMP
                  WHERE id = $1::uuid AND institution_id = $2::int
                  RETURNING *`,
                [departmentId, institutionId]
            );
            await client.query('COMMIT');
            if (!rows[0]) throw Object.assign(new Error('Departman bulunamadı.'), { statusCode: 404 });
            return { department: normalizeDept(rows[0]) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => {});
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // DEPARTMAN TİPLERİ
    // ============================================================
    function listDepartmentTypes() {
        return {
            types: Object.entries(DEPARTMENT_TYPES).map(([code, label]) => ({
                code: Number(code),
                label,
            })),
        };
    }

    return {
        listDepartments,
        getDepartment,
        createDepartment,
        updateDepartment,
        deactivateDepartment,
        listDepartmentTypes,
        DEPARTMENT_TYPES,
    };
}

module.exports = departmentService;