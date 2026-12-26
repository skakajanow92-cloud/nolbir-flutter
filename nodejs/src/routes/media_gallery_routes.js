// src/routes/media_gallery_routes.js
//
// Dating gallery: slot yönetimi, sıralama, primary foto.

const { sendResponse } = require('../utils/response_handler');
const uploadService = require('../services/media/upload_service');
const galleryService = require('../services/media/gallery_service');
const authService = require('../services/auth_service');
const { parseMultipart } = require('../utils/multipart');

async function mediaGalleryRoutes(fastify) {
    const upload = uploadService(fastify);
    const svc = galleryService(fastify, upload);
    const auth = authService(fastify);

    // POST /api/v1/media/gallery — Yeni foto ekle
    fastify.post('/api/v1/media/gallery', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    // GET /api/v1/media/gallery — Kendi galerini listele
    fastify.get('/api/v1/media/gallery', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.getGallery({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/gallery/:userId — Başka kullanıcının galerisi
    fastify.get('/api/v1/media/gallery/:userId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    // DELETE /api/v1/media/gallery/:galleryPhotoId — Slot'u boşalt
    fastify.delete('/api/v1/media/gallery/:galleryPhotoId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    // PATCH /api/v1/media/gallery/:galleryPhotoId — Slot'taki fotoğrafı değiştir
    fastify.patch('/api/v1/media/gallery/:galleryPhotoId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    // POST /api/v1/media/gallery/reorder — Sıralamayı değiştir
    fastify.post('/api/v1/media/gallery/reorder', {
        preHandler: [auth.authenticate],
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

    // POST /api/v1/media/gallery/:galleryPhotoId/primary — Ana fotoğraf yap
    fastify.post('/api/v1/media/gallery/:galleryPhotoId/primary', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
}

module.exports = mediaGalleryRoutes;