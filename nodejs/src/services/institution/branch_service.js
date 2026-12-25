// src/services/institution/branch_service.js
//
// Şube açma başvurusu + şube kapatma/askıya alma/reaaktivasyon.

const { assertUserActive } = require('./helpers');

function branchService(fastify) {
    const pg = () => fastify.pg;

    // ============================================================
    // ŞUBE AÇILIŞ BAŞVURUSU
    // ============================================================
    async function submitBranchApplication({
        applicantUserId, institutionId, branchCode, branchName, countryCode,
        address, latitude, longitude, localTaxNumber, localTaxOffice,
        localRegistrationNumber, localRegistrationMediaId, addressProofMediaId,
    }) {
        await assertUserActive(applicantUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Bekleyen başvuru var mı?
            const { rows: existing } = await client.query(
                `SELECT id FROM nolbir_flutter.institution_branch_applications
             WHERE institution_id = $1::int AND branch_code = $2::text
               AND institution_branch_application_status = 0 LIMIT 1`,
                [institutionId, branchCode]
            );
            if (existing[0]) {
                throw Object.assign(
                    new Error('Bu şube kodu için bekleyen başvuru var.'),
                    { statusCode: 409, code: 'ALREADY_PENDING' });
            }

            // Trigger fn_check_branch_application_authority çalışır
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.institution_branch_applications
                (institution_id, applicant_user_id, branch_code, branch_name,
                 country_code, address, latitude, longitude,
                 local_tax_number, local_tax_office, local_registration_number,
                 local_registration_media_id, address_proof_media_id,
                 institution_branch_application_status)
             VALUES ($1::int, $2::int, $3::text, $4::text, $5::smallint,
                     $6::text, $7::numeric, $8::numeric,
                     $9::text, $10::text, $11::text,
                     $12::uuid, $13::uuid, 0::smallint)
             RETURNING id, created_at`,
                [
                    institutionId, applicantUserId, branchCode, branchName, countryCode,
                    address, latitude || null, longitude || null,
                    localTaxNumber || null, localTaxOffice || null,
                    localRegistrationNumber || null,
                    localRegistrationMediaId || null, addressProofMediaId,
                ]
            );

            // ★ İç onay aç
            const { rows: approvalRows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_opening_application(
                    $1::uuid, $2::int, $3::int, $4::int
                    ) AS approval_id`,
                [rows[0].id, applicantUserId, institutionId, 30]
            );

            await client.query('COMMIT');
            return {
                application_id: rows[0].id,
                status: 'PENDING',
                internal_approval_id: approvalRows[0].approval_id,
                created_at: rows[0].created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listBranchApplications({ institutionId, requesterUserId, limit }) {
        // Yetki: kurum ortağı veya moderatör
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403, code: 'NOT_AUTHORIZED' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.*, a.internal_approval_id, a.external_approval_id, u.email AS applicant_email, u.full_name AS applicant_full_name
                FROM nolbir_flutter.institution_branch_applications a
                JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                WHERE a.institution_id = $1::int
                ORDER BY a.created_at DESC
                LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map((r) => ({
                application_id: r.id,
                institution_id: Number(r.institution_id),
                applicant: {
                    user_id: Number(r.applicant_user_id),
                    email: r.applicant_email,
                    full_name: r.applicant_full_name,
                },
                branch_code: r.branch_code,
                branch_name: r.branch_name,
                country_code: Number(r.country_code),
                address: r.address,
                latitude: r.latitude ? Number(r.latitude) : null,
                longitude: r.longitude ? Number(r.longitude) : null,
                local_tax_number: r.local_tax_number,
                local_tax_office: r.local_tax_office,
                local_registration_number: r.local_registration_number,
                local_registration_media_id: r.local_registration_media_id,
                address_proof_media_id: r.address_proof_media_id,
                internal_approval_id: r.internal_approval_id,
                external_approval_id: r.external_approval_id,
                status: Number(r.institution_branch_application_status),
                status_label: ['PENDING', 'APPROVED', 'REJECTED'][Number(r.institution_branch_application_status)] || 'UNKNOWN',
                reviewed_by_user_id: r.reviewed_by_user_id != null ? Number(r.reviewed_by_user_id) : null,
                rejection_reason: r.rejection_reason,
                created_branch_id: r.created_branch_id,
                created_at: r.created_at,
                reviewed_at: r.reviewed_at,
            })),
            count: rows.length,
        };
    }

    async function listPendingBranchApplications({ reviewerUserId, limit }) {
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`, [reviewerUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.*, i.institution_name,
                u.email AS applicant_email, u.full_name AS applicant_full_name
         FROM nolbir_flutter.institution_branch_applications a
         JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
         JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
         WHERE a.institution_branch_application_status = 0
         ORDER BY a.created_at ASC
         LIMIT $1`,
            [lim]
        );

        return {
            items: rows.map((r) => ({
                application_id: r.id,
                institution: { id: Number(r.institution_id), name: r.institution_name },
                applicant: {
                    user_id: Number(r.applicant_user_id),
                    email: r.applicant_email,
                    full_name: r.applicant_full_name,
                },
                branch_code: r.branch_code,
                branch_name: r.branch_name,
                country_code: Number(r.country_code),
                address: r.address,
                status: Number(r.institution_branch_application_status),
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    // Şube yaşam döngüsü
    async function openBranchClosure({
        initiatorUserId, institutionId, branchId, reason,
        closurePath = 0, platformInstitutionId = null, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_closure(
                $1::int, $2::uuid, $3::int, $4::text, $5::smallint, $6::int, $7::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason,
                    closurePath, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                institution_id: institutionId,        // ★ eklendi
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: closurePath === 0
                    ? 'İç onay açıldı. İç onay sonrası platform onayı açılacak.'
                    : 'Platform onayı doğrudan açıldı.',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openBranchSuspension({
        initiatorUserId, institutionId, branchId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_suspension(
                $1::int, $2::uuid, $3::int, $4::text, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                institution_id: institutionId,
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: 'Platform dış onayı açıldı (şube bazında).',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openBranchReactivation({
        initiatorUserId, institutionId, branchId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_reactivation(
                $1::int, $2::uuid, $3::int, $4::text, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: 'Platform dış onayı açıldı (şube bazında).',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listBranchClosures({ institutionId, branchId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const conds = ['d.institution_id = $1::int'];
        const params = [institutionId];
        if (branchId) {
            conds.push(`d.branch_id = $${params.length + 1}::uuid`);
            params.push(branchId);
        }
        params.push(lim);

        const { rows } = await pg().query(
            `SELECT d.approval_id, d.institution_id, d.branch_id, d.reason,
                d.closure_path, d.is_open, d.internal_approval_id, d.external_approval_id,
                d.created_at, d.closed_at,
                ia.approval_status AS internal_status,
                ia.approve_weight AS internal_approve_weight,
                ia.total_weight AS internal_total_weight,
                ea.approval_status AS external_status,
                ea.approve_weight AS external_approve_weight,
                ea.total_weight AS external_total_weight
           FROM nolbir_flutter.institution_branch_closure_details d
           LEFT JOIN nolbir_flutter.approvals ia ON ia.id = d.internal_approval_id
           LEFT JOIN nolbir_flutter.approvals ea ON ea.id = d.external_approval_id
          WHERE ${conds.join(' AND ')}
          ORDER BY d.created_at DESC
          LIMIT $${params.length}`,
            params
        );

        return {
            items: rows.map(r => ({
                approval_id: r.approval_id,
                institution_id: Number(r.institution_id),
                branch_id: r.branch_id,
                reason: r.reason,
                closure_path: Number(r.closure_path),
                is_open: r.is_open,
                internal_approval: r.internal_approval_id ? {
                    id: r.internal_approval_id,
                    approval_status: Number(r.internal_status),
                    approve_weight: Number(r.internal_approve_weight),
                    total_weight: Number(r.internal_total_weight),
                } : null,
                external_approval: r.external_approval_id ? {
                    id: r.external_approval_id,
                    approval_status: Number(r.external_status),
                    approve_weight: Number(r.external_approve_weight),
                    total_weight: Number(r.external_total_weight),
                } : null,
                created_at: r.created_at,
                closed_at: r.closed_at,
            })),
            count: rows.length,
        };
    }

    async function listBranchSuspensionLog({ institutionId, branchId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const conds = ['institution_id = $1::int'];
        const params = [institutionId];
        if (branchId) {
            conds.push(`branch_id = $${params.length + 1}::uuid`);
            params.push(branchId);
        }
        params.push(lim);

        const { rows } = await pg().query(
            `SELECT id, branch_id, institution_id, approval_id, action_type,
                previous_status, new_status, reason, effective_until,
                performed_by_user_id, created_at
           FROM nolbir_flutter.branch_suspension_log
          WHERE ${conds.join(' AND ')}
          ORDER BY created_at DESC
          LIMIT $${params.length}`,
            params
        );

        return {
            items: rows.map(r => ({
                id: r.id,
                branch_id: r.branch_id,
                institution_id: Number(r.institution_id),
                approval_id: r.approval_id,
                action_type: Number(r.action_type),
                action_type_label: ['SUSPEND', 'REACTIVATE'][Number(r.action_type)] || 'UNKNOWN',
                previous_status: r.previous_status,
                new_status: r.new_status,
                reason: r.reason,
                effective_until: r.effective_until,
                performed_by_user_id: r.performed_by_user_id ? Number(r.performed_by_user_id) : null,
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    return {
        submitBranchApplication, listBranchApplications, listPendingBranchApplications,
        openBranchClosure, openBranchSuspension, openBranchReactivation,
        listBranchClosures, listBranchSuspensionLog,
    };
}

module.exports = branchService;