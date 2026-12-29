// src/routes/media_channel_routes.js
//
// Kanal sistemi: kanal oluşturma, video yükleme, abonelik, playlist.

const { sendResponse } = require('../utils/response_handler');
const uploadService = require('../services/media/upload_service');
const channelService = require('../services/media/channel_service');
const authService = require('../services/auth_service');
const { parseMultipart } = require('../utils/multipart');

async function mediaChannelRoutes(fastify) {
    const upload = uploadService(fastify);
    const svc = channelService(fastify, upload);
    const auth = authService(fastify);

    // POST /api/v1/media/channels — kanal oluştur
    fastify.post('/api/v1/media/channels', {
        preHandler: [auth.authenticate],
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

    // GET /api/v1/media/channels — kanal listesi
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

    // GET /api/v1/media/videos/feed — video akışı (login: abone öncelikli, değilse popüler)
    fastify.get('/api/v1/media/videos/feed', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listVideoFeed({
                requesterUserId,
                limit: req.query.limit,
                cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/channels/:channelId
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
    fastify.post('/api/v1/media/channels/:channelId/videos', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const file = files.video?.[0];
            if (!file) return sendResponse(reply, { statusCode: 400, message: 'video alanı zorunlu.' });
            const thumbnail = files.thumbnail?.[0] ?? null;
            const out = await svc.uploadChannelVideo({
                ownerUserId: req.userId,
                channelId: req.params.channelId,
                title: fields.title,
                description: fields.description,
                file,
                thumbnail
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
    fastify.post('/api/v1/media/channels/:channelId/subscribe', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
    fastify.delete('/api/v1/media/channels/:channelId/subscribe', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
    fastify.get('/api/v1/media/subscriptions', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
        preHandler: [auth.authenticate],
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

    // GET /api/v1/media/channels/:channelId/playlists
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

    // POST /api/v1/media/playlists/:playlistId/items
    fastify.post('/api/v1/media/playlists/:playlistId/items', {
        preHandler: [auth.authenticate],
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

    // GET /api/v1/media/playlists/:playlistId/items — playlist videoları
    fastify.get('/api/v1/media/playlists/:playlistId/items', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
            }
            const out = await svc.listPlaylistItems({
                playlistId: req.params.playlistId,
                requesterUserId,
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
}

module.exports = mediaChannelRoutes;