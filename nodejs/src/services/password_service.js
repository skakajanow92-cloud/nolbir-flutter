// src/services/password_service.js
// Şifre + PIN işlemleri. auth_sessions/Redis bağlantısı: oturum kapatma fn_revoke_user_sessions üzerinden.

const bcrypt = require('bcrypt');
const crypto = require('crypto');
const BCRYPT_ROUNDS = 12;

function passwordService(fastify) {
    const pg = () => fastify.pg;
    const hashToken = (t) => crypto.createHash('sha256').update(String(t)).digest('hex');

    // ---- ŞİFRE DEĞİŞTİR ----
    async function changePassword({ userId, currentPassword, newPassword, currentJti }) {
        if (!currentPassword || !newPassword) {
            throw Object.assign(new Error('Mevcut ve yeni şifre zorunlu.'), { statusCode: 400, code: 'PARAMS_MISSING' });
        }
        if (String(newPassword).length < 8) {
            throw Object.assign(new Error('Yeni şifre en az 8 karakter olmalı.'), { statusCode: 400, code: 'WEAK_PASSWORD' });
        }
        if (currentPassword === newPassword) {
            throw Object.assign(new Error('Yeni şifre mevcut şifreyle aynı olamaz.'), { statusCode: 400, code: 'SAME_PASSWORD' });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, password_hash, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            const u = rows[0];
            if (!u) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u.is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            if (!u.password_hash) {
                throw Object.assign(new Error('Şifre tanımlı değil, önce sıfırlama ile şifre belirleyin.'),
                    { statusCode: 409, code: 'NO_PASSWORD' });
            }

            const ok = await bcrypt.compare(currentPassword, u.password_hash);
            if (!ok) throw Object.assign(new Error('Mevcut şifre hatalı.'), { statusCode: 401, code: 'INVALID_CURRENT_PASSWORD' });

            const hash = await bcrypt.hash(newPassword, BCRYPT_ROUNDS);
            await client.query(`UPDATE nolbir_flutter.users SET password_hash = $1 WHERE id = $2`, [hash, userId]);

            const { rows: rev } = await client.query(
                `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, 1::smallint, NULL, $2::uuid) AS revoked_count`,
                [userId, currentJti || null]
            );
            await client.query('COMMIT');

            // Redis: mevcut hariç tüm oturumları kapat
            if (fastify.cache?.session) {
                const sids = await fastify.cache.session.revokeAllForUser(userId).catch(() => []);
                if (sids.length > 0 && currentJti) {
                    const { rows: cur } = await pg().query(
                        `SELECT id, user_id, token_jti, device_info, ip_address, issued_at, expires_at, last_seen_at, is_active
                           FROM nolbir_flutter.auth_sessions WHERE token_jti = $1 LIMIT 1`, [currentJti]
                    );
                    if (cur[0]) await fastify.cache.session.put(cur[0]).catch(() => { });
                }
            }
            return { changed: true, revoked_sessions: Number(rev[0].revoked_count) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ---- ŞİFREMİ UNUTTUM ----
    async function forgotPassword({ email, ipAddress }) {
        if (!email) throw Object.assign(new Error('E-posta zorunlu.'), { statusCode: 400 });
        const normalizedEmail = String(email).trim().toLowerCase();

        const { rows } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE lower(email) = $1 LIMIT 1`,
            [normalizedEmail]
        );
        const genericOut = { sent: true, message: 'Eğer bu e-posta kayıtlıysa sıfırlama bağlantısı gönderildi.' };
        if (!rows[0] || !rows[0].is_active) {
            fastify.log.info({ email: normalizedEmail }, '📧 forgot-password: kullanıcı yok veya pasif (generic yanıt)');
            return genericOut;
        }
        const user = rows[0];
        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = hashToken(token);

        await pg().query(
            `UPDATE nolbir_flutter.password_reset_tokens SET used_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND used_at IS NULL`, [user.id]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.password_reset_tokens (user_id, token_hash, ip_address)
             VALUES ($1, $2, $3)`, [user.id, tokenHash, ipAddress || null]
        );
        fastify.log.info({ userId: user.id, email: user.email, token }, '📧 Şifre sıfırlama token');
        const out = { ...genericOut };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    // ---- ŞİFRE SIFIRLA ----
    async function resetPassword({ token, newPassword, ipAddress }) {
        if (!token || !newPassword) {
            throw Object.assign(new Error('Token ve yeni şifre zorunlu.'), { statusCode: 400 });
        }
        if (String(newPassword).length < 8) {
            throw Object.assign(new Error('Yeni şifre en az 8 karakter olmalı.'), { statusCode: 400, code: 'WEAK_PASSWORD' });
        }
        const tokenHash = hashToken(token);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, expires_at, used_at, attempts
                   FROM nolbir_flutter.password_reset_tokens
                  WHERE token_hash = $1 FOR UPDATE`, [tokenHash]
            );
            const t = rows[0];
            if (!t) throw Object.assign(new Error('Sıfırlama bağlantısı geçersiz.'), { statusCode: 400, code: 'INVALID_TOKEN' });
            if (t.used_at) throw Object.assign(new Error('Bu bağlantı zaten kullanıldı.'), { statusCode: 409, code: 'TOKEN_USED' });
            if (new Date(t.expires_at) < new Date()) {
                throw Object.assign(new Error('Sıfırlama bağlantısının süresi dolmuş.'), { statusCode: 400, code: 'TOKEN_EXPIRED' });
            }
            if (t.attempts >= 5) {
                throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });
            }
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [t.user_id]
            );
            if (!u[0] || !u[0].is_active) {
                throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            }

            const hash = await bcrypt.hash(newPassword, BCRYPT_ROUNDS);
            await client.query(`UPDATE nolbir_flutter.users SET password_hash = $1 WHERE id = $2`, [hash, t.user_id]);
            await client.query(
                `UPDATE nolbir_flutter.password_reset_tokens
                    SET used_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`, [t.id]
            );
            await client.query(
                `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, 1::smallint, NULL, NULL)`, [t.user_id]
            );
            await client.query('COMMIT');

            if (fastify.cache?.session) {
                await fastify.cache.session.revokeAllForUser(t.user_id).catch(() => { });
            }
            fastify.log.info({ userId: t.user_id, ipAddress }, '🔐 Şifre sıfırlandı');
            return { reset: true, user_id: t.user_id };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ---- PIN SET / CHANGE / FORGOT / RESET ----
    async function setPin({ userId, pin, currentPassword }) {
        if (!pin || !/^\d{4,8}$/.test(String(pin))) {
            throw Object.assign(new Error('PIN 4-8 haneli sayı olmalı.'), { statusCode: 400, code: 'INVALID_PIN' });
        }
        if (!currentPassword) {
            throw Object.assign(new Error('PIN oluşturmak için mevcut şifre gerekli.'), { statusCode: 400 });
        }
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, password_hash, digital_pin, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [userId]
            );
            const u = rows[0];
            if (!u) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u.is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            if (u.digital_pin) {
                throw Object.assign(new Error('PIN zaten tanımlı. Değiştirmek için pin/change kullanın.'),
                    { statusCode: 409, code: 'PIN_ALREADY_SET' });
            }
            if (!u.password_hash) {
                throw Object.assign(new Error('Şifre tanımlı değil.'), { statusCode: 409, code: 'NO_PASSWORD' });
            }
            const ok = await bcrypt.compare(currentPassword, u.password_hash);
            if (!ok) throw Object.assign(new Error('Şifre hatalı.'), { statusCode: 401, code: 'INVALID_PASSWORD' });

            const pinHash = await bcrypt.hash(String(pin), BCRYPT_ROUNDS);
            await client.query(`UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`, [pinHash, userId]);
            await client.query('COMMIT');
            return { pin_set: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function changePin({ userId, currentPin, newPin }) {
        if (!currentPin || !newPin) {
            throw Object.assign(new Error('Mevcut ve yeni PIN zorunlu.'), { statusCode: 400 });
        }
        if (!/^\d{4,8}$/.test(String(newPin))) {
            throw Object.assign(new Error('Yeni PIN 4-8 haneli sayı olmalı.'), { statusCode: 400, code: 'INVALID_PIN' });
        }
        if (currentPin === newPin) {
            throw Object.assign(new Error('Yeni PIN mevcut PIN ile aynı olamaz.'), { statusCode: 400, code: 'SAME_PIN' });
        }
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, digital_pin, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [userId]
            );
            const u = rows[0];
            if (!u) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u.is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            if (!u.digital_pin) {
                throw Object.assign(new Error('PIN tanımlı değil. Önce pin/set ile oluşturun.'), { statusCode: 409, code: 'PIN_NOT_SET' });
            }
            const ok = await bcrypt.compare(String(currentPin), u.digital_pin);
            if (!ok) throw Object.assign(new Error('Mevcut PIN hatalı.'), { statusCode: 401, code: 'INVALID_CURRENT_PIN' });

            const pinHash = await bcrypt.hash(String(newPin), BCRYPT_ROUNDS);
            await client.query(`UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`, [pinHash, userId]);
            await client.query('COMMIT');
            return { pin_changed: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function forgotPin({ userId, ipAddress }) {
        const { rows } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
        const user = rows[0];
        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = hashToken(token);

        await pg().query(
            `UPDATE nolbir_flutter.pin_reset_tokens SET used_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND used_at IS NULL`, [user.id]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.pin_reset_tokens (user_id, token_hash, ip_address)
             VALUES ($1, $2, $3)`, [user.id, tokenHash, ipAddress || null]
        );
        fastify.log.info({ userId: user.id, email: user.email, token }, '📧 PIN sıfırlama token');
        const out = { sent: true };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    async function resetPin({ token, newPin, ipAddress }) {
        if (!token || !newPin) {
            throw Object.assign(new Error('Token ve yeni PIN zorunlu.'), { statusCode: 400 });
        }
        if (!/^\d{4,8}$/.test(String(newPin))) {
            throw Object.assign(new Error('Yeni PIN 4-8 haneli sayı olmalı.'), { statusCode: 400, code: 'INVALID_PIN' });
        }
        const tokenHash = hashToken(token);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, expires_at, used_at, attempts
                   FROM nolbir_flutter.pin_reset_tokens
                  WHERE token_hash = $1 FOR UPDATE`, [tokenHash]
            );
            const t = rows[0];
            if (!t) throw Object.assign(new Error('PIN sıfırlama bağlantısı geçersiz.'), { statusCode: 400, code: 'INVALID_TOKEN' });
            if (t.used_at) throw Object.assign(new Error('Bu bağlantı zaten kullanıldı.'), { statusCode: 409, code: 'TOKEN_USED' });
            if (new Date(t.expires_at) < new Date()) {
                throw Object.assign(new Error('Bağlantının süresi dolmuş.'), { statusCode: 400, code: 'TOKEN_EXPIRED' });
            }
            if (t.attempts >= 5) {
                throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });
            }
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [t.user_id]
            );
            if (!u[0] || !u[0].is_active) {
                throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            }
            const pinHash = await bcrypt.hash(String(newPin), BCRYPT_ROUNDS);
            await client.query(`UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`, [pinHash, t.user_id]);
            await client.query(
                `UPDATE nolbir_flutter.pin_reset_tokens
                    SET used_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`, [t.id]
            );
            await client.query('COMMIT');
            fastify.log.info({ userId: t.user_id, ipAddress }, '🔐 PIN sıfırlandı');
            return { reset: true, user_id: t.user_id };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    return { changePassword, forgotPassword, resetPassword, setPin, changePin, forgotPin, resetPin };
}

module.exports = passwordService;