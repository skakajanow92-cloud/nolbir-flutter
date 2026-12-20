// src/routes/dashboard_routes.js
// Kurum dashboard'u için özet metrikler + raporlama
// MongoDB (read model) + Postgres (canlı sayaç) + InfluxDB (zaman serisi) karışık kullanır

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function dashboardRoutes(fastify) {
    const auth = authService(fastify);

    async function assertPartnerOrModerator(userId, institutionId) {
        const { rows } = await fastify.pg.query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }
    }

    // ============================================================
    // 1) KURUM ÖZET PANOSU
    // ============================================================
    // GET /api/v1/institutions/:id/dashboard
    // Postgres: canlı sayaçlar (shareholder, worker, branch, listing, order, wallet)
    // Mongo: read model özeti (reputation, privileges)
    // Influx: son 7 gün trend
    fastify.get('/api/v1/institutions/:id/dashboard', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            // Postgres: canlı sayaçlar (tek sorgu)
            const { rows: counts } = await fastify.pg.query(
                `SELECT
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_shareholders WHERE institution_id = $1 AND is_active) AS shareholder_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.worker_institution_positions WHERE institution_id = $1 AND is_active) AS worker_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_branches WHERE institution_id = $1 AND is_active) AS branch_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_departments WHERE institution_id = $1 AND is_active) AS department_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.listings WHERE institution_id = $1 AND is_active) AS listing_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.marketplace_orders WHERE seller_institution_id = $1) AS order_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.wallets WHERE institution_id = $1 AND wallet_status <> 2) AS wallet_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_licenses WHERE institution_id = $1 AND license_status = 0) AS active_license_count,
                    (SELECT COALESCE(SUM(balance), 0) FROM nolbir_flutter.wallets WHERE institution_id = $1 AND wallet_status <> 2 AND currency = 4) AS tmt_balance,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_business_permits WHERE institution_id = $1 AND verification_status = 1) AS verified_permit_count
                 FROM (SELECT 1) AS _`,
                [institutionId]
            );
            const c = counts[0];

            // Mongo: read model (reputation + privilege)
            let reputation = null;
            let privileges = null;
            if (fastify.docs) {
                try {
                    reputation = await fastify.docs.read.findOne('institution_domain_reputations', { institutionId, categoryCode: 0 });
                } catch (e) { /* sessizce geç */ }
            }

            // Influx: son 7 gün trend (opsiyonel — hata olursa null)
            let trend = null;
            if (fastify.tsdb) {
                try {
                    // Son 7 gün defter hacmi
                    const ledger = await fastify.tsdb.read.ledgerVolume(institutionId, { start: '-7d', every: '1d' });
                    trend = { ledger_volume_7d: ledger };
                } catch (e) { /* sessizce geç */ }
            }

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    counts: {
                        shareholders: Number(c.shareholder_count),
                        workers: Number(c.worker_count),
                        branches: Number(c.branch_count),
                        departments: Number(c.department_count),
                        listings: Number(c.listing_count),
                        orders: Number(c.order_count),
                        wallets: Number(c.wallet_count),
                        active_licenses: Number(c.active_license_count),
                        verified_permits: Number(c.verified_permit_count),
                    },
                    tmt_balance: String(c.tmt_balance || '0'),
                    reputation: reputation ? {
                        category_code: reputation.categoryCode,
                        total_rating_count: reputation.totalRatingCount,
                        average_score: reputation.averageScore,
                        compliance_score: reputation.complianceScore,
                    } : null,
                    trend,
                    generated_at: new Date().toISOString(),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 2) ÇALIŞAN ÖZET PANOSU
    // ============================================================
    // GET /api/v1/institutions/:id/dashboard/workers
    fastify.get('/api/v1/institutions/:id/dashboard/workers', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const { rows } = await fastify.pg.query(
                `SELECT
                    position_type,
                    work_mode,
                    COUNT(*) AS worker_count,
                    COUNT(*) FILTER (WHERE is_active = true) AS active_count
                 FROM nolbir_flutter.worker_institution_positions
                 WHERE institution_id = $1::int
                 GROUP BY position_type, work_mode
                 ORDER BY position_type, work_mode`,
                [institutionId]
            );

            // Şube bazlı çalışan sayısı
            const { rows: byBranch } = await fastify.pg.query(
                `SELECT
                    b.id AS branch_id, b.branch_name, b.branch_type,
                    COUNT(p.id) AS worker_count,
                    COUNT(p.id) FILTER (WHERE p.is_active = true) AS active_count
                 FROM nolbir_flutter.institution_branches b
                 LEFT JOIN nolbir_flutter.worker_institution_positions p
                    ON p.branch_id = b.id AND p.institution_id = b.institution_id
                 WHERE b.institution_id = $1::int AND b.is_active = true
                 GROUP BY b.id, b.branch_name, b.branch_type
                 ORDER BY worker_count DESC`,
                [institutionId]
            );

            // Departman bazlı çalışan sayısı
            const { rows: byDept } = await fastify.pg.query(
                `SELECT
                    d.id AS department_id, d.department_name, d.department_type,
                    COUNT(p.id) AS worker_count,
                    COUNT(p.id) FILTER (WHERE p.is_active = true) AS active_count
                 FROM nolbir_flutter.institution_departments d
                 LEFT JOIN nolbir_flutter.worker_institution_positions p
                    ON p.department_id = d.id AND p.institution_id = d.institution_id
                 WHERE d.institution_id = $1::int AND d.is_active = true
                 GROUP BY d.id, d.department_name, d.department_type
                 ORDER BY worker_count DESC`,
                [institutionId]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    by_position_type_and_mode: rows.map(r => ({
                        position_type: Number(r.position_type),
                        work_mode: Number(r.work_mode),
                        worker_count: Number(r.worker_count),
                        active_count: Number(r.active_count),
                    })),
                    by_branch: byBranch.map(r => ({
                        branch_id: r.branch_id,
                        branch_name: r.branch_name,
                        branch_type: Number(r.branch_type),
                        worker_count: Number(r.worker_count),
                        active_count: Number(r.active_count),
                    })),
                    by_department: byDept.map(r => ({
                        department_id: r.department_id,
                        department_name: r.department_name,
                        department_type: Number(r.department_type),
                        worker_count: Number(r.worker_count),
                        active_count: Number(r.active_count),
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 3) SİPARİŞ ÖZET PANOSU
    // ============================================================
    fastify.get('/api/v1/institutions/:id/dashboard/orders', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const days = Math.min(90, Math.max(1, Number(req.query.days) || 30));

            const { rows } = await fastify.pg.query(
                `SELECT
                    order_status,
                    COUNT(*) AS order_count,
                    COALESCE(SUM(total_amount), 0) AS total_amount
                 FROM nolbir_flutter.marketplace_orders
                 WHERE seller_institution_id = $1::int
                   AND created_at >= CURRENT_TIMESTAMP - make_interval(days => $2::int)
                 GROUP BY order_status
                 ORDER BY order_status`,
                [institutionId, days]
            );

            const { rows: byDay } = await fastify.pg.query(
                `SELECT
                    DATE(created_at) AS day,
                    COUNT(*) AS order_count,
                    COALESCE(SUM(total_amount), 0) AS total_amount
                 FROM nolbir_flutter.marketplace_orders
                 WHERE seller_institution_id = $1::int
                   AND created_at >= CURRENT_TIMESTAMP - make_interval(days => $2::int)
                 GROUP BY DATE(created_at)
                 ORDER BY day`,
                [institutionId, days]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    period_days: days,
                    by_status: rows.map(r => ({
                        order_status: Number(r.order_status),
                        order_count: Number(r.order_count),
                        total_amount: String(r.total_amount),
                    })),
                    by_day: byDay.map(r => ({
                        day: r.day,
                        order_count: Number(r.order_count),
                        total_amount: String(r.total_amount),
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 4) STOK ÖZET PANOSU
    // ============================================================
    fastify.get('/api/v1/institutions/:id/dashboard/stock', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            // Düşük stoklu ürünler (stock_quantity <= min_stock_alert)
            const { rows: lowStock } = await fastify.pg.query(
                `SELECT
                    lbs.listing_id, l.listing_title,
                    lbs.branch_id, b.branch_name,
                    lbs.stock_quantity, lbs.reserved_quantity,
                    (lbs.stock_quantity - lbs.reserved_quantity) AS available
                 FROM nolbir_flutter.listing_branch_stock lbs
                 JOIN nolbir_flutter.listings l ON l.id = lbs.listing_id
                 JOIN nolbir_flutter.institution_branches b ON b.id = lbs.branch_id
                 WHERE lbs.institution_id = $1::int
                   AND lbs.stock_quantity <= 5
                 ORDER BY available ASC
                 LIMIT 50`,
                [institutionId]
            );

            // Hammadde düşük stok
            const { rows: lowRaw } = await fastify.pg.query(
                `SELECT
                    rm.id AS raw_material_id, rm.material_name,
                    rm.min_stock_alert_qty,
                    rmbs.branch_id, b.branch_name,
                    rmbs.stock_quantity
                 FROM nolbir_flutter.raw_material_branch_stock rmbs
                 JOIN nolbir_flutter.raw_materials rm ON rm.id = rmbs.raw_material_id
                 JOIN nolbir_flutter.institution_branches b ON b.id = rmbs.branch_id
                 WHERE rmbs.institution_id = $1::int
                   AND rmbs.stock_quantity <= rm.min_stock_alert_qty
                 ORDER BY rmbs.stock_quantity ASC
                 LIMIT 50`,
                [institutionId]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    low_stock_listings: lowStock.map(r => ({
                        listing_id: r.listing_id,
                        listing_title: r.listing_title,
                        branch_id: r.branch_id,
                        branch_name: r.branch_name,
                        stock_quantity: Number(r.stock_quantity),
                        reserved_quantity: Number(r.reserved_quantity),
                        available: Number(r.available),
                    })),
                    low_stock_raw_materials: lowRaw.map(r => ({
                        raw_material_id: r.raw_material_id,
                        material_name: r.material_name,
                        min_stock_alert_qty: String(r.min_stock_alert_qty),
                        branch_id: r.branch_id,
                        branch_name: r.branch_name,
                        stock_quantity: String(r.stock_quantity),
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 5) FİNANS ÖZET PANOSU
    // ============================================================
    fastify.get('/api/v1/institutions/:id/dashboard/finance', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            // Cüzdan bakiyeleri
            const { rows: wallets } = await fastify.pg.query(
                `SELECT currency, wallet_type, wallet_status, balance
                 FROM nolbir_flutter.wallets
                 WHERE institution_id = $1::int AND wallet_status <> 2`,
                [institutionId]
            );

            // Son 30 gün işlem hacmi
            const { rows: txVolume } = await fastify.pg.query(
                `SELECT
                    tx_type, transaction_status,
                    COUNT(*) AS tx_count,
                    COALESCE(SUM(amount), 0) AS total_amount
                 FROM nolbir_flutter.transactions
                 WHERE (sender_wallet_id IN (SELECT id FROM nolbir_flutter.wallets WHERE institution_id = $1)
                    OR receiver_wallet_id IN (SELECT id FROM nolbir_flutter.wallets WHERE institution_id = $1))
                   AND created_at >= CURRENT_TIMESTAMP - INTERVAL '30 days'
                 GROUP BY tx_type, transaction_status
                 ORDER BY total_amount DESC
                 LIMIT 20`,
                [institutionId]
            );

            // Vergi hesapları
            const { rows: taxAccounts } = await fastify.pg.query(
                `SELECT id, currency, accrued_balance, total_accrued_lifetime, total_remitted_lifetime
                 FROM nolbir_flutter.institution_government_tax_accounts
                 WHERE institution_id = $1::int AND is_active = true`,
                [institutionId]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    wallets: wallets.map(w => ({
                        currency: Number(w.currency),
                        wallet_type: Number(w.wallet_type),
                        wallet_status: Number(w.wallet_status),
                        balance: String(w.balance),
                    })),
                    last_30d_volume: txVolume.map(t => ({
                        tx_type: Number(t.tx_type),
                        transaction_status: Number(t.transaction_status),
                        tx_count: Number(t.tx_count),
                        total_amount: String(t.total_amount),
                    })),
                    tax_accounts: taxAccounts.map(a => ({
                        id: a.id,
                        currency: Number(a.currency),
                        accrued_balance: String(a.accrued_balance),
                        total_accrued_lifetime: String(a.total_accrued_lifetime),
                        total_remitted_lifetime: String(a.total_remitted_lifetime),
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 6) ŞUBE BAZLI ÖZET
    // ============================================================
    fastify.get('/api/v1/institutions/:id/dashboard/branches', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertPartnerOrModerator(req.userId, institutionId);

            const { rows } = await fastify.pg.query(
                `SELECT
                    b.id AS branch_id, b.branch_code, b.branch_name, b.branch_type,
                    b.is_active, b.verified_at,
                    (SELECT COUNT(*) FROM nolbir_flutter.worker_institution_positions p
                      WHERE p.branch_id = b.id AND p.is_active) AS worker_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.listing_branch_stock lbs
                      WHERE lbs.branch_id = b.id AND lbs.stock_quantity > 0) AS stock_item_count,
                    (SELECT COALESCE(SUM(lbs.stock_quantity), 0) FROM nolbir_flutter.listing_branch_stock lbs
                      WHERE lbs.branch_id = b.id) AS total_stock_quantity,
                    (SELECT COUNT(*) FROM nolbir_flutter.pos_sessions ps
                      WHERE ps.branch_id = b.id AND ps.pos_session_status = 0) AS open_pos_sessions,
                    (SELECT COUNT(*) FROM nolbir_flutter.marketplace_orders mo
                      WHERE mo.branch_id = b.id AND mo.created_at >= CURRENT_TIMESTAMP - INTERVAL '30 days') AS orders_30d
                 FROM nolbir_flutter.institution_branches b
                 WHERE b.institution_id = $1::int
                 ORDER BY b.is_headquarters DESC, b.branch_type, b.branch_name`,
                [institutionId]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    branches: rows.map(r => ({
                        branch_id: r.branch_id,
                        branch_code: r.branch_code,
                        branch_name: r.branch_name,
                        branch_type: Number(r.branch_type),
                        is_active: r.is_active,
                        verified_at: r.verified_at,
                        worker_count: Number(r.worker_count),
                        stock_item_count: Number(r.stock_item_count),
                        total_stock_quantity: Number(r.total_stock_quantity),
                        open_pos_sessions: Number(r.open_pos_sessions),
                        orders_30d: Number(r.orders_30d),
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // 7) GENEL PLATFORM PANOSU (moderatör)
    // ============================================================
    fastify.get('/api/v1/dashboard/platform', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            // Moderatör kontrolü
            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId]
            );
            if (!mod[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Moderatör değilsiniz.' });
            }

            const { rows } = await fastify.pg.query(
                `SELECT
                    (SELECT COUNT(*) FROM nolbir_flutter.institutions WHERE is_active = true AND compliance_status = 0) AS active_institutions,
                    (SELECT COUNT(*) FROM nolbir_flutter.institutions WHERE compliance_status = 1) AS suspended_institutions,
                    (SELECT COUNT(*) FROM nolbir_flutter.users WHERE is_active = true) AS active_users,
                    (SELECT COUNT(*) FROM nolbir_flutter.users WHERE is_active = false) AS inactive_users,
                    (SELECT COUNT(*) FROM nolbir_flutter.marketplace_orders WHERE created_at >= CURRENT_TIMESTAMP - INTERVAL '30 days') AS orders_30d,
                    (SELECT COUNT(*) FROM nolbir_flutter.transactions WHERE created_at >= CURRENT_TIMESTAMP - INTERVAL '30 days') AS transactions_30d,
                    (SELECT COUNT(*) FROM nolbir_flutter.approvals WHERE approval_status = 0) AS pending_approvals,
                    (SELECT COUNT(*) FROM nolbir_flutter.content_reports WHERE report_status = 0) AS pending_reports,
                    (SELECT COUNT(*) FROM nolbir_flutter.user_bans WHERE ban_status = 0) AS active_bans,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_formation_applications WHERE institution_formation_application_status = 0) AS pending_formations,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_branch_applications WHERE institution_branch_application_status = 0) AS pending_branches
                 FROM (SELECT 1) AS _`
            );
            const c = rows[0];

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    active_institutions: Number(c.active_institutions),
                    suspended_institutions: Number(c.suspended_institutions),
                    active_users: Number(c.active_users),
                    inactive_users: Number(c.inactive_users),
                    orders_30d: Number(c.orders_30d),
                    transactions_30d: Number(c.transactions_30d),
                    pending_approvals: Number(c.pending_approvals),
                    pending_reports: Number(c.pending_reports),
                    active_bans: Number(c.active_bans),
                    pending_formations: Number(c.pending_formations),
                    pending_branches: Number(c.pending_branches),
                    generated_at: new Date().toISOString(),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = dashboardRoutes;