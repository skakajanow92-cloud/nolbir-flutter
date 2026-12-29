// src/routes/media_social_routes.js
//
// Sosyal akış: reels/posts/stories feed, follow, like, comment, view,
// bildirimler.

const { sendResponse } = require('../utils/response_handler');
const socialService = require('../services/media/social_service');
const authService = require('../services/auth_service');

async function mediaSocialRoutes(fastify) {
    const svc = socialService(fastify);
    const auth = authService(fastify);

    // ============================================================
    // FEED
    // ============================================================
    // GET /api/v1/media/reels — auth OPSIYONEL
    fastify.get('/api/v1/media/reels', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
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

    // GET /api/v1/media/posts — auth OPSIYONEL
    fastify.get('/api/v1/media/posts', async (req, reply) => {
        try {
            let requesterUserId = null;
            if (req.headers.authorization) {
                try {
                    const payload = await req.jwtVerify();
                    requesterUserId = payload.sub;
                } catch { /* yoksay */ }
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
    fastify.get('/api/v1/media/stories/feed', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listStoriesFeed({ requesterUserId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ============================================================
    // FOLLOW
    // ============================================================
    fastify.post('/api/v1/media/follow/:userId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    fastify.delete('/api/v1/media/follow/:userId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    fastify.get('/api/v1/media/following', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFollowing({
                userId: req.userId, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.get('/api/v1/media/followers', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listFollowers({
                userId: req.userId, limit: req.query.limit, cursor: req.query.cursor,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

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
    fastify.post('/api/v1/media/posts/:postId/like', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    fastify.delete('/api/v1/media/posts/:postId/like', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.unlikePost({ userId: req.userId, postId: req.params.postId });
            return sendResponse(reply, { statusCode: 200, message: 'Beğeni geri alındı.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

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
        preHandler: [auth.authenticate],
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

    fastify.delete('/api/v1/media/comments/:commentId', { preHandler: [auth.authenticate] }, async (req, reply) => {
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
                : (req.headers['x-anon-fingerprint'] || req.ip);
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
    fastify.get('/api/v1/media/notifications', { preHandler: [auth.authenticate] }, async (req, reply) => {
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

    fastify.get('/api/v1/media/notifications/count', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.countUnreadNotifications({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/:notificationId/read', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.markNotificationRead({
                userId: req.userId, notificationId: Number(req.params.notificationId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/read-all', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.markAllNotificationsRead({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'Tümü okundu.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.put('/api/v1/media/notifications/:notificationId/archive', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.archiveNotification({
                userId: req.userId, notificationId: Number(req.params.notificationId),
            });
            return sendResponse(reply, { statusCode: 200, message: 'Arşivlendi.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // GET /api/v1/media/users/discover — public profil keşfi
    fastify.get('/api/v1/media/users/discover', { preHandler: [auth.authenticate] }, async (req, reply) => {
        try {
            const out = await svc.listDiscoverUsers({
                requesterUserId: req.userId,
                limit: req.query.limit,
            });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = mediaSocialRoutes;