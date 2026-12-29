// src/services/media/moderation_service.js
//
// Moderasyon: şikayet, inceleme, ban, eylem log'u.

const { assertUserActive, encodeCursor, decodeCursor } = require('./helper');

function moderationService(fastify) {
    const pg = () => fastify.pg;

    // ============================================================
    // MODERASYON
    // ============================================================

    // Şikayet et
    async function reportContent({ reporterUserId, targetType, targetId, reasonCode, reasonDescription, evidenceMediaIds }) {
        await assertUserActive(pg(), reporterUserId);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_report_content($1, $2, $3, $4, $5, $6::uuid[])`,
                [reporterUserId, targetType, String(targetId), reasonCode, reasonDescription || null, evidenceMediaIds || []]
            );
            await client.query('COMMIT');
            return { reported: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            if (err.code === '23505') {  // unique violation (uq_report_reporter_target)
                throw Object.assign(new Error('Bu içeriği zaten şikayet ettiniz.'), { statusCode: 409, code: 'ALREADY_REPORTED' });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    // Şikayetleri listele (moderatör)
    async function listReports({ moderatorUserId, status, targetType, limit, cursor }) {
        // Moderatör yetkisi kontrolü
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1) AS is_mod`,
            [moderatorUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const conds = [];
        const params = [];
        let i = 1;

        if (status != null) {
            conds.push(`r.report_status = $${i++}::smallint`);
            params.push(Number(status));
        }
        if (targetType != null) {
            conds.push(`r.target_type = $${i++}::smallint`);
            params.push(Number(targetType));
        }
        if (decoded) {
            conds.push(`r.created_at < $${i++}`);
            params.push(decoded.createdAt);
        }
        const where = conds.length > 0 ? `WHERE ${conds.join(' AND ')}` : '';
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT r.id, r.reporter_user_id, r.target_type, r.target_id,
                    r.reason_code, r.reason_description, r.report_status,
                    r.reviewed_by_user_id, r.reviewed_at, r.moderation_action_id,
                    r.evidence_media_ids, r.created_at,
                    u.user_name AS reporter_username, u.full_name AS reporter_full_name
             FROM nolbir_flutter.content_reports r
             JOIN nolbir_flutter.users u ON u.id = r.reporter_user_id
             ${where}
             ORDER BY r.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((r) => ({
                report_id: Number(r.id),
                reporter: {
                    user_id: Number(r.reporter_user_id),
                    user_name: r.reporter_username,
                    full_name: r.reporter_full_name,
                },
                target_type: Number(r.target_type),
                target_id: r.target_id,
                reason_code: Number(r.reason_code),
                reason_description: r.reason_description,
                report_status: Number(r.report_status),
                reviewed_by_user_id: r.reviewed_by_user_id ? Number(r.reviewed_by_user_id) : null,
                reviewed_at: r.reviewed_at,
                moderation_action_id: r.moderation_action_id ? Number(r.moderation_action_id) : null,
                evidence_media_ids: r.evidence_media_ids,
                created_at: r.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Şikayeti incele (moderatör)
    async function moderateReport({ moderatorUserId, reportId, decision, actionType, reason }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_moderate_report($1, $2, $3, $4, $5)`,
                [reportId, moderatorUserId, decision, actionType || null, reason || null]
            );
            await client.query('COMMIT');
            return { moderated: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcı banla (moderatör)
    async function banUser({ moderatorUserId, userId, banType, reason, expiresAt, metadata }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_ban_user($1, $2, $3, $4, $5, $6::jsonb)`,
                [userId, moderatorUserId, banType, reason, expiresAt || null, metadata || {}]
            );
            const { rows } = await client.query(
                `SELECT id, user_id, ban_type, ban_status, reason, banned_at, expires_at
                 FROM nolbir_flutter.user_bans
                 WHERE user_id = $1 AND ban_status = 0
                 ORDER BY banned_at DESC LIMIT 1`,
                [userId]
            );
            await client.query('COMMIT');
            return rows[0] ? {
                ban_id: Number(rows[0].id),
                user_id: Number(rows[0].user_id),
                ban_type: Number(rows[0].ban_type),
                reason: rows[0].reason,
                banned_at: rows[0].banned_at,
                expires_at: rows[0].expires_at,
            } : { banned: false };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Ban kaldır (moderatör)
    async function unbanUser({ moderatorUserId, banId, revocationReason }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_unban_user($1, $2, $3)`,
                [banId, moderatorUserId, revocationReason || null]
            );
            await client.query('COMMIT');
            return { unbanned: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcının aktif banı var mı? (public kontrol)
    async function checkUserBan({ userId }) {
        const { rows } = await pg().query(
            `SELECT ban_id, ban_type, reason, banned_at, expires_at
             FROM nolbir_flutter.fn_get_active_ban($1)`,
            [userId]
        );
        if (!rows[0]) return { banned: false };
        return {
            banned: true,
            ban_id: Number(rows[0].ban_id),
            ban_type: Number(rows[0].ban_type),
            reason: rows[0].reason,
            banned_at: rows[0].banned_at,
            expires_at: rows[0].expires_at,
        };
    }

    // Moderasyon eylem log'u (moderatör)
    async function listModerationActions({ moderatorUserId, limit, cursor }) {
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1) AS is_mod`,
            [moderatorUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const decoded = decodeCursor(cursor);
        const params = [];
        let i = 1;
        let cursorClause = '';
        if (decoded) {
            cursorClause = `WHERE a.created_at < $${i++}`;
            params.push(decoded.createdAt);
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT a.id, a.moderator_user_id, a.action_type, a.target_type, a.target_id,
                    a.report_id, a.reason, a.metadata, a.created_at,
                    u.user_name AS moderator_username, u.full_name AS moderator_full_name
             FROM nolbir_flutter.moderation_actions a
             JOIN nolbir_flutter.users u ON u.id = a.moderator_user_id
             ${cursorClause}
             ORDER BY a.created_at DESC
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }

        return {
            items: page.map((a) => ({
                action_id: Number(a.id),
                moderator: {
                    user_id: Number(a.moderator_user_id),
                    user_name: a.moderator_username,
                    full_name: a.moderator_full_name,
                },
                action_type: Number(a.action_type),
                target_type: a.target_type != null ? Number(a.target_type) : null,
                target_id: a.target_id,
                report_id: a.report_id ? Number(a.report_id) : null,
                reason: a.reason,
                metadata: a.metadata,
                created_at: a.created_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    return {
        reportContent,
        listReports,
        moderateReport,
        banUser,
        unbanUser,
        checkUserBan,
        listModerationActions,
    };
}

module.exports = moderationService;