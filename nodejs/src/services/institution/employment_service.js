// src/services/institution/employment_service.js
//
// İşe alım başvurusu + kararı, işten çıkarma (iki katmanlı).

const { assertUserActive } = require('./helpers');

function employmentService(fastify) {
    const pg = () => fastify.pg;

    // ============================================================
    // İŞE ALIM BAŞVURUSU
    // ============================================================
    async function submitEmploymentApplication({
        applicantUserId, institutionId, positionType, proposedMonthlySalary,
        proposedCommissionRate, currencyCode, coverNote,
    }) {
        await assertUserActive(applicantUserId);

        // Zaten aktif pozisyon var mı?
        const { rows: pos } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.worker_institution_positions
             WHERE user_id = $1 AND institution_id = $2 AND is_active LIMIT 1`,
            [applicantUserId, institutionId]
        );
        if (pos[0]) {
            throw Object.assign(new Error('Bu kurumda zaten aktif pozisyonunuz var.'), { statusCode: 409 });
        }

        // Bekleyen başvuru var mı?
        const { rows: existing } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.institution_employment_applications
             WHERE institution_id = $1 AND applicant_user_id = $2
               AND institution_employment_application_status = 0 LIMIT 1`,
            [institutionId, applicantUserId]
        );
        if (existing[0]) {
            throw Object.assign(new Error('Zaten bekleyen bir başvurunuz var.'), { statusCode: 409 });
        }

        const { rows } = await pg().query(
            `INSERT INTO nolbir_flutter.institution_employment_applications
                (institution_id, applicant_user_id, position_type,
                 proposed_monthly_salary, proposed_commission_rate, currency,
                 cover_note, institution_employment_application_status)
             VALUES ($1, $2, $3, $4, $5, $6, $7, 0)
             RETURNING id, created_at`,
            [
                institutionId, applicantUserId, positionType ?? 0,
                proposedMonthlySalary ?? 0, proposedCommissionRate ?? 0,
                currencyCode ?? 0, coverNote || null,
            ]
        );

        return { application_id: rows[0].id, status: 'PENDING', created_at: rows[0].created_at };
    }

    // İşe alım kararı (mevcut sp_decide_employment_application)
    async function decideEmploymentApplication({ reviewerUserId, applicationId, approve, reviewNote }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_decide_employment_application($1, $2, $3, $4)`,
                [applicationId, reviewerUserId, approve, reviewNote || null]
            );
            await client.query('COMMIT');
            return { decided: true, approved: approve };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // İŞTEN ÇIKARMA (İKİ KATMANLI)
    // ============================================================
    async function openWorkerTermination({
        initiatorUserId, positionId, reason, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            await client.query(
                `CALL nolbir_flutter.sp_open_worker_termination($1::int, $2::text, $3::int, $4::int)`,
                [positionId, reason, initiatorUserId, validDays]
            );

            const { rows } = await client.query(
                `SELECT termination_internal_approval_id
               FROM nolbir_flutter.worker_institution_positions
              WHERE id = $1::int`,
                [positionId]
            );

            await client.query('COMMIT');
            return {
                position_id: positionId,
                internal_approval_id: rows[0]?.termination_internal_approval_id,
                status: 'PENDING',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listWorkerTerminations({ institutionId, requesterUserId, limit }) {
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
        const { rows } = await pg().query(
            `SELECT a.id AS approval_id,
                a.approval_type, a.approval_status, a.approval_threshold,
                a.approve_weight, a.reject_weight, a.total_weight,
                a.request_data, a.created_at, a.expires_at, a.decided_at,
                p.id AS position_id,
                p.user_id AS worker_user_id,
                p.termination_internal_approval_id,
                p.termination_external_approval_id,
                u.email AS worker_email,
                u.full_name AS worker_full_name
           FROM nolbir_flutter.approvals a
           LEFT JOIN nolbir_flutter.worker_institution_positions p
             ON p.termination_internal_approval_id = a.id
             OR p.termination_external_approval_id = a.id
           LEFT JOIN nolbir_flutter.users u ON u.id = p.user_id
          WHERE a.approval_type IN (20, 21)
            AND (a.request_data->>'institution_id')::int = $1::int
          ORDER BY a.created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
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
                position_id: r.position_id ? Number(r.position_id) : null,
                worker: {
                    user_id: r.worker_user_id ? Number(r.worker_user_id) : null,
                    email: r.worker_email,
                    full_name: r.worker_full_name,
                },
                termination_internal_approval_id: r.termination_internal_approval_id,
                termination_external_approval_id: r.termination_external_approval_id,
            })),
            count: rows.length,
        };
    }

    return {
        submitEmploymentApplication,
        decideEmploymentApplication,
        openWorkerTermination,
        listWorkerTerminations,
    };
}

module.exports = employmentService;