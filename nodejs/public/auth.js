'use strict';
/**
 * auth.js — JWT + session middleware
 * Sadece imza değil, oturumun canlı olduğunu doğrular:
 *   1) JWT geçerli
 *   2) Redis cache.session.validate(sid, jti) — hızlı yol
 *   3) Redis miss ise Postgres fn_is_session_valid(jti) — yavaş yol
 *   4) (İsteğe bağlı) touch heartbeat
 */
const fp = require('fastify-plugin');

async function authPlugin(fastify, opts) {
    const SID_LOOKUP_TTL = 60;   // Redis'te yoksa Postgres'ten okuyup yazma aralığı

    fastify.decorate('authenticate', async (request, reply) => {
        try { await request.jwtVerify(); }
        catch { return reply.code(401).send({ error: 'Yetkisiz' }); }

        const jti = request.user.jti;
        if (!jti) return reply.code(401).send({ error: 'Token jti eksik' });

        // 1) Redis: token_jti → sess id (hızlı yol)
        let sid = await fastify.redis.get(`jti:${jti}`).catch(() => null);
        if (!sid) {
            // 2) Redis miss → Postgres'ten sid bul ve Redis'e kısa TTL ile yaz
            const row = await fastify.repo.pg.findOne('auth_sessions',
                { token_jti: jti }, { includeDeleted: true });
            if (!row) return reply.code(401).send({ error: 'Oturum bulunamadı' });
            sid = row.id;
            await fastify.redis.set(`jti:${jti}`, sid, 'EX', SID_LOOKUP_TTL).catch(() => { });
        }

        // 3) Redis session cache: sid hâlâ geçerli mi?
        const s = await fastify.cache.session.validate(sid, jti);
        if (s) {
            request.user.sid = sid;
            // touch — arka planda, yanıt bekletmez
            fastify.cache.session.touch(sid).catch(() => { });
            return;
        }

        // 4) Redis yoksa Postgres fn_is_session_valid
        const ok = await fastify.pg.query(
            `SELECT ${fastify.pgSchema}.fn_is_session_valid($1::uuid) AS ok`, [jti]
        );
        if (!ok.rows[0].ok) return reply.code(401).send({ error: 'Oturum geçersiz' });

        request.user.sid = sid;
    });
}

module.exports = fp(authPlugin);