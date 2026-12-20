// src/services/branch_service.js
// Şube yönetimi: CRUD + branch_type + departman bağlantısı
// Yazma işlemleri: prosedür/fonksiyon üzerinden veya doğrudan tablo (şube özel durum)

const crypto = require('crypto');

function branchService(fastify) {
    const pg = () => fastify.pg;

    const BRANCH_TYPES = {
        0: 'HEADQUARTERS',
        1: 'RETAIL_STORE',
        2: 'SALES_OFFICE',
        3: 'FACTORY',
        4: 'PRODUCTION_FACILITY',
        5: 'WAREHOUSE',
        6: 'SERVICE_CENTER',
        7: 'ONLINE',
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
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403, code: 'NOT_AUTHORIZED' });
        }
    }

    function normalizeBranch(r) {
        return {
            branch_id: r.id,
            institution_id: Number(r.institution_id),
            branch_code: r.branch_code,
            branch_name: r.branch_name,
            branch_type: Number(r.branch_type),
            branch_type_label: BRANCH_TYPES[Number(r.branch_type)] || 'UNKNOWN',
            country_code: Number(r.country_code),
            is_headquarters: r.is_headquarters,
            is_active: r.is_active,
            verified_at: r.verified_at,
            address: r.institution_branch_address,
            latitude: r.latitude ? Number(r.latitude) : null,
            longitude: r.longitude ? Number(r.longitude) : null,
            manager_user_id: r.manager_user_id ? Number(r.manager_user_id) : null,
            local_tax_number: r.local_tax_number,
            created_at: r.created_at,
            updated_at: r.updated_at,
        };
    }

    // ============================================================
    // LİSTELEME
    // ============================================================
    async function listBranches({ institutionId, requesterUserId, branchType, isActive = true, limit }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const lim = Math.min(200, Math.max(1, Number(limit) || 100));
        const conds = ['institution_id = $1::int'];
        const params = [institutionId];
        let i = 2;
        if (branchType != null) {
            conds.push(`branch_type = $${i++}::smallint`);
            params.push(Number(branchType));
        }
        if (isActive != null) {
            conds.push(`is_active = $${i++}`);
            params.push(Boolean(isActive));
        }
        params.push(lim);
        const { rows } = await pg().query(
            `SELECT * FROM nolbir_flutter.institution_branches
             WHERE ${conds.join(' AND ')}
             ORDER BY is_headquarters DESC, branch_type, branch_name
             LIMIT $${i}`,
            params
        );
        return { items: rows.map(normalizeBranch), count: rows.length };
    }

    async function getBranch({ institutionId, branchId, requesterUserId }) {
        await assertPartnerOrModerator(requesterUserId, institutionId);
        const { rows } = await pg().query(
            `SELECT * FROM nolbir_flutter.institution_branches
             WHERE id = $1::uuid AND institution_id = $2::int`,
            [branchId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Şube bulunamadı.'), { statusCode: 404 });
        return { branch: normalizeBranch(rows[0]) };
    }

    // ============================================================
    // ŞUBE OLUŞTURMA (başvuru akışı dışında — doğrudan admin)
    // ============================================================
    // NOT: Normal akışta şube açılışı başvuru ile olur (submitBranchApplication).
    // Bu fonksiyon sadece genesis/migration veya doğrudan ekleme için.
    async function createBranch({
        institutionId, requesterUserId, branchCode, branchName, branchType,
        countryCode, address, latitude, longitude, isHeadquarters = false,
        managerUserId = null,
    }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        if (!branchCode || !branchName || countryCode == null) {
            throw Object.assign(new Error('branch_code, branch_name, country_code zorunlu.'), { statusCode: 400 });
        }
        const bt = Number(branchType ?? 1);
        if (!Number.isInteger(bt) || bt < 0 || bt > 7) {
            throw Object.assign(new Error('branch_type 0-7 arası olmalı.'), { statusCode: 400 });
        }
        if (isHeadquarters && bt !== 0) {
            throw Object.assign(new Error('is_headquarters=true ise branch_type=0 (HEADQUARTERS) olmalı.'), { statusCode: 400 });
        }
        if (!isHeadquarters && bt === 0) {
            throw Object.assign(new Error('branch_type=0 sadece HQ şubesi için kullanılabilir.'), { statusCode: 400 });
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

            // branch_code çakışması
            const { rows: clash } = await client.query(
                `SELECT 1 FROM nolbir_flutter.institution_branches
                  WHERE institution_id = $1::int AND branch_code = $2::text LIMIT 1`,
                [institutionId, branchCode]
            );
            if (clash[0]) {
                throw Object.assign(new Error('Bu şube kodu zaten kullanılıyor.'), { statusCode: 409, code: 'BRANCH_CODE_TAKEN' });
            }

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.institution_branches
                    (institution_id, branch_code, branch_name, branch_type, country_code,
                     manager_user_id, institution_branch_address, is_headquarters,
                     latitude, longitude, verified_at, is_active)
                 VALUES ($1::int, $2::text, $3::text, $4::smallint, $5::smallint,
                         $6::int, $7::text, $8::boolean,
                         $9::numeric, $10::numeric, CURRENT_TIMESTAMP, true)
                 RETURNING *`,
                [
                    institutionId, branchCode, branchName, bt, Number(countryCode),
                    managerUserId, address || null, Boolean(isHeadquarters),
                    latitude || null, longitude || null,
                ]
            );
            await client.query('COMMIT');
            return { branch: normalizeBranch(rows[0]) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => {});
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // ŞUBE GÜNCELLEME (branch_type, manager vb.)
    // ============================================================
    async function updateBranch({
        institutionId, branchId, requesterUserId, fields,
    }) {
        await assertUserActive(requesterUserId);
        await assertPartnerOrModerator(requesterUserId, institutionId);

        const allowed = {
            branch_name: 'string',
            branch_type: 'int',
            manager_user_id: 'int',
            institution_branch_address: 'string',
            latitude: 'number',
            longitude: 'number',
            local_tax_number: 'string',
            local_tax_office: 'string',
        };

        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`), { statusCode: 400, code: 'FIELD_NOT_ALLOWED' });
            }
            if (v === undefined) continue;
            if (v === null || v === '') {
                updates[k] = null;
            } else if (allowed[k] === 'int') {
                const n = Number(v);
                if (!Number.isInteger(n)) throw Object.assign(new Error(`${k} sayı olmalı.`), { statusCode: 400 });
                updates[k] = n;
            } else if (allowed[k] === 'number') {
                updates[k] = Number(v);
            } else {
                updates[k] = String(v).slice(0, 200);
            }
        }
        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }

        // branch_type doğrulama
        if (updates.branch_type !== undefined) {
            const bt = Number(updates.branch_type);
            if (bt < 0 || bt > 7) {
                throw Object.assign(new Error('branch_type 0-7 arası olmalı.'), { statusCode: 400 });
            }
            // HQ kontrolü
            const { rows: cur } = await pg().query(
                `SELECT is_headquarters FROM nolbir_flutter.institution_branches
                  WHERE id = $1::uuid AND institution_id = $2::int`,
                [branchId, institutionId]
            );
            if (!cur[0]) throw Object.assign(new Error('Şube bulunamadı.'), { statusCode: 404 });
            if (cur[0].is_headquarters && bt !== 0) {
                throw Object.assign(new Error('HQ şubesinin türü sadece 0 (HEADQUARTERS) olabilir.'), { statusCode: 400 });
            }
            if (!cur[0].is_headquarters && bt === 0) {
                throw Object.assign(new Error('branch_type=0 sadece HQ şubesi için kullanılabilir.'), { statusCode: 400 });
            }
        }

        const cols = Object.keys(updates);
        const vals = Object.values(updates);
        const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
        const { rows } = await pg().query(
            `UPDATE nolbir_flutter.institution_branches
                SET ${setClause}, updated_at = CURRENT_TIMESTAMP
              WHERE id = $${cols.length + 1}::uuid AND institution_id = $${cols.length + 2}::int
              RETURNING *`,
            [...vals, branchId, institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Şube bulunamadı.'), { statusCode: 404 });
        return { branch: normalizeBranch(rows[0]) };
    }

    // ============================================================
    // ŞUBE TİPLERİ
    // ============================================================
    function listBranchTypes() {
        return {
            types: Object.entries(BRANCH_TYPES).map(([code, label]) => ({
                code: Number(code),
                label,
            })),
        };
    }

    return {
        listBranches,
        getBranch,
        createBranch,
        updateBranch,
        listBranchTypes,
        BRANCH_TYPES,
    };
}

module.exports = branchService;