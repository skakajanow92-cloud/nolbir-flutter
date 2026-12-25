// src/routes/formation_routes.js
const formationService = require('../services/institution/formation_service');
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

async function formationRoutes(fastify) {
    const svc = formationService(fastify);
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
}

module.exports = formationRoutes;