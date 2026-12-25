// src/services/auth_service.js
//
// Kimlik + oturum servisi. Profil cevabı profile_service.buildProfileResponse'dan gelir.
// A1 register içinde açılır (pending_registrations + email_code).
// Oturum: PG (auth_sessions) + Redis (fastify.cache.session) — JWT {sub, jti, sid}.

const bcrypt = require('bcrypt');
const crypto = require('crypto');
const { randomUUID } = crypto;

const BCRYPT_ROUNDS = 12;
const DEFAULT_CURRENCY = Number(process.env.DEFAULT_CURRENCY_CODE || 0);

const PG_ERROR_MAP = {
    '23505': { status: 409, code: 'CONFLICT', message: 'Bu bilgi zaten kayıtlı (email, telefon veya kullanıcı adı).' },
    '23514': { status: 400, code: 'CHECK_FAIL', message: 'Girilen veri bir doğrulama kuralını ihlal ediyor.' },
    '23503': { status: 400, code: 'FK_FAIL', message: 'Referans verilen kayıt bulunamadı.' },
    '23502': { status: 400, code: 'NOT_NULL', message: 'Zorunlu bir alan eksik.' },
};
function mapPgError(err) {
    if (!err || !err.code) return null;
    const m = PG_ERROR_MAP[err.code];
    return m ? Object.assign(new Error(m.message), { statusCode: m.status, code: m.code, cause: err }) : null;
}

function authService(fastify) {
    const pg = () => fastify.pg;
    const enums = () => fastify.enums;
    const profileSvc = require('./profile_service')(fastify);
    const { buildProfileResponse } = profileSvc;

    const lowerEmail = (email) => String(email || '').trim().toLowerCase();
    const hashToken = (t) => crypto.createHash('sha256').update(String(t)).digest('hex');
    const genCode = () => String(Math.floor(100000 + Math.random() * 900000));

    // ============================================================
    // OTURUM OLUŞTUR — PG + Redis + JWT
    // ============================================================
    async function createSession({ userId, deviceInfo, ipAddress, ttlDays = 30 }) {
        const jti = randomUUID();
        const expiresAt = new Date(Date.now() + ttlDays * 24 * 3600 * 1000);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_record_auth_session($1, $2::uuid, $3, $4, $5) AS session_id`,
                [userId, jti, deviceInfo || null, ipAddress || null, expiresAt]
            );
            const sid = rows[0].session_id;
            await client.query('COMMIT');

            // Redis'e hemen yaz — middleware worker gecikmesini beklemesin
            if (fastify.cache?.session) {
                await fastify.cache.session.put({
                    id: sid, user_id: userId, token_jti: jti,
                    device_info: deviceInfo || null, ip_address: ipAddress || null,
                    issued_at: new Date().toISOString(), expires_at: expiresAt.toISOString(),
                    last_seen_at: new Date().toISOString(), is_active: true,
                }).catch((e) => fastify.log.warn({ err: e.message, sid }, 'Redis session.put başarısız (worker yazacak)'));
            }

            const token = fastify.jwt.sign(
                { sub: userId, jti, sid },
                { expiresIn: `${ttlDays}d` }
            );
            return { token, jti, sid, session_id: sid, expires_at: expiresAt.toISOString() };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // CÜZDAN AÇ/GETİR
    // ============================================================
    async function ensureWallet({ userId, currencyCode = DEFAULT_CURRENCY, walletType = 0 }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1, $2::smallint, $3::smallint) AS wallet_id`,
                [userId, walletType, currencyCode]
            );
            const { rows: w } = await client.query(
                `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
                   FROM nolbir_flutter.wallets WHERE id = $1`,
                [rows[0].wallet_id]
            );
            await client.query('COMMIT');
            const x = w[0];
            return {
                id: x.id, wallet_number: x.wallet_number,
                wallet_type: enums().toLabel('wallet_type', x.wallet_type),
                currency: Number(x.currency),
                currency_code: enums().toLabel('currency_code', x.currency),
                balance: String(x.balance),
                wallet_status: enums().toLabel('wallet_status', x.wallet_status),
                created_at: x.created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // KAYIT — ADIM 1: E-POSTA KODU İSTE
    // ============================================================
    // Kullanıcı email'ini yazar; kod email'e gider (dev'de response'da).
    // Aynı email için eski bekleyen kodlar iptal edilir.
    async function requestRegistrationCode({ email, ipAddress }) {
        if (!email) throw Object.assign(new Error('E-posta zorunlu.'), { statusCode: 400 });
        const normalized = lowerEmail(email);
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalized)) {
            throw Object.assign(new Error('Geçersiz e-posta.'), { statusCode: 400, code: 'INVALID_EMAIL' });
        }

        // Email zaten kayıtlı mı?
        const { rows: clash } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.users WHERE lower(email) = $1 LIMIT 1`, [normalized]
        );
        if (clash[0]) {
            throw Object.assign(new Error('Bu e-posta zaten kayıtlı.'), { statusCode: 409, code: 'EMAIL_TAKEN' });
        }

        const code = genCode();
        const codeHash = hashToken(code);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            // Aynı email için eski bekleyenleri iptal et
            await client.query(
                `SELECT nolbir_flutter.fn_cleanup_pending_registrations($1)`, [normalized]
            );
            await client.query(
                `INSERT INTO nolbir_flutter.pending_registrations (email, code_hash, user_data, ip_address)
                 VALUES ($1, $2, '{}'::jsonb, $3)`,
                [normalized, codeHash, ipAddress || null]
            );
            await client.query('COMMIT');
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }

        fastify.log.info({ email: normalized, code }, '📧 Kayıt doğrulama kodu');
        const out = { sent: true, email: normalized };
        if (process.env.NODE_ENV !== 'production') out.code = code;   // dev/test
        return out;
    }

    // ============================================================
    // KAYIT — ADIM 2: KOD + DİĞER ALANLAR → users + A1 + wallet + session
    // ============================================================
    async function register({ email, code, password, user_name, full_name, phone_no, birth_date, gender, currencyCode, deviceInfo, ipAddress }) {
        if (!email || !code || !password) {
            throw Object.assign(new Error('E-posta, kod ve parola zorunlu.'), { statusCode: 400 });
        }
        if (String(password).length < 8) {
            throw Object.assign(new Error('Parola en az 8 karakter olmalı.'), { statusCode: 400, code: 'WEAK_PASSWORD' });
        }
        const isProduction = process.env.NODE_ENV === 'production';
        // Development: sadece "kod boş değil" kontrolü — gerçek kod karşılaştırması yok
        if (!isProduction && (code === undefined || code === null || String(code).trim() === '')) {
            throw Object.assign(new Error('Kod alanı boş olamaz.'), { statusCode: 400, code: 'CODE_REQUIRED' });
        }
        const normalized = lowerEmail(email);
        const codeHash = hashToken(code);
        const hash = await bcrypt.hash(password, BCRYPT_ROUNDS);
        const cur = Number(currencyCode ?? DEFAULT_CURRENCY);
        const normalizedPhone = phone_no && String(phone_no).trim() !== '' ? String(phone_no).trim() : null;
        // gender: label veya smallint kabul et
        let genderVal = null;
        if (gender !== undefined && gender !== null && gender !== '') {
            genderVal = typeof gender === 'string' && isNaN(Number(gender))
                ? enums().toValue('gender', gender)
                : Number(gender);
        }

        const client = await pg().connect();
        let userRow, wallet;
        try {
            await client.query('BEGIN');

            // 1) pending_registrations satırını kilitle ve doğrula
            const { rows: pr } = await client.query(
                `SELECT id, email, code_hash, expires_at, attempts, verified_at
                   FROM nolbir_flutter.pending_registrations
                  WHERE lower(email) = $1 AND verified_at IS NULL
                  ORDER BY created_at DESC LIMIT 1 FOR UPDATE`,
                [normalized]
            );
            const p = pr[0];
            if (!p) throw Object.assign(new Error('Doğrulama kodu bulunamadı. Lütfen yeni kod isteyin.'), { statusCode: 400, code: 'CODE_NOT_FOUND' });
            if (p.verified_at) throw Object.assign(new Error('Bu kod zaten kullanıldı.'), { statusCode: 409, code: 'CODE_USED' });
            if (new Date(p.expires_at) < new Date()) {
                throw Object.assign(new Error('Doğrulama kodunun süresi dolmuş.'), { statusCode: 400, code: 'CODE_EXPIRED' });
            }
            if (p.attempts >= 5) {
                throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });
            }
            if (p.code_hash !== codeHash && isProduction) {
                await client.query(
                    `UPDATE nolbir_flutter.pending_registrations
                        SET attempts = attempts + 1 WHERE id = $1`, [p.id]
                );
                await client.query('COMMIT');
                throw Object.assign(new Error('Doğrulama kodu hatalı.'), { statusCode: 400, code: 'INVALID_CODE' });
            }

            // 2) users insert
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.users
                    (email, password_hash, user_name, full_name, phone_no, birth_date, gender, is_active)
                 VALUES ($1, $2, $3, $4, $5, $6, $7, true)
                 RETURNING id, email, user_name, full_name, is_active, created_at`,
                [normalized, hash, user_name || null, full_name || null, normalizedPhone,
                    birth_date || null, genderVal]
            );
            userRow = rows[0];

            // 3) A1 (level 0) otomatik aç — register içinde
            await client.query(
                `INSERT INTO nolbir_flutter.user_verification_levels
                    (user_id, verification_level, level_status, verified_at)
                 VALUES ($1, 0, 0, CURRENT_TIMESTAMP)
                 ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
                [userRow.id]
            );

            // 4) pending_registrations.verified_at = now
            await client.query(
                `UPDATE nolbir_flutter.pending_registrations
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1 WHERE id = $1`,
                [p.id]
            );

            // 5) Cüzdan aç (aynı transaction)
            const { rows: wid } = await client.query(
                `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1, 0::smallint, $2::smallint) AS wallet_id`,
                [userRow.id, cur]
            );
            const { rows: w } = await client.query(
                `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
                   FROM nolbir_flutter.wallets WHERE id = $1`,
                [wid[0].wallet_id]
            );
            wallet = w[0];

            await client.query('COMMIT');
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            const m = mapPgError(err);
            if (m) throw m;
            if (/Para birimi/.test(err.message)) {
                throw Object.assign(new Error(err.message), { statusCode: 400, code: 'CURRENCY_NOT_READY' });
            }
            throw err;
        } finally {
            client.release();
        }

        const session = await createSession({
            userId: userRow.id, deviceInfo: deviceInfo || 'register-flow', ipAddress: ipAddress || null,
        });
        const profile = await buildProfileResponse(userRow.id);
        return { ...profile, token: session.token, session };
    }

    // ============================================================
    // GİRİŞ — identifier (email veya phone) + password
    // ============================================================
    async function login({ identifier, password, deviceInfo, ipAddress }) {
        fastify.log.info({ identifier }, '🔍 login başladı');
        if (!identifier || !password) {
            throw Object.assign(new Error('Kimlik ve parola zorunlu.'), { statusCode: 400 });
        }
        const ident = String(identifier).trim();
        const normalizedEmail = lowerEmail(ident);

        let rows;
        try {
            ({ rows } = await pg().query(
                `SELECT id, email, user_name, full_name, is_active, password_hash
               FROM nolbir_flutter.users
              WHERE lower(email) = $1 OR phone_no = $2
              LIMIT 1`,
                [normalizedEmail, ident]
            ));
        } catch (e) {
            fastify.log.error({ err: e.message, code: e.code }, '🔴 users sorgusu hatası');
            throw e;
        }
        fastify.log.info({ found: rows.length > 0 }, '🟢 users sorgusu OK');

        const row = rows[0];
        const DUMMY_BCRYPT_HASH = '$2b$12$' + 'x'.repeat(53);
        const ok = row && row.password_hash
            ? await bcrypt.compare(password, row.password_hash)
            : (await bcrypt.compare(password, DUMMY_BCRYPT_HASH), false);
        fastify.log.info({ ok }, '🟢 bcrypt OK');

        if (!row || !ok) {
            throw Object.assign(new Error('Kimlik veya parola hatalı.'), { statusCode: 401, code: 'INVALID_CREDENTIALS' });
        }
        if (!row.is_active) {
            throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403, code: 'USER_INACTIVE' });
        }

        let session;
        try {
            session = await createSession({ userId: row.id, deviceInfo, ipAddress, ttlDays: 30 });
        } catch (e) {
            fastify.log.error({ err: e.message, code: e.code, stack: e.stack }, '🔴 createSession hatası');
            throw e;
        }
        fastify.log.info({ sid: session.sid }, '🟢 createSession OK');

        let profile;
        try {
            profile = await buildProfileResponse(row.id);
        } catch (e) {
            fastify.log.error({ err: e.message, code: e.code, stack: e.stack }, '🔴 buildProfileResponse hatası');
            throw e;
        }
        fastify.log.info('🟢 buildProfileResponse OK');
        return { ...profile, token: session.token, session };
    }

    // ============================================================
    // ÇIKIŞ
    // ============================================================
    async function logout({ jti, sid, userId }) {
        if (!jti) throw Object.assign(new Error('jti yok.'), { statusCode: 400 });
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_revoke_session($1::uuid, $2::smallint, $3::integer) AS revoked`,
            [jti, 0, null]
        );
        if (fastify.cache?.session && sid) {
            await fastify.cache.session.revoke(sid, userId).catch(() => { });
        }
        return { revoked: rows[0].revoked };
    }

    async function logoutAll({ userId, currentJti }) {
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, $2::smallint, $3::integer, $4::uuid) AS revoked_count`,
            [userId, 0, null, currentJti]
        );
        // Redis: kullanıcının tüm oturumlarını kapat (mevcut hariç — mevcut da PG'de kapatılmadı)
        if (fastify.cache?.session) {
            const sids = await fastify.cache.session.revokeAllForUser(userId).catch(() => []);
            // Mevcut oturumu geri koy (PG'de de kapatılmadı)
            if (sids.length > 0) {
                const { rows: cur } = await pg().query(
                    `SELECT id, user_id, token_jti, device_info, ip_address, issued_at, expires_at, last_seen_at, is_active
                       FROM nolbir_flutter.auth_sessions WHERE token_jti = $1 LIMIT 1`, [currentJti]
                );
                if (cur[0]) await fastify.cache.session.put(cur[0]).catch(() => { });
            }
        }
        return { revoked_count: Number(rows[0].revoked_count) };
    }

    // ============================================================
    // JWT MIDDLEWARE — Redis tabanlı
    // ============================================================
    // 1) JWT imza doğrulaması
    // 2) Redis'te oturum geçerli mi (sess:{sid} → tokenJti eşleşmesi + isActive)
    // 3) last_seen_at: PG fn_touch_auth_session + Redis session.touch (60 sn'de bir)
    const TOUCH_INTERVAL_MS = 60 * 1000;
    async function authenticate(request, reply) {
        if (request.method === 'OPTIONS') {
            return reply.code(204).send();   // preflight başarılı, boş dön
        }
        let payload;
        try {
            payload = await request.jwtVerify();
        } catch {
            return reply.code(401).send({ error: 'Yetkisiz', code: 'INVALID_TOKEN' });
        }
        if (!payload.jti || !payload.sub || !payload.sid) {
            return reply.code(401).send({ error: 'Geçersiz token', code: 'INVALID_TOKEN' });
        }

        // Redis: oturum geçerli mi?
        const sess = fastify.cache?.session
            ? await fastify.cache.session.validate(payload.sid, payload.jti)
            : null;
        if (!sess) {
            return reply.code(401).send({ error: 'Oturum sona ermiş', code: 'SESSION_INVALID' });
        }

        // last_seen_at güncelle (her istekte değil, 60 sn'de bir)
        try {
            const now = Date.now();
            const last = request.raw?.socket?.lastTouchAt || 0;
            if (now - last > TOUCH_INTERVAL_MS) {
                request.raw.socket.lastTouchAt = now;
                await pg().query(`SELECT nolbir_flutter.fn_touch_auth_session($1::uuid, 60) AS ok`, [payload.jti]).catch(() => { });
                await fastify.cache.session.touch(payload.sid).catch(() => { });
            }
        } catch (e) {
            fastify.log.warn({ err: e.message }, 'touch başarısız');
        }

        request.userId = payload.sub;
        request.jti = payload.jti;
        request.sid = payload.sid;
        request.authPayload = payload;
    }

    // ============================================================
    // /me — kapsamlı profil
    // ============================================================
    async function me({ userId }) {
        return buildProfileResponse(userId);
    }

    // ============================================================
    // OTURUMLARI LİSTELE
    // ============================================================
    async function listSessions({ userId, currentJti }) {
        const { rows } = await pg().query(
            `SELECT id, token_jti, device_info, ip_address, issued_at, expires_at, last_seen_at
               FROM nolbir_flutter.auth_sessions
              WHERE user_id = $1 AND is_active AND expires_at > CURRENT_TIMESTAMP
              ORDER BY last_seen_at DESC NULLS LAST`,
            [userId]
        );
        return {
            sessions: rows.map((r) => ({
                id: r.id,
                device_info: r.device_info,
                ip_address: r.ip_address,
                issued_at: r.issued_at,
                expires_at: r.expires_at,
                last_seen_at: r.last_seen_at,
                is_current: r.token_jti === currentJti,
            })),
        };
    }

    return {
        register, requestRegistrationCode,
        login, logout, logoutAll, authenticate, me,
        listSessions, createSession, ensureWallet,
    };
}

module.exports = authService;