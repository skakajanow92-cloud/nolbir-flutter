// src/routes/media_upload_routes.js
//
// Medya yükleme: reel, fotoğraf post, story, profil fotoğrafı, silme.

const { sendResponse } = require('../utils/response_handler');
const uploadService = require('../services/media/upload_service');
const authService = require('../services/auth_service');
const { parseMultipart } = require('../utils/multipart');

async function mediaUploadRoutes(fastify) {
    const svc = uploadService(fastify);
    const auth = authService(fastify);

    // ===== REEL =====
    fastify.post('/api/v1/media/reels', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.video?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'video alanı zorunlu.' });
            const out = await svc.createReel({
                userId: req.userId,
                caption: fields.caption,
                visibility: fields.visibility ? Number(fields.visibility) : 0,
                file,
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
    fastify.post('/api/v1/media/posts', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const fileList = files.images || [];
            if (fileList.length === 0) return sendResponse(reply, { statusCode: 400, message: 'images alanı zorunlu.' });
            const out = await svc.createPhotoPost({
                userId: req.userId,
                caption: fields.caption,
                visibility: fields.visibility ? Number(fields.visibility) : 0,
                files: fileList,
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
    fastify.post('/api/v1/media/stories', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
    fastify.post('/api/v1/media/profile-photo', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    // ===== SİLME =====
    fastify.delete('/api/v1/media/:assetId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
}

module.exports = mediaUploadRoutes;