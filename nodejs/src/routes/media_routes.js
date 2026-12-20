// src/routes/media_routes.js
const mediaService = require('../services/media_service');
const { sendResponse } = require('../utils/response_handler');

async function parseMultipart(req) {
    const files = {};   // fieldname -> [fileObj] (multiple aynı isimde)
    const fields = {};
    if (!req.isMultipart || !req.isMultipart()) {
        throw Object.assign(new Error('multipart/form-data gerekli.'), { statusCode: 415 });
    }
    for await (const part of req.parts()) {
        if (part.type === 'file') {
            const buffer = await part.toBuffer();
            const f = { buffer, mimetype: part.mimetype, fileName: part.filename, size: buffer.length };
            if (!files[part.fieldname]) files[part.fieldname] = [];
            files[part.fieldname].push(f);
        } else {
            fields[part.fieldname] = String(part.value);
        }
    }
    return { files, fields };
}

async function mediaRoutes(fastify) {
    const svc = mediaService(fastify);
    const authService = require('../services/auth_service')(fastify);

    // ===== REEL =====
    fastify.post('/api/v1/media/reels', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.video?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'video alanı zorunlu.' });
            const out = await svc.createReel({
                userId: req.userId, caption: fields.caption, visibility: fields.visibility ? Number(fields.visibility) : 0, file,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Reel paylaşıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ===== FOTOĞRAF POST =====
    fastify.post('/api/v1/media/posts', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const fileList = files.images || [];
            if (fileList.length === 0) return sendResponse(reply, { statusCode: 400, message: 'images alanı zorunlu.' });
            const out = await svc.createPhotoPost({
                userId: req.userId, caption: fields.caption, visibility: fields.visibility ? Number(fields.visibility) : 0, files: fileList,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Post paylaşıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ===== STORY =====
    fastify.post('/api/v1/media/stories', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.media?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'media alanı zorunlu.' });
            const out = await svc.createStory({
                userId: req.userId, caption: fields.caption, file,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Hikaye paylaşıldı (24 saat).', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ===== PROFİL FOTOĞRAFI =====
    fastify.post('/api/v1/media/profile-photo', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files } = await parseMultipart(req);
            const file = files.photo?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'photo alanı zorunlu.' });
            const out = await svc.setProfilePhoto({ userId: req.userId, file });
            return sendResponse(reply, {
                statusCode: 201,
                message: 'Profil fotoğrafı güncellendi. Kimlik doğrulamanızla eşleşme kontrolü yapılıyor.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ===== DM =====
    fastify.post('/api/v1/media/dm', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.file?.[0] || null;
            const threadType = fields.thread_type != null ? Number(fields.thread_type) : 0;
            const relatedListingId = fields.related_listing_id || null;
            const out = await svc.sendDirectMessage({
                senderUserId: req.userId,
                recipientUserId: Number(fields.recipient_user_id),
                messageText: fields.message_text,
                file,
                threadType,
                relatedListingId,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Mesaj gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ===== İKİNCİ EL İLAN =====
    fastify.post('/api/v1/media/second-hand-listings', { preHandler: [authService.authenticate] }, async (req, reply) => {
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

    // ===== SİLME =====
    fastify.delete('/api/v1/media/:assetId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.deleteMediaAsset({ userId: req.userId, assetId: req.params.assetId });
            return sendResponse(reply, { statusCode: 200, message: 'Medya silindi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // DATING GALLERY (Tinder tarzı, 10 foto)
    // ============================================================
    // POST /api/v1/media/gallery           — Yeni foto ekle
    fastify.post('/api/v1/media/gallery', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.photo?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'photo alanı zorunlu.' });
            const out = await svc.addGalleryPhoto({
                userId: req.userId, file, caption: fields.caption,
            });
            return sendResponse(reply, {
                statusCode: 201,
                message: `Galeriye eklendi (slot ${out.slot_no}/${out.max_slots}).`,
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/gallery           — Kendi galerini listele
    fastify.get('/api/v1/media/gallery', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.getGallery({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/gallery/:userId  — Başka kullanıcının galerisi
    fastify.get('/api/v1/media/gallery/:userId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const targetUserId = Number(req.params.userId);
            if (!Number.isInteger(targetUserId)) {
                return sendResponse(reply, { statusCode: 400, message: 'Geçersiz userId.' });
            }
            const out = await svc.getGallery({ userId: targetUserId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // DELETE /api/v1/media/gallery/:galleryPhotoId  — Slot'u boşalt
    fastify.delete('/api/v1/media/gallery/:galleryPhotoId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.removeGalleryPhoto({
                userId: req.userId, galleryPhotoId: req.params.galleryPhotoId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Galeri fotoğrafı silindi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PATCH /api/v1/media/gallery/:galleryPhotoId   — Slot'taki fotoğrafı değiştir
    fastify.patch('/api/v1/media/gallery/:galleryPhotoId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.photo?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'photo alanı zorunlu.' });
            const out = await svc.replaceGalleryPhoto({
                userId: req.userId,
                galleryPhotoId: req.params.galleryPhotoId,
                file, caption: fields.caption,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Galeri fotoğrafı değiştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/media/gallery/reorder   — Sıralamayı değiştir
    fastify.post('/api/v1/media/gallery/reorder', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['ordered_ids'],
                properties: {
                    ordered_ids: { type: 'array', items: { type: 'string', format: 'uuid' }, minItems: 1, maxItems: 10 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.reorderGalleryPhotos({
                userId: req.userId, orderedIds: req.body.ordered_ids,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Sıralama güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/media/gallery/:galleryPhotoId/primary   — Ana fotoğraf yap
    fastify.post('/api/v1/media/gallery/:galleryPhotoId/primary', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.setPrimaryGalleryPhoto({
                userId: req.userId, galleryPhotoId: req.params.galleryPhotoId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Ana fotoğraf güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // OKUMA ENDPOINT'LERİ
    // ============================================================

    // GET /api/v1/media/reels
    // Auth OPSIYONEL — public feed
    fastify.get('/api/v1/media/reels', async (req, reply) => {
        try {
            // Opsiyonel auth (token varsa userId çıkar)
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* sessizce yoksay */ }
            }
            const out = await svc.listReelsFeed({
                limit: req.query.limit,
                cursor: req.query.cursor,
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/posts
    fastify.get('/api/v1/media/posts', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* sessizce yoksay */ }
            }
            const out = await svc.listPostsFeed({
                limit: req.query.limit,
                cursor: req.query.cursor,
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/stories/feed — auth gerekli
    fastify.get('/api/v1/media/stories/feed', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listStoriesFeed({ requesterUserId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/dm — auth gerekli
    fastify.get('/api/v1/media/dm', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listDmThreads({
                requesterUserId: req.userId,
                limit: req.query.limit,
                threadType: req.query.thread_type != null ? Number(req.query.thread_type) : null,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/dm/:threadId/messages — auth gerekli
    fastify.get('/api/v1/media/dm/:threadId/messages', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listDmMessages({
                requesterUserId: req.userId,
                threadId: req.params.threadId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/second-hand-listings/mine  — kendi ilanların
    // NOT: '/mine' route'u '/:listingId'den ÖNCE tanımlanmalı (literal path match)
    fastify.get('/api/v1/media/second-hand-listings/mine', { preHandler: [authService.authenticate] }, async (req, reply) => {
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

    // ============================================================
    // FOLLOW ENDPOINT'LERİ
    // ============================================================

    // POST /api/v1/media/follow/:userId
    fastify.post('/api/v1/media/follow/:userId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const followingId = Number(req.params.userId);
            if (!Number.isInteger(followingId)) {
                return sendResponse(reply, { statusCode: 400, message: 'Geçersiz userId.' });
            }
            const out = await svc.followUser({ followerId: req.userId, followingId });
            return sendResponse(reply, { statusCode: 200, message: 'Takip edildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/media/follow/:userId
    fastify.delete('/api/v1/media/follow/:userId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const followingId = Number(req.params.userId);
            if (!Number.isInteger(followingId)) {
                return sendResponse(reply, { statusCode: 400, message: 'Geçersiz userId.' });
            }
            const out = await svc.unfollowUser({ followerId: req.userId, followingId });
            return sendResponse(reply, { statusCode: 200, message: 'Takipten çıkıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/following
    fastify.get('/api/v1/media/following', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFollowing({
                userId: req.userId, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/followers
    fastify.get('/api/v1/media/followers', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFollowers({
                userId: req.userId, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/follow/stats/:userId
    fastify.get('/api/v1/media/follow/stats/:userId', async (req, reply) => {
        try {
            const userId = Number(req.params.userId);
            if (!Number.isInteger(userId)) {
                return sendResponse(reply, { statusCode: 400, message: 'Geçersiz userId.' });
            }
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getFollowStats({ userId, requesterUserId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // LIKE
    // ============================================================
    fastify.post('/api/v1/media/posts/:postId/like', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.likePost({ userId: req.userId, postId: req.params.postId });
            return sendResponse(reply, { statusCode: 200, message: 'Beğenildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.delete('/api/v1/media/posts/:postId/like', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unlikePost({ userId: req.userId, postId: req.params.postId });
            return sendResponse(reply, { statusCode: 200, message: 'Beğeni geri alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /posts/:postId/like — beğendim mi + beğenenler
    fastify.get('/api/v1/media/posts/:postId/like', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const status = await svc.checkPostLikeStatus({
                userId: requesterUserId, postId: req.params.postId,
            });
            const likers = await svc.listPostLikers({
                postId: req.params.postId, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { ...status, ...likers } });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // COMMENT
    // ============================================================
    fastify.post('/api/v1/media/posts/:postId/comments', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['text'],
                properties: {
                    text: { type: 'string', minLength: 1, maxLength: 2000 },
                    parent_comment_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.addComment({
                userId: req.userId,
                postId: req.params.postId,
                text: req.body.text,
                parentCommentId: req.body.parent_comment_id,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Yorum eklendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.delete('/api/v1/media/comments/:commentId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.deleteComment({
                userId: req.userId, commentId: Number(req.params.commentId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'Yorum silindi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.get('/api/v1/media/posts/:postId/comments', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listComments({
                postId: req.params.postId,
                limit: req.query.limit,
                cursor: req.query.cursor,
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // VIEW
    // ============================================================
    fastify.post('/api/v1/media/posts/:postId/view', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const fingerprint = requesterUserId
                ? null
                : (req.headers['x-anon-fingerprint'] || req.ip);   // anonim için IP
            const out = await svc.recordPostView({
                postId: req.params.postId,
                userId: requesterUserId,
                viewerFingerprint: fingerprint,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // BİLDİRİMLER
    // ============================================================
    fastify.get('/api/v1/media/notifications', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listUserNotifications({
                userId: req.userId,
                filter: req.query.filter || 'all',
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.get('/api/v1/media/notifications/count', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.countUnreadNotifications({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/:notificationId/read', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.markNotificationRead({
                userId: req.userId, notificationId: Number(req.params.notificationId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/read-all', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.markAllNotificationsRead({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'Tümü okundu.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/:notificationId/archive', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.archiveNotification({
                userId: req.userId, notificationId: Number(req.params.notificationId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'Arşivlendi.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // ARAMA
    // ============================================================

    // GET /api/v1/media/search — genel arama (3 kategori)
    fastify.get('/api/v1/media/search', async (req, reply) => {
        try {
            const typesParam = req.query.types;
            const types = typesParam
                ? String(typesParam).split(',').map((t) => t.trim()).filter(Boolean)
                : null;
            const out = await svc.globalSearch({
                q: req.query.q,
                limit: req.query.limit,
                cursor: req.query.cursor,
                types,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/search/users
    fastify.get('/api/v1/media/search/users', async (req, reply) => {
        try {
            const out = await svc.searchUsers({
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

    // GET /api/v1/media/search/posts
    fastify.get('/api/v1/media/search/posts', async (req, reply) => {
        try {
            const postTypeRaw = req.query.post_type;
            const postType = postTypeRaw != null ? Number(postTypeRaw) : null;
            const out = await svc.searchPosts({
                q: req.query.q,
                limit: req.query.limit,
                cursor: req.query.cursor,
                postType: (postType === 0 || postType === 1) ? postType : null,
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

    // ============================================================
    // MODERASYON
    // ============================================================

    // POST /api/v1/media/reports — içerik şikayet
    fastify.post('/api/v1/media/reports', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['target_type', 'target_id', 'reason_code'],
                properties: {
                    target_type: { type: 'integer', minimum: 0, maximum: 4 },
                    target_id: { type: 'string', minLength: 1 },
                    reason_code: { type: 'integer', minimum: 0, maximum: 7 },
                    reason_description: { type: 'string', maxLength: 1000 },
                    evidence_media_ids: { type: 'array', items: { type: 'string', format: 'uuid' }, maxItems: 5 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.reportContent({
                reporterUserId: req.userId,
                targetType: req.body.target_type,
                targetId: req.body.target_id,
                reasonCode: req.body.reason_code,
                reasonDescription: req.body.reason_description,
                evidenceMediaIds: req.body.evidence_media_ids || [],
            });
            return sendResponse(reply, { statusCode: 201, message: 'Şikayet alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/reports — moderatör listesi
    fastify.get('/api/v1/media/reports', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listReports({
                moderatorUserId: req.userId,
                status: req.query.status != null ? Number(req.query.status) : null,
                targetType: req.query.target_type != null ? Number(req.query.target_type) : null,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // PUT /api/v1/media/reports/:reportId/moderate — moderatör kararı
    fastify.put('/api/v1/media/reports/:reportId/moderate', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['decision'],
                properties: {
                    decision: { type: 'integer', enum: [1, 2] },   // 1=VALID, 2=INVALID
                    action_type: { type: 'integer', minimum: 0, maximum: 11 },
                    reason: { type: 'string', maxLength: 1000 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.moderateReport({
                moderatorUserId: req.userId,
                reportId: Number(req.params.reportId),
                decision: req.body.decision,
                actionType: req.body.action_type,
                reason: req.body.reason,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Karar uygulandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/media/users/:userId/ban — kullanıcı banla
    fastify.post('/api/v1/media/users/:userId/ban', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['ban_type', 'reason'],
                properties: {
                    ban_type: { type: 'integer', enum: [0, 1] },
                    reason: { type: 'string', minLength: 3, maxLength: 1000 },
                    expires_at: { type: 'string', format: 'date-time' },
                    metadata: { type: 'object' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.banUser({
                moderatorUserId: req.userId,
                userId: Number(req.params.userId),
                banType: req.body.ban_type,
                reason: req.body.reason,
                expiresAt: req.body.expires_at,
                metadata: req.body.metadata,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Kullanıcı banlandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/media/bans/:banId — banı kaldır
    fastify.delete('/api/v1/media/bans/:banId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unbanUser({
                moderatorUserId: req.userId,
                banId: Number(req.params.banId),
                revocationReason: req.query.reason || null,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Ban kaldırıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/users/:userId/ban-status — public kontrol
    fastify.get('/api/v1/media/users/:userId/ban-status', async (req, reply) => {
        try {
            const out = await svc.checkUserBan({ userId: Number(req.params.userId) });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/moderation/actions — moderatör eylem log'u
    fastify.get('/api/v1/media/moderation/actions', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listModerationActions({
                moderatorUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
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
    // FRIENDSHIP (TINDER)
    // ============================================================

    // GET /api/v1/media/friends/swipe-candidates — keşif feed'i
    fastify.get('/api/v1/media/friends/swipe-candidates', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listSwipeCandidates({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/media/friends/swipe — swipe et
    fastify.post('/api/v1/media/friends/swipe', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['target_user_id', 'action'],
                properties: {
                    target_user_id: { type: 'integer' },
                    action: { type: 'integer', enum: [0, 1] },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.swipeUser({
                requesterUserId: req.userId,
                targetUserId: req.body.target_user_id,
                action: req.body.action,
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.matched ? 'Eşleşme!' : 'Swipe kaydedildi.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // DELETE /api/v1/media/friends/:friendUserId — unfriend
    fastify.delete('/api/v1/media/friends/:friendUserId', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unfriendUser({
                requesterUserId: req.userId,
                friendUserId: Number(req.params.friendUserId),
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.ended ? 'Arkadaşlıktan çıkıldı.' : 'Zaten arkadaş değilsiniz.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/friends — arkadaş listesi
    fastify.get('/api/v1/media/friends', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFriends({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/friends/:targetUserId/status — arkadaşlık durumu
    fastify.get('/api/v1/media/friends/:targetUserId/status', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.checkFriendshipStatus({
                requesterUserId: req.userId,
                targetUserId: Number(req.params.targetUserId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // KANAL SİSTEMİ
    // ============================================================

    // POST /api/v1/media/channels — kanal oluştur
    fastify.post('/api/v1/media/channels', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['channel_name', 'channel_handle'],
                properties: {
                    channel_name: { type: 'string', minLength: 1, maxLength: 100 },
                    channel_handle: { type: 'string', minLength: 3, maxLength: 50, pattern: '^[a-zA-Z0-9_-]+$' },
                    description: { type: 'string', maxLength: 2000 },
                    country_code: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.createChannel({
                ownerUserId: req.userId,
                channelName: req.body.channel_name,
                channelHandle: req.body.channel_handle,
                description: req.body.description,
                countryCode: req.body.country_code,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Kanal oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/channels — kanal listesi (filtre: owner_user_id)
    fastify.get('/api/v1/media/channels', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listChannels({
                requesterUserId,
                ownerUserId: req.query.owner_user_id != null ? Number(req.query.owner_user_id) : null,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/channels/:channelId — tek kanal
    fastify.get('/api/v1/media/channels/:channelId', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getChannel({
                channelId: req.params.channelId,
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

    // POST /api/v1/media/channels/:channelId/videos — video yükle
    fastify.post('/api/v1/media/channels/:channelId/videos', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.video?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'video alanı zorunlu.' });
            const out = await svc.uploadChannelVideo({
                ownerUserId: req.userId,
                channelId: req.params.channelId,
                title: fields.title,
                description: fields.description,
                file,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Video yüklendi (işleniyor).', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/channels/:channelId/videos
    fastify.get('/api/v1/media/channels/:channelId/videos', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listChannelVideos({
                channelId: req.params.channelId,
                limit: req.query.limit,
                cursor: req.query.cursor,
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/channels/:channelId/videos/:videoId — video detay
    fastify.get('/api/v1/media/channels/:channelId/videos/:videoId', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getChannelVideo({
                videoId: req.params.videoId,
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

    // POST /api/v1/media/channels/:channelId/subscribe
    fastify.post('/api/v1/media/channels/:channelId/subscribe', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.subscribeChannel({
                requesterUserId: req.userId,
                channelId: req.params.channelId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Abone olundu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // DELETE /api/v1/media/channels/:channelId/subscribe
    fastify.delete('/api/v1/media/channels/:channelId/subscribe', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unsubscribeChannel({
                requesterUserId: req.userId,
                channelId: req.params.channelId,
            });
            return sendResponse(reply, { statusCode: 200, message: out.unsubscribed ? 'Abonelik iptal edildi.' : 'Abone değilsiniz.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/subscriptions — abone olduklarım
    fastify.get('/api/v1/media/subscriptions', { preHandler: [authService.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listMySubscriptions({
                requesterUserId: req.userId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/media/channels/:channelId/playlists — playlist oluştur
    fastify.post('/api/v1/media/channels/:channelId/playlists', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['playlist_name'],
                properties: {
                    playlist_name: { type: 'string', minLength: 1, maxLength: 150 },
                    description: { type: 'string', maxLength: 2000 },
                    visibility: { type: 'integer', enum: [0, 1, 2] },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.createPlaylist({
                requesterUserId: req.userId,
                channelId: req.params.channelId,
                playlistName: req.body.playlist_name,
                description: req.body.description,
                visibility: req.body.visibility,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Playlist oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/channels/:channelId/playlists — kanal playlist'leri
    fastify.get('/api/v1/media/channels/:channelId/playlists', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listChannelPlaylists({
                channelId: req.params.channelId,
                requesterUserId,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // POST /api/v1/media/playlists/:playlistId/items — playlist'e video ekle
    fastify.post('/api/v1/media/playlists/:playlistId/items', {
        preHandler: [authService.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['video_id'],
                properties: {
                    video_id: { type: 'string', format: 'uuid' },
                    sort_order: { type: 'integer', minimum: 0 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.addPlaylistItem({
                requesterUserId: req.userId,
                playlistId: req.params.playlistId,
                videoId: req.body.video_id,
                sortOrder: req.body.sort_order,
            });
            return sendResponse(reply, { statusCode: 201, message: 'Video eklendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/media/:assetId/url — auth OPSIYONEL
    // Public asset → auth'suz çalışır. Private → auth gerekli.
    // NOT: Bu endpoint '/gallery' route'undan SONRA tanımlanmalı; aksi halde ':assetId' 'gallery'i yakalar.
    fastify.get('/api/v1/media/:assetId/url', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.getAssetUrl({ requesterUserId, assetId: req.params.assetId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = mediaRoutes;