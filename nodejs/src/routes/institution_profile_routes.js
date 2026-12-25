// src/routes/institution_profile_routes.js
const institutionProfileService = require('../services/institution/institution_profile_service');
const { sendResponse } = require('../utils/response_handler');

async function institutionProfileRoutes(fastify) {
    const svc = institutionProfileService(fastify);

    // ============================================================
    // KURUM PROFİLİ / ARAMA
    // ============================================================

    // GET /api/v1/institutions/search — MongoDB'den oku (text index)
    fastify.get('/api/v1/institutions/search', async (req, reply) => {
        try {
            const term = String(req.query.q || '').trim();
            const filter = {
                isActive: true,
                complianceStatus: 0,
            };
            // q 2+ karakterse regex ile filtrele — $text index gerektirmez
            if (term.length >= 2) {
                const escaped = term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
                filter.$or = [
                    { institutionName: { $regex: escaped, $options: 'i' } },
                    { taxNumber: { $regex: escaped, $options: 'i' } },
                ];
            }
            if (req.query.country_code != null) {
                filter.countryCode = Number(req.query.country_code);
            }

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
                        worker_count: 0,
                    })),
                    count: docs.length,
                    has_more: false,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
            });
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
}

module.exports = institutionProfileRoutes;