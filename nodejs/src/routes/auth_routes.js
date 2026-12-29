// src/routes/auth_routes.js
const authService = require('../services/auth_service');
const passwordService = require('../services/password_service');
const verificationService = require('../services/verification_service');
const profileService = require('../services/profile_service');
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

function authPreHandler(auth) {
    return async (request, reply) => {
        if (request.method === 'OPTIONS') return;   // preflight'ı auth'a sokma
        return auth.authenticate(request, reply);
    };
}

function errReply(reply, err, fallback = 'İşlem başarısız') {
    return sendResponse(reply, {
        statusCode: err.statusCode || 500,
        message: err.message || fallback,
        error: err.code ? { code: err.code, details: err.details } : undefined,
    });
}

async function authRoutes(fastify) {
    const auth = authService(fastify);
    const pwd = passwordService(fastify);
    const ver = verificationService(fastify);
    const prof = profileService(fastify);

    // ============================================================
    // KAYIT — 2 ADIM
    // ============================================================
    fastify.post('/api/v1/auth/register/request-code', {
        schema: {
            body: {
                type: 'object', required: ['email'],
                properties: { email: { type: 'string', format: 'email' } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await auth.requestRegistrationCode({ email: req.body.email, ipAddress: req.ip });
            return sendResponse(reply, { statusCode: 200, message: 'Doğrulama kodu e-postanıza gönderildi.', data: out });
        } catch (err) {
            return errReply(reply, err, 'Kod gönderilemedi');
        }
    });

    fastify.post('/api/v1/auth/register', {
        schema: {
            body: {
                type: 'object', required: ['email', 'code', 'password'],
                properties: {
                    email: { type: 'string', format: 'email' },
                    code: { type: 'string', pattern: '^\\d{6}$' },
                    password: { type: 'string', minLength: 8, maxLength: 100 },
                    user_name: { type: 'string', minLength: 3, maxLength: 20 },
                    full_name: { type: 'string', maxLength: 100 },
                    phone_no: { type: 'string', minLength: 7, maxLength: 20 },
                    birth_date: { type: 'string' },
                    gender: { type: ['integer', 'string'] },
                    currency_code: { type: 'integer', minimum: 0 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await auth.register({
                ...req.body,
                deviceInfo: req.headers['user-agent'] || 'register-flow',
                ipAddress: req.ip,
            });
            return sendResponse(reply, {
                statusCode: 201, message: 'Kayıt başarılı',
                data: { user: out.user, token: out.token, session: out.session },
            });
        } catch (err) {
            return errReply(reply, err, 'Kayıt başarısız');
        }
    });

    // ============================================================
    // GİRİŞ
    // ============================================================
    fastify.post('/api/v1/auth/login', {
        schema: {
            body: {
                type: 'object', required: ['identifier', 'password'],
                properties: {
                    identifier: { type: 'string', minLength: 3, maxLength: 100 },
                    password: { type: 'string', minLength: 1 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await auth.login({
                ...req.body,
                deviceInfo: req.headers['user-agent'] || null,
                ipAddress: req.ip,
            });
            return sendResponse(reply, {
                statusCode: 200, message: 'Giriş başarılı',
                data: { user: out.user, token: out.token, session: out.session },
            });
        } catch (err) {
            return errReply(reply, err, 'Giriş başarısız');
        }
    });

    // ============================================================
    // ÇIKIŞ
    // ============================================================
    fastify.post('/api/v1/auth/logout', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await auth.logout({ jti: req.jti, sid: req.sid, userId: req.userId });
            return sendResponse(reply, {
                statusCode: 200,
                message: out.revoked ? 'Çıkış yapıldı' : 'Oturum zaten kapalı',
                data: out,
            });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/logout-all', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await auth.logoutAll({ userId: req.userId, currentJti: req.jti });
            return sendResponse(reply, { statusCode: 200, message: `${out.revoked_count} oturum kapatıldı`, data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // PROFİL
    // ============================================================
    fastify.get('/api/v1/auth/me', { preHandler: authPreHandler(auth) }, async (req, reply) => {
        try {
            const out = await auth.me({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.patch('/api/v1/auth/profile', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await prof.updateProfile({ userId: req.userId, fields: req.body || {} });
            return sendResponse(reply, { statusCode: 200, message: 'Profil güncellendi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.patch('/api/v1/auth/profile/extra', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await prof.updateProfileExtra({ userId: req.userId, fields: req.body || {} });
            return sendResponse(reply, { statusCode: 200, message: 'Profil bilgileri güncellendi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // OTURUMLAR
    // ============================================================
    fastify.get('/api/v1/auth/sessions', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await auth.listSessions({ userId: req.userId, currentJti: req.jti });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // CÜZDAN
    // ============================================================
    fastify.post('/api/v1/wallets', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object',
                properties: {
                    currency_code: { type: 'integer', minimum: 0 },
                    wallet_type: { type: 'integer', enum: [0, 2] },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const wallet = await auth.ensureWallet({
                userId: req.userId,
                currencyCode: req.body?.currency_code,
                walletType: req.body?.wallet_type ?? 0,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Cüzdan hazır', data: { wallet } });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.get('/api/v1/wallets', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const profile = await auth.me({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: { wallets: profile.user.wallets } });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // DOĞRULAMA — A2 (telefon)
    // ============================================================
    fastify.post('/api/v1/auth/phone/request', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object',
                required: ['phone_no'],
                properties: {
                    phone_no: { type: 'string', minLength: 7, maxLength: 20 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await ver.requestPhoneVerification({
                userId: req.userId,
                phoneNo: req.body.phone_no,   // 👈 body'den al
            });
            return sendResponse(reply, { statusCode: 200, message: 'SMS kodu gönderildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/phone/verify', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await ver.verifyPhone({ userId: req.userId, code: req.body?.code });
            return sendResponse(reply, { statusCode: 200, message: 'Telefon doğrulandı.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // DOĞRULAMA — B1 / B2 / C1
    // ============================================================
    fastify.post('/api/v1/auth/verification/b1', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const out = await ver.requestB1Verification({ userId: req.userId, files, fields });
            return sendResponse(reply, { statusCode: 201, message: 'B1 doğrulama başvurunuz alındı, incelenecek.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/verification/b2', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const { files, fields } = await parseMultipart(req);
            const out = await ver.requestB2Verification({ userId: req.userId, files, fields });
            return sendResponse(reply, { statusCode: 201, message: 'B2 doğrulama başvurunuz alındı, incelenecek.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/verification/c1', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            let fields = {};
            if (req.isMultipart && req.isMultipart()) {
                const { fields: f } = await parseMultipart(req);
                fields = f;
            } else {
                fields = req.body || {};
            }
            const out = await ver.requestC1Verification({ userId: req.userId, fields });
            return sendResponse(reply, { statusCode: 201, message: out.message || 'C1 başvurunuz alındı.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.get('/api/v1/auth/verification/me', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await ver.getMyVerifications({ userId: req.userId });
            return sendResponse(reply, { statusCode: 200, message: 'OK', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // ŞİFRE
    // ============================================================
    fastify.post('/api/v1/auth/password/change', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['current_password', 'new_password'],
                properties: {
                    current_password: { type: 'string', minLength: 1 },
                    new_password: { type: 'string', minLength: 8, maxLength: 100 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.changePassword({
                userId: req.userId,
                currentPassword: req.body.current_password,
                newPassword: req.body.new_password,
                currentJti: req.jti,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Şifre değiştirildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/password/forgot', {
        schema: {
            body: {
                type: 'object', required: ['email'],
                properties: { email: { type: 'string', format: 'email' } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.forgotPassword({ email: req.body.email, ipAddress: req.ip });
            return sendResponse(reply, { statusCode: 200, message: out.message, data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/password/reset', {
        schema: {
            body: {
                type: 'object', required: ['token', 'new_password'],
                properties: {
                    token: { type: 'string', minLength: 32, maxLength: 128 },
                    new_password: { type: 'string', minLength: 8, maxLength: 100 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.resetPassword({
                token: req.body.token, newPassword: req.body.new_password, ipAddress: req.ip,
            });
            return sendResponse(reply, { statusCode: 200, message: 'Şifre sıfırlandı, tüm oturumlar kapatıldı.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // PIN
    // ============================================================
    fastify.post('/api/v1/auth/pin/set', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['pin', 'current_password'],
                properties: {
                    pin: { type: 'string', pattern: '^\\d{4,8}$' },
                    current_password: { type: 'string', minLength: 1 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.setPin({
                userId: req.userId, pin: req.body.pin, currentPassword: req.body.current_password,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN oluşturuldu.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/pin/change', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['current_pin', 'new_pin'],
                properties: {
                    current_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                    new_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.changePin({
                userId: req.userId, currentPin: req.body.current_pin, newPin: req.body.new_pin,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN değiştirildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/pin/forgot', { preHandler: auth.authenticate }, async (req, reply) => {
        try {
            const out = await pwd.forgotPin({ userId: req.userId, ipAddress: req.ip });
            return sendResponse(reply, { statusCode: 200, message: 'PIN sıfırlama bağlantısı e-postanıza gönderildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/pin/reset', {
        schema: {
            body: {
                type: 'object', required: ['token', 'new_pin'],
                properties: {
                    token: { type: 'string', minLength: 32, maxLength: 128 },
                    new_pin: { type: 'string', pattern: '^\\d{4,8}$' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await pwd.resetPin({
                token: req.body.token, newPin: req.body.new_pin, ipAddress: req.ip,
            });
            return sendResponse(reply, { statusCode: 200, message: 'PIN sıfırlandı.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // E-POSTA DEĞİŞİMİ
    // ============================================================
    fastify.post('/api/v1/auth/email/change', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['new_email'],
                properties: { new_email: { type: 'string', format: 'email' } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await ver.requestEmailChange({ userId: req.userId, newEmail: req.body.new_email });
            return sendResponse(reply, { statusCode: 200, message: 'Yeni e-postanıza doğrulama bağlantısı gönderildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/email/change/confirm', {
        schema: {
            body: {
                type: 'object', required: ['token'],
                properties: { token: { type: 'string', minLength: 32, maxLength: 128 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await ver.confirmEmailChange({ token: req.body.token });
            return sendResponse(reply, { statusCode: 200, message: 'E-posta değiştirildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    // ============================================================
    // TELEFON DEĞİŞİMİ
    // ============================================================
    fastify.post('/api/v1/auth/phone/change', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['new_phone'],
                properties: { new_phone: { type: 'string', minLength: 7, maxLength: 20 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await ver.requestPhoneChange({ userId: req.userId, newPhone: req.body.new_phone });
            return sendResponse(reply, { statusCode: 200, message: 'Yeni telefonunuza SMS kodu gönderildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });

    fastify.post('/api/v1/auth/phone/change/confirm', {
        preHandler: auth.authenticate,
        schema: {
            body: {
                type: 'object', required: ['code'],
                properties: { code: { type: 'string', minLength: 4, maxLength: 10 } },
            },
        },
    }, async (req, reply) => {
        try {
            const out = await ver.confirmPhoneChange({ userId: req.userId, code: req.body.code });
            return sendResponse(reply, { statusCode: 200, message: 'Telefon değiştirildi.', data: out });
        } catch (err) { return errReply(reply, err); }
    });
}

module.exports = authRoutes;