// src/routes/institution_routes.js
const institutionService = require('../services/institution_service');
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function parseMultipart(req) {
    const files = {}; const fields = {};
    if (!req.isMultipart || !req.isMultipart()) {
        throw Object.assign(new Error('multipart/form-data gerekli.'), { statusCode: 415 });
    }
    for await (const part of req.parts()) {
        if (part.type === 'file') {
            const buffer = await part.toBuffer();
            files[part.fieldname] = {
                buffer, mimetype: part.mimetype, fileName: part.filename, size: buffer.length,
            };
        } else {
            fields[part.fieldname] = String(part.value);
        }
    }
    return { files, fields };
}

async function institutionRoutes(fastify) {
    const svc = institutionService(fastify);
    const auth = authService(fastify);

    // ============================================================
    // KURUM OLUŞTURMA BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/applications — yeni başvuru (multipart)
    fastify.post('/api/v1/institutions/applications', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const incContract = files.incorporation_contract;
            const tradeRegistry = files.trade_registry_gazette;
            if (!incContract) {
                return sendResponse(reply, { statusCode: 400, message: 'incorporation_contract alanı zorunlu.' });
            }
            if (!tradeRegistry) {
                return sendResponse(reply, { statusCode: 400, message: 'trade_registry_gazette alanı zorunlu.' });
            }

            // ★ JSON alanları parse et
            const parseJson = (val, def, name) => {
                if (val === undefined || val === null || val === '') return def;
                try { return JSON.parse(val); }
                catch (e) {
                    throw Object.assign(
                        new Error(`${name} geçersiz JSON: ${e.message}`),
                        { statusCode: 400, code: 'INVALID_JSON' });
                }
            };

            const licenses = parseJson(fields.licenses, [], 'licenses');
            if (!Array.isArray(licenses)) {
                return sendResponse(reply, { statusCode: 400, message: 'licenses bir array olmalı.' });
            }
            const partners = parseJson(fields.partners, [], 'partners');
            if (!Array.isArray(partners)) {
                return sendResponse(reply, { statusCode: 400, message: 'partners bir array olmalı.' });
            }
            const bankAccounts = parseJson(fields.bank_accounts, [], 'bank_accounts');
            const fixedAssets = parseJson(fields.fixed_assets, [], 'fixed_assets');

            const walletCurrencies = parseJson(fields.wallet_currencies, [], 'wallet_currencies');
            if (!Array.isArray(walletCurrencies)) {
                return sendResponse(reply, { statusCode: 400, message: 'wallet_currencies bir array olmalı.' });
            }
            const partnerBanks = parseJson(fields.partner_banks, [], 'partner_banks');
            if (!Array.isArray(partnerBanks)) {
                return sendResponse(reply, { statusCode: 400, message: 'partner_banks bir array olmalı.' });
            }

            // ★ board_approval_threshold güvenli parse
            let threshold = 0.5;
            if (fields.board_approval_threshold !== undefined && fields.board_approval_threshold !== '') {
                threshold = Number(fields.board_approval_threshold);
                if (!Number.isFinite(threshold) || threshold <= 0 || threshold > 1) {
                    return sendResponse(reply, {
                        statusCode: 400,
                        message: `board_approval_threshold 0 < x ≤ 1 olmalı (gelen: ${fields.board_approval_threshold})`,
                        error: { code: 'INVALID_THRESHOLD' },
                    });
                }
            }

            // Medya yükle
            const incMedia = await fastify.files.asset.create({
                ownerUserId: req.userId, category: 1,
                mimeTypeCode: 4, fileName: incContract.fileName, body: incContract.buffer,
                contentType: incContract.mimetype, visibility: 0,
            });
            const trMedia = await fastify.files.asset.create({
                ownerUserId: req.userId, category: 1,
                mimeTypeCode: 4, fileName: tradeRegistry.fileName, body: tradeRegistry.buffer,
                contentType: tradeRegistry.mimetype, visibility: 0,
            });

            const out = await svc.submitFormationApplication({
                applicantUserId: req.userId,
                institutionName: fields.institution_name,
                taxNumber: fields.tax_number,
                taxOffice: fields.tax_office,
                countryCode: Number(fields.country_code),
                registrationNumber: fields.registration_number,
                legalForm: fields.legal_form ? Number(fields.legal_form) : 0,
                boardApprovalThreshold: threshold,
                officeAddress: fields.office_address,
                officeLat: fields.office_latitude ? Number(fields.office_latitude) : null,
                officeLng: fields.office_longitude ? Number(fields.office_longitude) : null,
                incorporationContractMediaId: incMedia.assetId,
                tradeRegistryGazetteMediaId: trMedia.assetId,
                currencyCode: fields.currency_code ? Number(fields.currency_code) : null,
                licenses,
                partners,
                bankAccounts,
                fixedAssets,
                walletCurrencies,
                partnerBanks,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Başvuru alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/applications/mine — kendi başvurularım
    fastify.get('/api/v1/institutions/applications/mine', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listMyFormationApplications({
                applicantUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/applications/pending — platform review
    fastify.get('/api/v1/institutions/applications/pending', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listPendingFormationApplications({
                reviewerUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // KURUM PROFİLİ / ARAMA
    // ============================================================
    
    // GET /api/v1/institutions/search — MongoDB'den oku (text index)
    fastify.get('/api/v1/institutions/search', async (req, reply) => {
        try {
            const term = String(req.query.q || '').trim();
            if (term.length < 2) {
                return sendResponse(reply, { statusCode: 400, message: 'Arama en az 2 karakter olmalı.' });
            }
            const filter = {
                isActive: true,
                complianceStatus: 0,
                $text: { $search: term },
            };
            if (req.query.country_code != null) filter.countryCode = Number(req.query.country_code);

            const docs = await fastify.docs.read.find('institutions', filter, {
                limit: Math.min(50, Number(req.query.limit) || 20),
                sort: { reputationScore: -1 },
            });

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    items: docs.map(d => ({
                        institution_id: d.id,
                        institution_name: d.institutionName,
                        country_code: d.countryCode,
                        legal_form: d.legalForm,
                        reputation_score: d.reputationScore,
                        is_verified: d.isVerified,
                    })),
                    count: docs.length,
                    has_more: false,
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/:id — MongoDB'den oku
    fastify.get('/api/v1/institutions/:id', async (req, reply) => {
        try {
            const doc = await fastify.docs.read.getByKey('institutions', Number(req.params.id));
            if (!doc) return sendResponse(reply, { statusCode: 404, message: 'Kurum bulunamadı.' });

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: doc.id,
                    institution_name: doc.institutionName,
                    tax_number: doc.taxNumber,
                    tax_office: doc.taxOffice,
                    legal_form: doc.legalForm,
                    country_code: doc.countryCode,
                    registration_number: doc.registrationNumber,
                    board_approval_threshold: doc.boardApprovalThreshold,
                    currency: doc.currency,
                    reputation_score: doc.reputationScore,
                    is_verified: doc.isVerified,
                    is_active: doc.isActive,
                    compliance_status: doc.complianceStatus,
                    created_at: doc.createdAt,
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // ORTAKLIK BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/:id/partner-applications
    fastify.post('/api/v1/institutions/:id/partner-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['application_kind', 'currency_code', 'company_value', 'contributions'],
                properties: {
                    application_kind: { type: 'integer', enum: [0, 1] },
                    position_type: { type: 'integer', enum: [2, 3] },
                    currency_code: { type: 'integer', minimum: 0 },
                    company_value: { type: 'number', minimum: 0 },
                    contributions: { type: 'array', items: { type: 'object' } },
                    motivation: { type: 'string', maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitPartnerApplication({
                applicantUserId: req.userId,
                institutionId: Number(req.params.id),
                applicationKind: req.body.application_kind,
                positionType: req.body.position_type,
                currencyCode: req.body.currency_code,
                companyValue: req.body.company_value,
                contributions: req.body.contributions,
                motivation: req.body.motivation,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Ortaklık başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // İŞE ALIM BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/:id/employment-applications
    fastify.post('/api/v1/institutions/:id/employment-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['position_type'],
                properties: {
                    position_type: { type: 'integer', enum: [0, 1] },
                    proposed_monthly_salary: { type: 'number', minimum: 0 },
                    proposed_commission_rate: { type: 'number', minimum: 0, maximum: 1 },
                    currency_code: { type: 'integer' },
                    cover_note: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitEmploymentApplication({
                applicantUserId: req.userId,
                institutionId: Number(req.params.id),
                positionType: req.body.position_type,
                proposedMonthlySalary: req.body.proposed_monthly_salary,
                proposedCommissionRate: req.body.proposed_commission_rate,
                currencyCode: req.body.currency_code,
                coverNote: req.body.cover_note,
            });
            return sendResponse(reply, { statusCode: 201, message: 'İş başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/employment-applications/:id/decide
    fastify.post('/api/v1/institutions/employment-applications/:id/decide', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['approve'],
                properties: {
                    approve: { type: 'boolean' },
                    review_note: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.decideEmploymentApplication({
                reviewerUserId: req.userId,
                applicationId: req.params.id,
                approve: req.body.approve,
                reviewNote: req.body.review_note,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Karar uygulandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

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

    fastify.get('/api/v1/institutions/:id/partner-applications', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);

            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod) {
                return reply.code(403).send({ success: false, message: 'Yetkiniz yok.' });
            }

            const { rows } = await fastify.pg.query(
                `SELECT a.id AS approval_id,
                    a.approval_status, a.approval_threshold,
                    a.approve_weight, a.reject_weight, a.total_weight,
                    a.request_data, a.created_at, a.expires_at, a.decided_at,
                    d.offered_total_value, d.company_value_snapshot,
                    d.projected_equity_percentage,
                    d.application_kind, d.position_type, d.is_open,
                    d.motivation_text, d.resulting_shareholder_id,
                    (SELECT count(*) FROM nolbir_flutter.approval_votes v WHERE v.approval_id = a.id) AS vote_count,
                    (SELECT count(*) FROM nolbir_flutter.approval_eligible_voters ev WHERE ev.approval_id = a.id) AS voter_count
             FROM nolbir_flutter.approvals a
             LEFT JOIN nolbir_flutter.institution_partner_application_details d ON d.approval_id = a.id
             WHERE a.approval_type IN (4, 5)
               AND (a.request_data->>'institution_id')::int = $1::int
             ORDER BY a.created_at DESC`,
                [institutionId]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        approval_id: r.approval_id,
                        approval_status: Number(r.approval_status),
                        approval_threshold: Number(r.approval_threshold),
                        approve_weight: Number(r.approve_weight),
                        reject_weight: Number(r.reject_weight),
                        total_weight: Number(r.total_weight),
                        request_data: r.request_data,
                        created_at: r.created_at,
                        expires_at: r.expires_at,
                        decided_at: r.decided_at,
                        detail: r.offered_total_value != null ? {
                            offered_total_value: Number(r.offered_total_value),
                            company_value_snapshot: Number(r.company_value_snapshot),
                            projected_equity_percentage: Number(r.projected_equity_percentage),
                            application_kind: Number(r.application_kind),
                            position_type: r.position_type != null ? Number(r.position_type) : null,
                            is_open: r.is_open,
                            motivation_text: r.motivation_text,
                            resulting_shareholder_id: r.resulting_shareholder_id != null ? Number(r.resulting_shareholder_id) : null,
                        } : null,
                        vote_count: Number(r.vote_count),
                        voter_count: Number(r.voter_count),
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500, message: err.message
            });
        }
    });

    fastify.get('/api/v1/institutions/:id/employment-applications', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);

            const { rows: authRows } = await fastify.pg.query(
                `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod,
                nolbir_flutter.fn_user_has_permission($1::int, $2::int, 304::smallint) AS can_review`,
                [req.userId, institutionId]
            );
            if (!authRows[0].is_partner && !authRows[0].is_mod && !authRows[0].can_review) {
                return reply.code(403).send({ success: false, message: 'Yetkiniz yok.' });
            }

            const { rows } = await fastify.pg.query(
                `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                    a.proposed_monthly_salary, a.proposed_commission_rate, a.currency,
                    a.cover_note, a.institution_employment_application_status,
                    a.reviewed_by_user_id, a.review_note, a.resulting_position_id,
                    a.decided_at, a.created_at,
                    u.email AS applicant_email, u.full_name AS applicant_full_name,
                    u.user_name AS applicant_user_name
             FROM nolbir_flutter.institution_employment_applications a
             JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
             WHERE a.institution_id = $1::int
             ORDER BY a.created_at DESC`,
                [institutionId]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        id: r.id,
                        institution_id: Number(r.institution_id),
                        applicant: {
                            user_id: Number(r.applicant_user_id),
                            email: r.applicant_email,
                            full_name: r.applicant_full_name,
                            user_name: r.applicant_user_name,
                        },
                        position_type: Number(r.position_type),
                        proposed_monthly_salary: Number(r.proposed_monthly_salary),
                        proposed_commission_rate: Number(r.proposed_commission_rate),
                        currency: Number(r.currency),
                        cover_note: r.cover_note,
                        status: Number(r.institution_employment_application_status),
                        status_label: ['PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'][Number(r.institution_employment_application_status)],
                        reviewed_by_user_id: r.reviewed_by_user_id != null ? Number(r.reviewed_by_user_id) : null,
                        review_note: r.review_note,
                        resulting_position_id: r.resulting_position_id != null ? Number(r.resulting_position_id) : null,
                        decided_at: r.decided_at,
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500, message: err.message
            });
        }
    });

    fastify.get('/api/v1/institutions/employment-applications/pending', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            // Kullanıcının yetkili olduğu kurumları bul
            const { rows: authorizedInsts } = await fastify.pg.query(
                `SELECT i.id AS institution_id
             FROM nolbir_flutter.institutions i
             WHERE i.is_active
               AND (
                 EXISTS (SELECT 1 FROM nolbir_flutter.institution_shareholders s
                         WHERE s.institution_id = i.id AND s.user_id = $1::int
                           AND s.is_active AND s.board_member)
                 OR nolbir_flutter.fn_user_has_permission($1::int, i.id, 304::smallint)
               )`,
                [req.userId]
            );
            const instIds = authorizedInsts.map(r => Number(r.institution_id));

            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`, [req.userId]
            );
            const isMod = mod[0].is_mod;

            if (!isMod && instIds.length === 0) {
                return reply.code(403).send({
                    success: false, message: 'Bu liste için yetkiniz yok.'
                });
            }

            let sql, params;
            if (isMod) {
                // Moderatör tüm pending'leri görür
                sql = `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                          a.institution_employment_application_status AS status, a.created_at,
                          i.institution_name,
                          u.email AS applicant_email, u.full_name AS applicant_full_name
                   FROM nolbir_flutter.institution_employment_applications a
                   JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
                   JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                   WHERE a.institution_employment_application_status = 0
                   ORDER BY a.created_at ASC
                   LIMIT 200`;
                params = [];
            } else {
                // Yetkili personel sadece kendi kurumlarının pending'lerini görür
                sql = `SELECT a.id, a.institution_id, a.applicant_user_id, a.position_type,
                          a.institution_employment_application_status AS status, a.created_at,
                          i.institution_name,
                          u.email AS applicant_email, u.full_name AS applicant_full_name
                   FROM nolbir_flutter.institution_employment_applications a
                   JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
                   JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                   WHERE a.institution_employment_application_status = 0
                     AND a.institution_id = ANY($1::int[])
                   ORDER BY a.created_at ASC
                   LIMIT 200`;
                params = [instIds];
            }

            const { rows } = await fastify.pg.query(sql, params);

            return reply.send({
                success: true, statusCode: 200, data: {
                    items: rows.map(r => ({
                        id: r.id,
                        institution: { id: Number(r.institution_id), name: r.institution_name },
                        applicant: {
                            user_id: Number(r.applicant_user_id),
                            email: r.applicant_email,
                            full_name: r.applicant_full_name,
                        },
                        position_type: Number(r.position_type),
                        status: Number(r.status),
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(err.statusCode || 500).send({
                success: false, statusCode: err.statusCode || 500, message: err.message
            });
        }
    });

    // ============================================================
    // KULLANICI PUBLIC PROFİLİ
    // ============================================================

    // GET /api/v1/users/:id/profile — public
    fastify.get('/api/v1/users/:id/profile', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getPublicUserProfile({
                userId: Number(req.params.id),
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // ŞUBE AÇILIŞ BAŞVURUSU
    // ============================================================

    // POST /api/v1/institutions/:id/branch-applications (multipart)
    fastify.post('/api/v1/institutions/:id/branch-applications', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const institutionId = Number(req.params.id);

            // Evrak yükle
            let addressProofMediaId = null;
            let localRegistrationMediaId = null;

            if (files.address_proof) {
                const media = await fastify.files.asset.create({
                    ownerUserId: req.userId, category: 2,  // PERMIT_DOCUMENT
                    mimeTypeCode: 4, fileName: files.address_proof.fileName,
                    body: files.address_proof.buffer,
                    contentType: files.address_proof.mimetype, visibility: 0,
                });
                addressProofMediaId = media.assetId;
            }
            if (!addressProofMediaId) {
                return sendResponse(reply, {
                    statusCode: 400, message: 'address_proof zorunlu.',
                    error: { code: 'ADDRESS_PROOF_REQUIRED' }
                });
            }

            if (files.local_registration) {
                const media = await fastify.files.asset.create({
                    ownerUserId: req.userId, category: 2,
                    mimeTypeCode: 4, fileName: files.local_registration.fileName,
                    body: files.local_registration.buffer,
                    contentType: files.local_registration.mimetype, visibility: 0,
                });
                localRegistrationMediaId = media.assetId;
            }

            const out = await svc.submitBranchApplication({
                applicantUserId: req.userId,
                institutionId,
                branchCode: fields.branch_code,
                branchName: fields.branch_name,
                countryCode: Number(fields.country_code),
                address: fields.address,
                latitude: fields.latitude ? Number(fields.latitude) : null,
                longitude: fields.longitude ? Number(fields.longitude) : null,
                localTaxNumber: fields.local_tax_number,
                localTaxOffice: fields.local_tax_office,
                localRegistrationNumber: fields.local_registration_number,
                localRegistrationMediaId,
                addressProofMediaId,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şube başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/branch-applications
    fastify.get('/api/v1/institutions/:id/branch-applications', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listBranchApplications({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/branch-applications/pending (moderatör)
    fastify.get('/api/v1/institutions/branch-applications/pending', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listPendingBranchApplications({
                reviewerUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/applications/:id/approvals
    fastify.get('/api/v1/institutions/applications/:id/approvals', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const { rows } = await fastify.pg.query(
                `SELECT id, internal_approval_id, external_approval_id,
                    institution_formation_application_status
                    FROM nolbir_flutter.institution_formation_applications
                    WHERE id = $1::uuid`,
                [req.params.id]
            );
            if (!rows[0]) {
                return reply.code(404).send({
                    success: false, statusCode: 404, message: 'Başvuru bulunamadı.'
                });
            }

            const r = rows[0];
            let internal = null, external = null;

            if (r.internal_approval_id) {
                const { rows: ia } = await fastify.pg.query(
                    `SELECT id, approval_type, approval_status, approve_weight, reject_weight, total_weight, decided_at
                 FROM nolbir_flutter.approvals WHERE id = $1::uuid`, [r.internal_approval_id]);
                internal = ia[0] || null;
            }
            if (r.external_approval_id) {
                const { rows: ea } = await fastify.pg.query(
                    `SELECT id, approval_type, approval_status, approve_weight, reject_weight, total_weight, decided_at
                 FROM nolbir_flutter.approvals WHERE id = $1::uuid`, [r.external_approval_id]);
                external = ea[0] || null;
            }

            return reply.send({
                success: true, statusCode: 200, data: {
                    application_id: r.id,
                    application_status: Number(r.institution_formation_application_status),
                    internal_approval_id: r.internal_approval_id,
                    external_approval_id: r.external_approval_id,
                    internal_approval: internal ? {
                        id: internal.id,
                        approval_type: Number(internal.approval_type),
                        approval_status: Number(internal.approval_status),
                        approve_weight: Number(internal.approve_weight),
                        reject_weight: Number(internal.reject_weight),
                        total_weight: Number(internal.total_weight),
                        decided_at: internal.decided_at,
                    } : null,
                    external_approval: external ? {
                        id: external.id,
                        approval_type: Number(external.approval_type),
                        approval_status: Number(external.approval_status),
                        approve_weight: Number(external.approve_weight),
                        reject_weight: Number(external.reject_weight),
                        total_weight: Number(external.total_weight),
                        decided_at: external.decided_at,
                    } : null,
                },
            });
        } catch (err) {
            return reply.code(500).send({
                success: false, statusCode: 500, message: err.message
            });
        }
    });

    // POST /api/v1/institutions/:id/partner-exits
    fastify.post('/api/v1/institutions/:id/partner-exits', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['shareholder_id', 'redistribution_mode', 'reason'],
                properties: {
                    shareholder_id: { type: 'integer' },
                    redistribution_mode: { type: 'integer', enum: [0, 1] },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitPartnerExit({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                shareholderId: req.body.shareholder_id,
                redistributionMode: req.body.redistribution_mode,
                reason: req.body.reason,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Ortak çıkış başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/institutions/:id/partner-exits', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { rows } = await fastify.pg.query(
                `SELECT a.id AS approval_id,
                    a.approval_type, a.approval_status, a.approval_threshold,
                    a.approve_weight, a.reject_weight, a.total_weight,
                    a.request_data, a.created_at, a.expires_at, a.decided_at,
                    d.internal_approval_id, d.external_approval_id,
                    d.shareholder_id, d.exit_type, d.redistribution_mode,
                    d.reason, d.is_open
             FROM nolbir_flutter.approvals a
             LEFT JOIN nolbir_flutter.institution_partner_exit_details d ON d.approval_id = a.id
             WHERE a.approval_type IN (5, 16)
               AND (a.request_data->>'institution_id')::int = $1::int
             ORDER BY a.created_at DESC`,
                [req.params.id]
            );

            return reply.send({
                success: true, statusCode: 200, data: {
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
                        internal_approval_id: r.internal_approval_id,
                        external_approval_id: r.external_approval_id,
                        shareholder_id: r.shareholder_id,
                        exit_type: r.exit_type,
                        redistribution_mode: r.redistribution_mode,
                        reason: r.reason,
                        is_open: r.is_open,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return reply.code(500).send({
                success: false, statusCode: 500, message: err.message
            });
        }
    });

    // POST /api/v1/institutions/:id/worker-terminations
    fastify.post('/api/v1/institutions/:id/worker-terminations', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['position_id', 'reason'],
                properties: {
                    position_id: { type: 'integer' },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openWorkerTermination({
                initiatorUserId: req.userId,
                positionId: req.body.position_id,
                reason: req.body.reason,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'İşten çıkarma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/worker-terminations
    fastify.get('/api/v1/institutions/:id/worker-terminations', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listWorkerTerminations({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/:id/closure-applications
    fastify.post('/api/v1/institutions/:id/closure-applications', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason', 'closure_path'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    closure_path: { type: 'integer', enum: [0, 2, 3, 4] },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.submitInstitutionClosure({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                closurePath: req.body.closure_path,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Kapatma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/closure-applications
    fastify.get('/api/v1/institutions/:id/closure-applications', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listInstitutionClosures({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/institutions/closure-applications/:id/finalize
    fastify.post('/api/v1/institutions/closure-applications/:id/finalize', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.finalizeInstitutionClosure({
                executorUserId: req.userId,
                applicationId: req.params.id,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Kapatma kesinleştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/suspension
    fastify.post('/api/v1/institutions/:id/suspension', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    effective_until: { type: 'string' },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openInstitutionSuspension({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                effectiveUntil: req.body.effective_until || null,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Askıya alma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/reactivation
    fastify.post('/api/v1/institutions/:id/reactivation', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openInstitutionReactivation({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                reason: req.body.reason,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Askıdan çıkarma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/suspension-log
    fastify.get('/api/v1/institutions/:id/suspension-log', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listSuspensionLog({
                institutionId: Number(req.params.id),
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // ŞUBE KAPATMA (İKİ KATMANLI)
    // ============================================================

    // POST /api/v1/institutions/:id/branches/:branchId/closure
    fastify.post('/api/v1/institutions/:id/branches/:branchId/closure', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    closure_path: { type: 'integer', enum: [0, 2] },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openBranchClosure({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                reason: req.body.reason,
                closurePath: req.body.closure_path ?? 0,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 30,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şube kapatma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/branches/:branchId/closure
    fastify.get('/api/v1/institutions/:id/branches/:branchId/closure', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listBranchClosures({
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/institutions/:id/branch-closures
    fastify.get('/api/v1/institutions/:id/branch-closures', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listBranchClosures({
                institutionId: Number(req.params.id),
                branchId: null,
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // ŞUBE ASKIYA ALMA / ÇIKARMA (PLATFORM, TEK KATMAN)
    // ============================================================

    // POST /api/v1/institutions/:id/branches/:branchId/suspension
    fastify.post('/api/v1/institutions/:id/branches/:branchId/suspension', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openBranchSuspension({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                reason: req.body.reason,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şube askıya alma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/institutions/:id/branches/:branchId/reactivation
    fastify.post('/api/v1/institutions/:id/branches/:branchId/reactivation', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reason'],
                properties: {
                    reason: { type: 'string', minLength: 3, maxLength: 2000 },
                    platform_institution_id: { type: 'integer' },
                    valid_days: { type: 'integer', minimum: 1, maximum: 365 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.openBranchReactivation({
                initiatorUserId: req.userId,
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                reason: req.body.reason,
                platformInstitutionId: req.body.platform_institution_id,
                validDays: req.body.valid_days ?? 14,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şube askıdan çıkarma başvurusu alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/institutions/:id/branches/:branchId/suspension-log
    fastify.get('/api/v1/institutions/:id/branches/:branchId/suspension-log', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const out = await svc.listBranchSuspensionLog({
                institutionId: Number(req.params.id),
                branchId: req.params.branchId,
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

}

module.exports = institutionRoutes;