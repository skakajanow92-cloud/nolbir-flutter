// src/routes/approval_routes.js
const authService = require('../services/auth_service');

async function approvalRoutes(fastify) {
    const auth = authService(fastify);

    // POST /api/v1/approvals/:id/vote — Ortaklık oylaması
    fastify.post('/api/v1/approvals/:id/vote', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['vote'],
                properties: {
                    vote: { type: 'boolean' },
                    comment: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const approvalId = req.params.id;
            const voterId = req.userId;
            const { vote, comment } = req.body;

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // Onay kaydını kilitle
                const { rows: apRows } = await client.query(
                    `SELECT id, approval_type, approval_status, expires_at
                 FROM nolbir_flutter.approvals WHERE id = $1::uuid FOR UPDATE`,
                    [approvalId]
                );
                const ap = apRows[0];
                if (!ap) {
                    await client.query('ROLLBACK');
                    return reply.code(404).send({
                        success: false, statusCode: 404,
                        message: 'Onay kaydı bulunamadı.',
                        error: { code: 'APPROVAL_NOT_FOUND' },
                    });
                }
                if (Number(ap.approval_status) !== 0) {
                    await client.query('ROLLBACK');
                    return reply.code(409).send({
                        success: false, statusCode: 409,
                        message: `Onay zaten sonuçlanmış (durum: ${ap.approval_status}).`,
                        error: { code: 'APPROVAL_ALREADY_DECIDED' },
                    });
                }
                if (ap.expires_at && new Date(ap.expires_at) < new Date()) {
                    await client.query('ROLLBACK');
                    return reply.code(409).send({
                        success: false, statusCode: 409,
                        message: 'Onay süresi dolmuş.',
                        error: { code: 'APPROVAL_EXPIRED' },
                    });
                }

                // Seçmen mi?
                const { rows: eligible } = await client.query(
                    `SELECT voter_type, vote_weight FROM nolbir_flutter.approval_eligible_voters
                 WHERE approval_id = $1::uuid AND voter_id = $2::int`,
                    [approvalId, voterId]
                );
                if (!eligible[0]) {
                    await client.query('ROLLBACK');
                    return reply.code(403).send({
                        success: false, statusCode: 403,
                        message: 'Bu onay için oy hakkınız yok.',
                        error: { code: 'NOT_ELIGIBLE_VOTER' },
                    });
                }

                // Zaten oy vermiş mi?
                const { rows: existingVote } = await client.query(
                    `SELECT id FROM nolbir_flutter.approval_votes
                 WHERE approval_id = $1::uuid AND voter_id = $2::int LIMIT 1`,
                    [approvalId, voterId]
                );
                if (existingVote[0]) {
                    await client.query('ROLLBACK');
                    return reply.code(409).send({
                        success: false, statusCode: 409,
                        message: 'Bu onay için zaten oy verdiniz.',
                        error: { code: 'ALREADY_VOTED' },
                    });
                }

                // Oy kaydı — trigger fn_prepare_approval_vote + fn_process_approval_vote çağırır
                const { rows: voteRow } = await client.query(
                    `INSERT INTO nolbir_flutter.approval_votes
                    (approval_id, voter_id, voter_type, vote, comment)
                 VALUES ($1::uuid, $2::int, $3::smallint, $4::boolean, $5::text)
                 RETURNING id, voted_at`,
                    [approvalId, voterId, eligible[0].voter_type, vote, comment || null]
                );

                // Güncel durum
                const { rows: apAfter } = await client.query(
                    `SELECT approval_status, approve_weight, reject_weight, total_weight, decided_at
                 FROM nolbir_flutter.approvals WHERE id = $1::uuid`,
                    [approvalId]
                );

                await client.query('COMMIT');

                return reply.send({
                    success: true, statusCode: 200, data: {
                        vote_id: voteRow[0].id,
                        voted_at: voteRow[0].voted_at,
                        approval_status: Number(apAfter[0].approval_status),
                        approve_weight: Number(apAfter[0].approve_weight),
                        reject_weight: Number(apAfter[0].reject_weight),
                        total_weight: Number(apAfter[0].total_weight),
                        decided_at: apAfter[0].decided_at,
                    },
                    message: Number(apAfter[0].approval_status) === 0
                        ? 'Oyunuz kaydedildi; onay beklemede.'
                        : Number(apAfter[0].approval_status) === 1
                            ? 'Oyunuz kaydedildi; onay onaylandı.'
                            : 'Oyunuz kaydedildi; onay reddedildi.',
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                fastify.log.error({
                    err: err.message,
                    stack: err.stack,
                    code: err.code,
                    detail: err.detail,
                    hint: err.hint,
                    where: err.where,
                    routine: err.routine,
                }, '🔴 /approvals/:id/vote');
                return reply.code(err.statusCode || 500).send({
                    success: false, statusCode: err.statusCode || 500,
                    message: err.message,
                    error: err.code ? { code: err.code, detail: err.detail, hint: err.hint, where: err.where } : undefined,
                });
                //throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : { code: 'VOTE_FAILED' },
            });
        }
    });

    // GET /api/v1/approvals/:id — Onay detayı + oylar
    fastify.get('/api/v1/approvals/:id', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const approvalId = req.params.id;

            const { rows: apRows } = await fastify.pg.query(
                `SELECT a.*,
                    (SELECT count(*) FROM nolbir_flutter.approval_votes WHERE approval_id = a.id) AS vote_count,
                    (SELECT count(*) FROM nolbir_flutter.approval_eligible_voters WHERE approval_id = a.id) AS voter_count
             FROM nolbir_flutter.approvals a WHERE a.id = $1::uuid`,
                [approvalId]
            );
            const ap = apRows[0];
            if (!ap) return reply.code(404).send({ success: false, statusCode: 404, message: 'Onay bulunamadı.' });

            // Seçmen mi? (detay görme yetkisi)
            const { rows: eligible } = await fastify.pg.query(
                `SELECT voter_type, vote_weight FROM nolbir_flutter.approval_eligible_voters
             WHERE approval_id = $1::uuid AND voter_id = $2::int`,
                [approvalId, req.userId]
            );
            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`, [req.userId]
            );

            if (!eligible[0] && !mod[0].is_mod) {
                return reply.code(403).send({
                    success: false, statusCode: 403,
                    message: 'Bu onay detayını görme yetkiniz yok.'
                });
            }

            const { rows: votes } = await fastify.pg.query(
                `SELECT v.id, v.voter_id, v.voter_type, v.vote, v.comment, v.voted_at,
                    u.email, u.full_name
             FROM nolbir_flutter.approval_votes v
             JOIN nolbir_flutter.users u ON u.id = v.voter_id
             WHERE v.approval_id = $1::uuid
             ORDER BY v.voted_at`,
                [approvalId]
            );

            const { rows: voters } = await fastify.pg.query(
                `SELECT voter_id, voter_type, vote_weight
             FROM nolbir_flutter.approval_eligible_voters WHERE approval_id = $1::uuid`,
                [approvalId]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    approval: {
                        id: ap.id,
                        approval_type: Number(ap.approval_type),
                        approval_status: Number(ap.approval_status),
                        approval_threshold: Number(ap.approval_threshold),
                        total_weight: Number(ap.total_weight),
                        approve_weight: Number(ap.approve_weight),
                        reject_weight: Number(ap.reject_weight),
                        request_data: ap.request_data,
                        created_at: ap.created_at,
                        expires_at: ap.expires_at,
                        decided_at: ap.decided_at,
                        vote_count: Number(ap.vote_count),
                        voter_count: Number(ap.voter_count),
                    },
                    my_vote: eligible[0] ? {
                        voter_type: Number(eligible[0].voter_type),
                        vote_weight: Number(eligible[0].vote_weight),
                    } : null,
                    votes: votes.map(v => ({
                        id: v.id,
                        voter: { user_id: v.voter_id, email: v.email, full_name: v.full_name },
                        voter_type: Number(v.voter_type),
                        vote: v.vote,
                        comment: v.comment,
                        voted_at: v.voted_at,
                    })),
                    voters: voters.map(v => ({
                        voter_id: v.voter_id,
                        voter_type: Number(v.voter_type),
                        vote_weight: Number(v.vote_weight),
                    })),
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500,
                message: err.message
            });
        }
    });
}

module.exports = approvalRoutes;