// src/routes/branch_routes.js
const branchService = require('../services/institution/branch_service');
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

async function branchRoutes(fastify) {
    const svc = branchService(fastify);
    const auth = authService(fastify);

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

module.exports = branchRoutes;