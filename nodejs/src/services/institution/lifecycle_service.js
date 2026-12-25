// src/services/institution/lifecycle_service.js
//
// Kurum kapatma, askıya alma, reaktivasyon + süspansiyon log.

const { assertUserActive } = require('./helpers');

function lifecycleService(fastify) {
    const pg = () => fastify.pg;

    async function submitInstitutionClosure({
        initiatorUserId, institutionId, reason, closurePath,
        platformInstitutionId = null, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_closure(
                $1::int, $2::int, $3::text, $4::smallint, $5::int, $6::int
            ) AS application_id`,
                [institutionId, initiatorUserId, reason, closurePath, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                application_id: rows[0].application_id,
                status: 'PENDING',
                note: closurePath === 0
                    ? 'İç onay açıldı. İç onay sonrası dış onay açılacak.'
                    : 'Dış onay (platform) doğrudan açıldı.'
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listInstitutionClosures({ institutionId, requesterUserId, limit }) {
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
            `SELECT a.id AS application_id,
                a.institution_id, a.closure_path, a.reason,
                a.institution_closure_application_status AS status,
                a.internal_approval_id, a.external_approval_id,
                a.created_at, a.approved_at, a.closed_at,
                ia.approval_status AS internal_status,
                ia.approve_weight AS internal_approve_weight,
                ia.total_weight AS internal_total_weight,
                ea.approval_status AS external_status,
                ea.approve_weight AS external_approve_weight,
                ea.total_weight AS external_total_weight
           FROM nolbir_flutter.institution_closure_applications a
           LEFT JOIN nolbir_flutter.approvals ia ON ia.id = a.internal_approval_id
           LEFT JOIN nolbir_flutter.approvals ea ON ea.id = a.external_approval_id
          WHERE a.institution_id = $1::int
          ORDER BY a.created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map(r => ({
                application_id: r.application_id,
                institution_id: Number(r.institution_id),
                closure_path: Number(r.closure_path),
                reason: r.reason,
                status: Number(r.status),
                status_label: ['PENDING', 'IN_PROGRESS', 'CLOSED', 'REJECTED', 'CANCELLED'][Number(r.status)] || 'UNKNOWN',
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
                approved_at: r.approved_at,
                closed_at: r.closed_at,
            })),
            count: rows.length,
        };
    }

    async function finalizeInstitutionClosure({ executorUserId, applicationId }) {
        await assertUserActive(executorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_finalize_institution_closure($1::uuid, $2::int)`,
                [applicationId, executorUserId]
            );
            await client.query('COMMIT');
            return { finalized: true, application_id: applicationId };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openInstitutionSuspension({
        initiatorUserId, institutionId, reason, effectiveUntil = null,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_suspension(
                $1::int, $2::int, $3::text, $4::timestamptz, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, initiatorUserId, reason, effectiveUntil, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return { approval_id: rows[0].approval_id, status: 'PENDING' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openInstitutionReactivation({
        initiatorUserId, institutionId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_reactivation(
                $1::int, $2::int, $3::text, $4::int, $5::int
            ) AS approval_id`,
                [institutionId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return { approval_id: rows[0].approval_id, status: 'PENDING' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listSuspensionLog({ institutionId, requesterUserId, limit }) {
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
            `SELECT id, institution_id, approval_id, action_type,
                previous_status, new_status, reason,
                effective_from, effective_until, performed_by_user_id, created_at
           FROM nolbir_flutter.institution_suspension_log
          WHERE institution_id = $1::int
          ORDER BY created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map(r => ({
                id: r.id,
                institution_id: Number(r.institution_id),
                approval_id: r.approval_id,
                action_type: Number(r.action_type),
                action_type_label: ['SUSPEND', 'REACTIVATE'][Number(r.action_type)] || 'UNKNOWN',
                previous_status: Number(r.previous_status),
                new_status: Number(r.new_status),
                reason: r.reason,
                effective_from: r.effective_from,
                effective_until: r.effective_until,
                performed_by_user_id: r.performed_by_user_id ? Number(r.performed_by_user_id) : null,
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    return {
        submitInstitutionClosure, listInstitutionClosures, finalizeInstitutionClosure,
        openInstitutionSuspension, openInstitutionReactivation, listSuspensionLog,
    };
}

module.exports = lifecycleService;