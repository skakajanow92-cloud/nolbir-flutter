// src/routes/auth_routes.js
const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function parseMultipart(req) {
    const files = {};
    const fields = {};
    if (!req.isMultipart || !req.isMultipart()) {
        throw Object.assign(new Error('multipart/form-data gerekli.'), { statusCode: 415, code: 'NOT_MULTIPART' });
    }
    for await (const part of req.parts()) {
        if (part.type === 'file') {
            const buffer = await part.toBuffer();
            files[part.fieldname] = {
                buffer, mimetype: part.mimetype,
                fileName: part.filename, size: buffer.length,
            };
        } else {
            fields[part.fieldname] = String(part.value);
        }
    }
    return { files, fields };
}

async function authRoutes(fastify) {
    const svc = authService(fastify);

    // ------------------------------------------------------------
    // POST /api/v1/auth/register
    // ------------------------------------------------------------
    fastify.post('/api/v1/auth/register', {
        schema: {
            body: {
                type: 'object',
                required: ['email', 'password'],
                properties: {
                    email: { type: 'string', format: 'email' },
                    password: { type: 'string', minLength: 8 },
                    user_name: { type: 'string', minLength: 3, maxLength: 20 },
                    full_name: { type: 'string', maxLength: 100 },
                    phone_no: { type: 'string', minLength: 7, maxLength: 20 },
                    birth_date: { type: 'string' },
                    gender: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.register(req.body);
            return sendResponse(reply, {
                statusCode: 201,
                message: 'Kayıt başarılı',
                data: { user: out.user, token: out.session.token, session: out.session },
            });
        } catch (err) {
            req.log.error({ err: err.message, code: err.code }, 'register error');
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message || 'Kayıt başarısız',
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ------------------------------------------------------------
    // POST /api/v1/auth/login
    // ------------------------------------------------------------
    fastify.post('/api/v1/auth/login', {
        schema: {
            body: {
                type: 'object',
                required: ['email', 'password'],
                properties: {
                    email: { type: 'string', format: 'email' },
                    password: { type: 'string', minLength: 1 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.login({
                ...req.body,
                deviceInfo: req.headers['user-agent'] || null,
                ipAddress: req.ip,
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: 'Giriş başarılı',
                data: { user: out.user, token: out.session.token, session: out.session },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ------------------------------------------------------------
    // POST /api/v1/auth/logout
    // ------------------------------------------------------------
    fastify.post('/api/v1/auth/logout', {
        preHandler: svc.authenticate,
    }, async (req, reply) => {
        try {
            const out = await svc.logout({ jti: req.jti });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.revoked ? 'Çıkış yapıldı' : 'Oturum zaten kapalı',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
            });
        }
    });

    // ------------------------------------------------------------
    // POST /api/v1/auth/logout-all
    // ------------------------------------------------------------
    fastify.post('/api/v1/auth/logout-all', {
        preHandler: svc.authenticate,
    }, async (req, reply) => {
        try {
            const out = await svc.logoutAll({ userId: req.userId, currentJti: req.jti });
            return sendResponse(reply, {
                statusCode: 200,
                message: `${out.revoked_count} oturum kapatıldı`,
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ------------------------------------------------------------
    // GET /api/v1/auth/me
    // ------------------------------------------------------------
    fastify.get('/api/v1/auth/me', {
        preHandler: svc.authenticate,
    }, async (req, reply) => {
        try {
            const out = await svc.me({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ------------------------------------------------------------
    // GET /api/v1/auth/sessions
    // ------------------------------------------------------------
    fastify.get('/api/v1/auth/sessions', {
        preHandler: svc.authenticate,
    }, async (req, reply) => {
        try {
            const out = await svc.listSessions({ userId: req.userId, currentJti: req.jti });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    // ------------------------------------------------------------
    // POST /api/v1/wallets — kullanıcının cüzdanını açar (idempotent)
    // ------------------------------------------------------------
    fastify.post('/api/v1/wallets', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                properties: {
                    currency_code: { type: 'integer', minimum: 0 },
                    wallet_type: { type: 'integer', enum: [0, 2] }, // 0=USER, 2=WORKER
                },
            },
        },
    }, async (req, reply) => {
        try {
            const wallet = await svc.ensureWallet({
                userId: req.userId,
                currencyCode: req.body?.currency_code,
                walletType: req.body?.wallet_type ?? 0,
            });
            return sendResponse(reply, {
                statusCode: 200,
                message: 'Cüzdan hazır',
                data: { wallet },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ------------------------------------------------------------
    // GET /api/v1/wallets — kullanıcının cüzdanları
    // ------------------------------------------------------------
    fastify.get('/api/v1/wallets', {
        preHandler: svc.authenticate,
    }, async (req, reply) => {
        try {
            const { rows } = await fastify.pg.query(
                `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
         FROM nolbir_flutter.wallets
        WHERE user_id = $1 AND wallet_status <> 2
        ORDER BY currency, wallet_type`,
                [req.userId]
            );
            return sendResponse(reply, {
                statusCode: 200,
                message: 'OK',
                data: {
                    wallets: rows.map((w) => ({
                        id: w.id,
                        wallet_number: w.wallet_number,
                        wallet_type: Number(w.wallet_type),
                        currency: Number(w.currency),
                        balance: String(w.balance),
                        wallet_status: Number(w.wallet_status),
                        created_at: w.created_at,
                    })),
                },
            });
        } catch (err) {
            return sendResponse(reply, { statusCode: 500, message: err.message });
        }
    });

    // POST /api/v1/auth/email/request  — yeni A1 token üret (mevcut email'i yeniden gönder)
    fastify.post('/api/v1/auth/email/request', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const out = await svc.requestEmailVerification({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'Doğrulama bağlantısı oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/auth/email/verify  — token'ı doğrula (trigger A1'i açar)
    fastify.post('/api/v1/auth/email/verify', {
        schema: {
            body: {
                type: 'object',
                required: ['token'],
                properties: { token: { type: 'string', minLength: 32, maxLength: 128 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.verifyEmail({ token: req.body.token });
            return sendResponse(reply, { statusCode: 200, message: 'E-posta doğrulandı.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/auth/phone/request  — A2 için SMS kodu üret (test: response'da code)
    fastify.post('/api/v1/auth/phone/request', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const out = await svc.requestPhoneVerification({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'SMS kodu gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message, error: err.code ? { code: err.code } : undefined });
        }
    });

    // POST /api/v1/auth/phone/verify  — kodu doğrula (trigger A2'yi açar)
    fastify.post('/api/v1/auth/phone/verify', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const isProduction = process.env.NODE_ENV === 'production';

            // Production'da code zorunlu, development'ta opsiyonel (boş olmasın yeter)
            const code = req.body?.code;

            if (isProduction && !code) {
                return sendResponse(reply, {
                    statusCode: 400,
                    message: 'Kod gerekli.',
                    error: { code: 'CODE_REQUIRED' },
                });
            }
            if (!isProduction && (code === undefined || code === null || String(code).trim() === '')) {
                return sendResponse(reply, {
                    statusCode: 400,
                    message: 'Kod alanı boş olamaz (development modunda herhangi bir sayı geçerli).',
                    error: { code: 'CODE_REQUIRED' },
                });
            }

            const out = await svc.verifyPhone({ userId: req.userId, code });
            return sendResponse(reply, {
                statusCode: 200,
                message: 'Telefon doğrulandı.',
                data: out,
            });
        } catch (err) {
            fastify.log.error({ err: err.message, code: err.code, stack: err.stack }, '🔴 /auth/phone/verify route hatası');
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/auth/verification/b1
    fastify.post('/api/v1/auth/verification/b1', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const out = await svc.requestB1Verification({ userId: req.userId, files, fields });
            return sendResponse(reply, {
                statusCode: 201,
                message: 'B1 doğrulama başvurunuz alındı, incelenecek.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/auth/verification/b2
    fastify.post('/api/v1/auth/verification/b2', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const out = await svc.requestB2Verification({ userId: req.userId, files, fields });
            return sendResponse(reply, {
                statusCode: 201,
                message: 'B2 doğrulama başvurunuz alındı, incelenecek.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // POST /api/v1/auth/verification/c1
    // C1 başvurusu açar (B1 + B2 ön koşul). Session planlama worker'ın işi.
    fastify.post('/api/v1/auth/verification/c1', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            // JSON veya multipart olabilir; multipart ise sadece note alanı
            let fields = {};
            if (req.isMultipart && req.isMultipart()) {
                const { fields: f } = await parseMultipart(req);
                fields = f;
            } else {
                fields = req.body || {};
            }
            const out = await svc.requestC1Verification({ userId: req.userId, fields });
            return sendResponse(reply, {
                statusCode: 201,
                message: out.message || 'C1 başvurunuz alındı.',
                data: out,
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500,
                message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // ŞİFRE
    // ============================================================
    fastify.post('/api/v1/auth/password/change', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['current_password', 'new_password'],
                properties: {
                    current_password: { type: 'string', minLength: 1 },
                    new_password: { type: 'string', minLength: 8, maxLength: 100 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.changePassword({
                userId: req.userId,
                currentPassword: req.body.current_password,
                newPassword: req.body.new_password,
                currentJti: req.jti,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Şifre değiştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.post('/api/v1/auth/password/forgot', {
        schema: {
            body: {
                type: 'object',
                required: ['email'],
                properties: { email: { type: 'string', format: 'email' } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.forgotPassword({ email: req.body.email, ipAddress: req.ip });
            return sendResponse(reply, { statusCode: 200, message: out.message, data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.post('/api/v1/auth/password/reset', {
        schema: {
            body: {
                type: 'object',
                required: ['token', 'new_password'],
                properties: {
                    token: { type: 'string', minLength: 32, maxLength: 128 },
                    new_password: { type: 'string', minLength: 8, maxLength: 100 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.resetPassword({
                token: req.body.token, newPassword: req.body.new_password, ipAddress: req.ip,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Şifre sıfırlandı, tüm oturumlar kapatıldı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // PIN
    // ============================================================
    fastify.post('/api/v1/auth/pin/set', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['pin', 'current_password'],
                properties: {
                    pin: { type: 'string', pattern: '^\\d{4,8}$' },
                    current_password: { type: 'string', minLength: 1 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.setPin({
                userId: req.userId, pin: req.body.pin, currentPassword: req.body.current_password,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN oluşturuldu.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.post('/api/v1/auth/pin/change', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['current_pin', 'new_pin'],
                properties: {
                    current_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                    new_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.changePin({
                userId: req.userId, currentPin: req.body.current_pin, newPin: req.body.new_pin,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN değiştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.post('/api/v1/auth/pin/forgot', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const out = await svc.forgotPin({ userId: req.userId, ipAddress: req.ip });
            return sendResponse(reply, { statusCode: 200, message: 'PIN sıfırlama bağlantısı e-postanıza gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });

    fastify.post('/api/v1/auth/pin/reset', {
        schema: {
            body: {
                type: 'object',
                required: ['token', 'new_pin'],
                properties: {
                    token: { type: 'string', minLength: 32, maxLength: 128 },
                    new_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.resetPin({
                token: req.body.token, newPin: req.body.new_pin, ipAddress: req.ip,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN sıfırlandı.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // PROFİL GÜNCELLEME (user_name DEĞİŞMEZ)
    // ============================================================
    fastify.patch('/api/v1/auth/profile', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const out = await svc.updateProfile({ userId: req.userId, fields: req.body || {} });
            return sendResponse(reply, { statusCode: 200, message: 'Profil güncellendi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code, details: err.details } : undefined,
            });
        }
    });

    // ============================================================
    // EMAIL DEĞİŞİMİ
    // ============================================================
    fastify.post('/api/v1/auth/email/change', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['new_email'],
                properties: { new_email: { type: 'string', format: 'email' } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.requestEmailChange({ userId: req.userId, newEmail: req.body.new_email });
            return sendResponse(reply, { statusCode: 200, message: 'Yeni e-postanıza doğrulama bağlantısı gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.post('/api/v1/auth/email/change/confirm', {
        schema: {
            body: {
                type: 'object',
                required: ['token'],
                properties: { token: { type: 'string', minLength: 32, maxLength: 128 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.confirmEmailChange({ token: req.body.token });
            return sendResponse(reply, { statusCode: 200, message: 'E-posta değiştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // TELEFON DEĞİŞİMİ
    // ============================================================
    fastify.post('/api/v1/auth/phone/change', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['new_phone'],
                properties: { new_phone: { type: 'string', minLength: 7, maxLength: 20 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.requestPhoneChange({ userId: req.userId, newPhone: req.body.new_phone });
            return sendResponse(reply, { statusCode: 200, message: 'Yeni telefonunuza SMS kodu gönderildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    fastify.post('/api/v1/auth/phone/change/confirm', {
        preHandler: svc.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['code'],
                properties: { code: { type: 'string', minLength: 4, maxLength: 10 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await svc.confirmPhoneChange({ userId: req.userId, code: req.body.code });
            return sendResponse(reply, { statusCode: 200, message: 'Telefon değiştirildi.', data: out });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // GET /api/v1/auth/verification/me
    fastify.get('/api/v1/auth/verification/me', { preHandler: svc.authenticate }, async (req, reply) => {
        try {
            const out = await svc.getMyVerifications({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) {
            return sendResponse(reply, { statusCode: err.statusCode || 500, message: err.message });
        }
    });
}

module.exports = authRoutes;