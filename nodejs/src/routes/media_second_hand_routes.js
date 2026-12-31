// src/routes/media_second_hand_routes.js
//
// İkinci el ilanlar: oluşturma, detay, listeleme, kendi ilanlar.

const { sendResponse } = require('../utils/response_handler');
const uploadService = require('../services/media/upload_service');
const secondHandService = require('../services/media/second_hand_service');
const authService = require('../services/auth_service');
const { parseMultipart } = require('../utils/multipart');

async function mediaSecondHandRoutes(fastify) {
    // secondHandService `upload` parametresi alır — uploadService bir kez oluştur
    const upload = uploadService(fastify);
    const svc = secondHandService(fastify, upload);
    const auth = authService(fastify);

    // POST /api/v1/media/second-hand-listings
    fastify.post('/api/v1/media/second-hand-listings', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const fileList = [...(files.images || []), ...(files.video || []), ...(files.documents || [])];
            const out = await svc.createSecondHandListing({
                userId: req.userId,
                fields,
                files: fileList,
            });
            return sendResponse(reply, { statusCode: 201, message: 'İlan oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/second-hand-listings/mine
    // NOT: '/mine' route'u '/:listingId'den ÖNCE tanımlanmalı
    fastify.get('/api/v1/media/second-hand-listings/mine', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listMySecondHandListings({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/second-hand-listings — MongoDB'den oku
    fastify.get('/api/v1/media/second-hand-listings', async (req, reply) => {
        try {
            const filter = {
                listingStatus: 1,
                deletedAt: { $exists: false },
            };
            if (req.query.category_code != null) filter.categoryCode = Number(req.query.category_code);
            if (req.query.country_code != null) filter.countryCode = Number(req.query.country_code);
            if (req.query.city) filter.locationCity = { $regex: req.query.city, $options: 'i' };
            if (req.query.currency != null) filter.currency = Number(req.query.currency);
            if (req.query.item_condition != null) filter.itemCondition = Number(req.query.item_condition);
            if (req.query.seller_user_id != null) filter.sellerUserId = Number(req.query.seller_user_id);
            if (req.query.min_price != null || req.query.max_price != null) {
                filter.price = {};
                if (req.query.min_price != null) filter.price.$gte = Number(req.query.min_price);
                if (req.query.max_price != null) filter.price.$lte = Number(req.query.max_price);
            }
            if (req.query.q) {
                filter.$text = { $search: String(req.query.q) };
            }

            const sort = req.query.sort === 'price_asc' ? { price: 1, createdAt: -1 }
                : req.query.sort === 'price_desc' ? { price: -1, createdAt: -1 }
                    : { createdAt: -1 };

            const docs = await fastify.docs.read.find('second_hand_listings', filter, {
                limit: Math.min(50, Number(req.query.limit) || 20),
                sort,
            });

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    items: docs.map(d => ({
                        listing_id: d.id,
                        seller_user_id: d.sellerUserId,
                        category_code: d.categoryCode,
                        country_code: d.countryCode,
                        title: d.title,
                        price: d.price,
                        currency: d.currency,
                        item_condition: d.itemCondition,
                        listing_status: d.listingStatus,
                        location_city: d.locationCity,
                        view_count: d.viewCount,
                        created_at: d.createdAt,
                    })),
                    count: docs.length,
                    has_more: false,
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/second-hand-listings/:listingId — tek ilan detay
    fastify.get('/api/v1/media/second-hand-listings/:listingId', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getSecondHandListing({
                listingId: req.params.listingId,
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

    // GET /api/v1/media/search/listings
    fastify.get('/api/v1/media/search/listings', async (req, reply) => {
        try {
            // searchSecondHandListings second_hand_service'te — search_service bunu import eder
            const out = await svc.searchSecondHandListings({
                q: req.query.q, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PATCH /api/v1/media/second-hand-listings/:listingId — ilan güncelle
    fastify.patch('/api/v1/media/second-hand-listings/:listingId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.updateSecondHandListing({
                userId: req.userId,
                listingId: req.params.listingId,
                fields: req.body || {},
            });
            return sendResponse(reply, { statusCode: 200, message: 'İlan güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/media/second-hand-listings/:listingId — ilan sil (soft)
    fastify.delete('/api/v1/media/second-hand-listings/:listingId', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.deleteSecondHandListing({
                userId: req.userId,
                listingId: req.params.listingId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'İlan silindi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = mediaSecondHandRoutes;