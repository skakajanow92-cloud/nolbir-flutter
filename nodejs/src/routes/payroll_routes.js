// src/routes/payroll_routes.js
// Bordro ve kâr dağıtımı endpoint'leri
//   - fn_prepare_payroll_run
//   - sp_approve_payroll_run
//   - sp_pay_payroll_run
//   - fn_distribute_institution_profit

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function payrollRoutes(fastify) {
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
    // 1) BORDRO TASLAĞI HAZIRLA
    // ============================================================
    // POST /api/v1/institutions/:id/payroll-runs/prepare
    fastify.post('/api/v1/institutions/:id/payroll-runs/prepare', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['currency', 'period_start', 'period_end'],
                properties: {
                    branch_id: { type: 'string', format: 'uuid' },
                    currency: { type: 'integer', minimum: 0 },
                    period_start: { type: 'string', format: 'date' },
                    period_end: { type: 'string', format: 'date' },
                    salary_tax_type: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const client = await fastify.pg.connect();
            let runId;
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `SELECT nolbir_flutter.fn_prepare_payroll_run(
                        $1::int, $2::uuid, $3::smallint, $4::date, $5::date, $6::int, $7::smallint
                    ) AS run_id`,
                    [
                        institutionId,
                        req.body.branch_id || null,
                        req.body.currency,
                        req.body.period_start,
                        req.body.period_end,
                        req.userId,
                        req.body.salary_tax_type ?? null,
                    ]
                );
                runId = rows[0].run_id;
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            // Bordro detayı + satırları döndür
            const { rows: run } = await fastify.pg.query(
                `SELECT pr.*, b.branch_name
                   FROM nolbir_flutter.payroll_runs pr
                   LEFT JOIN nolbir_flutter.institution_branches b ON b.id = pr.branch_id
                  WHERE pr.id = $1::uuid`,
                [runId]
            );
            const { rows: lines } = await fastify.pg.query(
                `SELECT pl.id, pl.position_id, pl.line_type, pl.amount, pl.tax_rate_rule_id,
                        pl.description, p.user_id, u.full_name, u.email
                   FROM nolbir_flutter.payroll_lines pl
                   JOIN nolbir_flutter.worker_institution_positions p ON p.id = pl.position_id
                   JOIN nolbir_flutter.users u ON u.id = p.user_id
                  WHERE pl.payroll_run_id = $1::uuid
                  ORDER BY pl.position_id, pl.line_type`,
                [runId]
            );

            return sendResponse(reply, {
                statusCode: 201,
                message: 'Bordro taslağı hazırlandı.',
                data: {
                    run_id: run[0].id,
                    institution_id: Number(run[0].institution_id),
                    branch_id: run[0].branch_id,
                    branch_name: run[0].branch_name,
                    currency: Number(run[0].currency),
                    period_start: run[0].period_start,
                    period_end: run[0].period_end,
                    payroll_status: Number(run[0].payroll_status),
                    payroll_status_label: ['DRAFT', 'APPROVED', 'PAID', 'CANCELLED'][Number(run[0].payroll_status)],
                    prepared_by_user_id: Number(run[0].prepared_by_user_id),
                    line_count: lines.length,
                    lines: lines.map(l => ({
                        line_id: l.id,
                        position_id: Number(l.position_id),
                        user_id: Number(l.user_id),
                        full_name: l.full_name,
                        email: l.email,
                        line_type: Number(l.line_type),
                        line_type_label: ['GROSS_SALARY', 'COMMISSION', 'INCOME_TAX', 'SOCIAL_SECURITY', 'OTHER_TAX', 'OTHER_DEDUCTION', 'NET_PAYMENT'][Number(l.line_type)],
                        amount: String(l.amount),
                        tax_rate_rule_id: l.tax_rate_rule_id ? Number(l.tax_rate_rule_id) : null,
                        description: l.description,
                    })),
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
    // 2) BORDRO ONAYLA (iki kişi kuralı)
    // ============================================================
    // POST /api/v1/payroll-runs/:runId/approve
    fastify.post('/api/v1/payroll-runs/:runId/approve', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const runId = req.params.runId;

            // Önce bordroyu oku (yetki için)
            const { rows: preview } = await fastify.pg.query(
                `SELECT id, institution_id, prepared_by_user_id, payroll_status
                   FROM nolbir_flutter.payroll_runs WHERE id = $1::uuid`,
                [runId]
            );
            if (!preview[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Bordro bulunamadı.' });
            }
            await assertPartnerOrModerator(req.userId, Number(preview[0].institution_id));

            // sp_approve_payroll_run zaten hazırlayan = onaylayan kontrolü yapıyor
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_approve_payroll_run($1::uuid, $2::int)`,
                    [runId, req.userId]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            const { rows: run } = await fastify.pg.query(
                `SELECT id, institution_id, payroll_status, approved_by_user_id, approved_at
                   FROM nolbir_flutter.payroll_runs WHERE id = $1::uuid`,
                [runId]
            );

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Bordro onaylandı.',
                data: {
                    run_id: run[0].id,
                    payroll_status: Number(run[0].payroll_status),
                    payroll_status_label: 'APPROVED',
                    approved_by_user_id: Number(run[0].approved_by_user_id),
                    approved_at: run[0].approved_at,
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
    // 3) BORDRO ÖDE
    // ============================================================
    // POST /api/v1/payroll-runs/:runId/pay
    fastify.post('/api/v1/payroll-runs/:runId/pay', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['expense_account_id', 'wallet_account_id'],
                properties: {
                    expense_account_id: { type: 'integer' },
                    wallet_account_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const runId = req.params.runId;

            const { rows: preview } = await fastify.pg.query(
                `SELECT id, institution_id FROM nolbir_flutter.payroll_runs WHERE id = $1::uuid`,
                [runId]
            );
            if (!preview[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Bordro bulunamadı.' });
            }
            await assertPartnerOrModerator(req.userId, Number(preview[0].institution_id));

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_pay_payroll_run($1::uuid, $2::int, $3::int, $4::int)`,
                    [runId, req.userId, req.body.expense_account_id, req.body.wallet_account_id]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            const { rows: run } = await fastify.pg.query(
                `SELECT id, institution_id, payroll_status, paid_at
                   FROM nolbir_flutter.payroll_runs WHERE id = $1::uuid`,
                [runId]
            );

            // Ödenen satırlar
            const { rows: paidLines } = await fastify.pg.query(
                `SELECT pl.id, pl.position_id, pl.line_type, pl.amount, pl.transaction_id,
                        p.user_id, u.full_name
                   FROM nolbir_flutter.payroll_lines pl
                   JOIN nolbir_flutter.worker_institution_positions p ON p.id = pl.position_id
                   JOIN nolbir_flutter.users u ON u.id = p.user_id
                  WHERE pl.payroll_run_id = $1::uuid AND pl.line_type = 6`,
                [runId]
            );

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Bordro ödendi.',
                data: {
                    run_id: run[0].id,
                    payroll_status: Number(run[0].payroll_status),
                    payroll_status_label: 'PAID',
                    paid_at: run[0].paid_at,
                    paid_count: paidLines.length,
                    payments: paidLines.map(l => ({
                        line_id: l.id,
                        position_id: Number(l.position_id),
                        user_id: Number(l.user_id),
                        full_name: l.full_name,
                        amount: String(l.amount),
                        transaction_id: l.transaction_id,
                    })),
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
    // 4) KÂR DAĞITIMI UYGULA
    // ============================================================
    // POST /api/v1/profit-distributions/:distributionId/distribute
    fastify.post('/api/v1/profit-distributions/:distributionId/distribute', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['equity_account_id', 'wallet_account_id'],
                properties: {
                    equity_account_id: { type: 'integer' },
                    wallet_account_id: { type: 'integer' },
                    dividend_tax_type: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const distributionId = req.params.distributionId;

            // Dağıtım kaydını oku (yetki için)
            const { rows: preview } = await fastify.pg.query(
                `SELECT id, institution_id, currency, distribution_status, approval_id
                   FROM nolbir_flutter.profit_distributions WHERE id = $1::uuid`,
                [distributionId]
            );
            if (!preview[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Kâr dağıtım kaydı bulunamadı.' });
            }
            await assertPartnerOrModerator(req.userId, Number(preview[0].institution_id));

            // Dağıtım zaten yapılmış mı?
            if (Number(preview[0].distribution_status) === 2) {
                return sendResponse(reply, {
                    statusCode: 409,
                    message: 'Bu kâr dağıtımı zaten uygulanmış.',
                    error: { code: 'ALREADY_DISTRIBUTED' },
                });
            }

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `SELECT nolbir_flutter.fn_distribute_institution_profit(
                        $1::uuid, $2::int, $3::int, $4::int, $5::smallint
                    ) AS distributed`,
                    [
                        distributionId,
                        req.userId,
                        req.body.equity_account_id,
                        req.body.wallet_account_id,
                        req.body.dividend_tax_type ?? null,
                    ]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            // Dağıtım detayı + satırlar
            const { rows: pd } = await fastify.pg.query(
                `SELECT id, institution_id, period_start, period_end, currency,
                        distributable_amount, distribution_status, journal_entry_id,
                        created_by_user_id, created_at, decided_at, completed_at
                   FROM nolbir_flutter.profit_distributions WHERE id = $1::uuid`,
                [distributionId]
            );
            const { rows: lines } = await fastify.pg.query(
                `SELECT pdl.id, pdl.shareholder_id, pdl.user_id,
                        pdl.share_percentage_snapshot, pdl.gross_amount,
                        pdl.withheld_tax_amount, pdl.net_amount,
                        pdl.transaction_id, u.email, u.full_name
                   FROM nolbir_flutter.profit_distribution_lines pdl
                   JOIN nolbir_flutter.users u ON u.id = pdl.user_id
                  WHERE pdl.distribution_id = $1::uuid
                  ORDER BY pdl.gross_amount DESC`,
                [distributionId]
            );

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Kâr dağıtımı uygulandı.',
                data: {
                    distribution_id: pd[0].id,
                    institution_id: Number(pd[0].institution_id),
                    period_start: pd[0].period_start,
                    period_end: pd[0].period_end,
                    currency: Number(pd[0].currency),
                    distributable_amount: String(pd[0].distributable_amount),
                    distribution_status: Number(pd[0].distribution_status),
                    distribution_status_label: 'DISTRIBUTED',
                    journal_entry_id: pd[0].journal_entry_id,
                    completed_at: pd[0].completed_at,
                    shareholder_count: lines.length,
                    shareholders: lines.map(l => ({
                        line_id: l.id,
                        shareholder_id: Number(l.shareholder_id),
                        user_id: Number(l.user_id),
                        email: l.email,
                        full_name: l.full_name,
                        share_percentage: String(l.share_percentage_snapshot),
                        gross_amount: String(l.gross_amount),
                        withheld_tax_amount: String(l.withheld_tax_amount),
                        net_amount: String(l.net_amount),
                        transaction_id: l.transaction_id,
                    })),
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
    // 5) BORDRO LİSTESİ (okuma)
    // ============================================================
    // GET /api/v1/institutions/:id/payroll-runs
    fastify.get('/api/v1/institutions/:id/payroll-runs', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const lim = Math.min(100, Math.max(1, Number(req.query.limit) || 50));
            const { rows } = await fastify.pg.query(
                `SELECT pr.id, pr.institution_id, pr.branch_id, pr.currency,
                        pr.period_start, pr.period_end, pr.payroll_status,
                        pr.prepared_by_user_id, pr.approved_by_user_id, pr.approved_at,
                        pr.paid_at, pr.created_at,
                        b.branch_name,
                        (SELECT COUNT(*) FROM nolbir_flutter.payroll_lines pl WHERE pl.payroll_run_id = pr.id) AS line_count
                   FROM nolbir_flutter.payroll_runs pr
                   LEFT JOIN nolbir_flutter.institution_branches b ON b.id = pr.branch_id
                  WHERE pr.institution_id = $1::int
                  ORDER BY pr.period_start DESC, pr.created_at DESC
                  LIMIT $2`,
                [institutionId, lim]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    items: rows.map(r => ({
                        run_id: r.id,
                        branch_id: r.branch_id,
                        branch_name: r.branch_name,
                        currency: Number(r.currency),
                        period_start: r.period_start,
                        period_end: r.period_end,
                        payroll_status: Number(r.payroll_status),
                        payroll_status_label: ['DRAFT', 'APPROVED', 'PAID', 'CANCELLED'][Number(r.payroll_status)],
                        prepared_by_user_id: Number(r.prepared_by_user_id),
                        approved_by_user_id: r.approved_by_user_id ? Number(r.approved_by_user_id) : null,
                        approved_at: r.approved_at,
                        paid_at: r.paid_at,
                        line_count: Number(r.line_count),
                        created_at: r.created_at,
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

    // ============================================================
    // 6) KÂR DAĞITIMI LİSTESİ (okuma)
    // ============================================================
    // GET /api/v1/institutions/:id/profit-distributions
    fastify.get('/api/v1/institutions/:id/profit-distributions', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const lim = Math.min(100, Math.max(1, Number(req.query.limit) || 50));
            const { rows } = await fastify.pg.query(
                `SELECT pd.id, pd.institution_id, pd.approval_id, pd.period_start, pd.period_end,
                        pd.currency, pd.distributable_amount, pd.distribution_status,
                        pd.journal_entry_id, pd.created_by_user_id,
                        pd.created_at, pd.decided_at, pd.completed_at,
                        (SELECT COUNT(*) FROM nolbir_flutter.profit_distribution_lines pdl
                          WHERE pdl.distribution_id = pd.id) AS shareholder_count
                   FROM nolbir_flutter.profit_distributions pd
                  WHERE pd.institution_id = $1::int
                  ORDER BY pd.period_end DESC, pd.created_at DESC
                  LIMIT $2`,
                [institutionId, lim]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    items: rows.map(r => ({
                        distribution_id: r.id,
                        approval_id: r.approval_id,
                        period_start: r.period_start,
                        period_end: r.period_end,
                        currency: Number(r.currency),
                        distributable_amount: String(r.distributable_amount),
                        distribution_status: Number(r.distribution_status),
                        distribution_status_label: ['PENDING_APPROVAL', 'APPROVED', 'DISTRIBUTED', 'CANCELLED'][Number(r.distribution_status)],
                        journal_entry_id: r.journal_entry_id,
                        created_by_user_id: Number(r.created_by_user_id),
                        created_at: r.created_at,
                        decided_at: r.decided_at,
                        completed_at: r.completed_at,
                        shareholder_count: Number(r.shareholder_count),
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

module.exports = payrollRoutes;