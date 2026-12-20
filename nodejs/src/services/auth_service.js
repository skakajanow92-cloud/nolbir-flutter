// src/services/auth_service.js
//
// Kimlik doğrulama servisi — tüm Postgres çağrıları sp_/fn_ fonksiyonları üzerinden.
// Tablo UPDATE/INSERT'i doğrudan yazmıyoruz (02_functions.sql'deki trigger'lar bunu bekliyor).
//
// Kural: bcrypt hash'i users.password_hash'e yazılır, ama sync_outbox'a ASLA gitmez
// (fn_sync_excluded_columns bunu zaten hallediyor).

const bcrypt = require('bcrypt');
const crypto = require('crypto');
const { randomUUID } = crypto;

const BCRYPT_ROUNDS = 12;

const DEFAULT_CURRENCY = Number(process.env.DEFAULT_CURRENCY_CODE || 0);

// PG hata kodlarını HTTP'ye eşler
const PG_ERROR_MAP = {
    '23505': { status: 409, code: 'CONFLICT', message: 'Bu bilgi zaten kayıtlı (email, telefon veya kullanıcı adı).' },
    '23514': { status: 400, code: 'CHECK_FAIL', message: 'Girilen veri bir doğrulama kuralını ihlal ediyor.' },
    '23503': { status: 400, code: 'FK_FAIL', message: 'Referans verilen kayıt bulunamadı.' },
    '23502': { status: 400, code: 'NOT_NULL', message: 'Zorunlu bir alan eksik.' },
};

function mapPgError(err) {
    if (!err || !err.code) return null;
    const m = PG_ERROR_MAP[err.code];
    if (!m) return null;
    return m;
}

function authService(fastify) {
    const pg = () => fastify.pg;

    // ============================================================
    // YARDIMCILAR
    // ============================================================

    const lowerEmail = (email) => String(email || '').trim().toLowerCase();

    function normalizeUser(row) {
        if (!row) return null;
        return {
            id: row.id,
            email: row.email,
            user_name: row.user_name,
            full_name: row.full_name,
            phone_no: row.phone_no,
            is_active: row.is_active,
            created_at: row.created_at,
        };
    }

    // JWT üret + DB'de oturum aç — TEK transaction'da
    async function createSession({ userId, deviceInfo, ipAddress, ttlDays = 30 }) {
        const jti = randomUUID();
        const expiresAt = new Date(Date.now() + ttlDays * 24 * 3600 * 1000);

        // Önce DB'de oturumu aç, sonra JWT imzala (JWT'nin jti'si DB'de olmadan imzalanmamalı)
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_record_auth_session($1, $2::uuid, $3, $4, $5) AS session_id`,
                [userId, jti, deviceInfo || null, ipAddress || null, expiresAt]
            );
            await client.query('COMMIT');

            const token = fastify.jwt.sign(
                { sub: userId, jti },
                { expiresIn: `${ttlDays}d` }
            );

            return {
                token,
                jti,
                session_id: rows[0].session_id,
                expires_at: expiresAt.toISOString(),
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }


    // Kullanıcının belirtilen para biriminde cüzdanını getirir/açar.
    // fn_get_or_create_user_wallet zaten idempotent (varsa aynı id'yi döner).
    async function ensureWallet({ userId, currencyCode = DEFAULT_CURRENCY, walletType = 0 }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1, $2::smallint, $3::smallint) AS wallet_id`,
                [userId, walletType, currencyCode]
            );
            // Cüzdan bilgisini (bakiye vs.) aynı transaction'da oku
            const { rows: w } = await client.query(
                `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
         FROM nolbir_flutter.wallets
        WHERE id = $1`,
                [rows[0].wallet_id]
            );
            await client.query('COMMIT');
            return {
                id: w[0].id,
                wallet_number: w[0].wallet_number,
                wallet_type: Number(w[0].wallet_type),
                currency: Number(w[0].currency),
                balance: String(w[0].balance),  // NUMERIC → string (JS precision)
                wallet_status: Number(w[0].wallet_status),
                created_at: w[0].created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // KAYIT
    // ============================================================
    async function register({ email, password, user_name, full_name, phone_no, birth_date, gender, openWallet = true, currencyCode }) {
        if (!email || !password) throw Object.assign(new Error('E-posta ve parola zorunlu.'), { statusCode: 400 });
        if (password.length < 8) throw Object.assign(new Error('Parola en az 8 karakter olmalı.'), { statusCode: 400 });

        const normalizedEmail = lowerEmail(email);
        const hash = await bcrypt.hash(password, BCRYPT_ROUNDS);
        const cur = Number(currencyCode ?? DEFAULT_CURRENCY);
        const normalizedPhone = phone_no && String(phone_no).trim() !== ''
            ? String(phone_no).trim()
            : null;
        const client = await pg().connect();
        let userRow;
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.users
          (email, password_hash, user_name, full_name, phone_no, birth_date, gender, is_active)
       VALUES ($1, $2, $3, $4, $5, $6, $7, true)
       RETURNING id, email, user_name, full_name, is_active, created_at`,
                [
                    normalizedEmail, hash,
                    user_name || null,
                    full_name || null,
                    normalizedPhone,
                    birth_date || null,
                    gender == null ? null : Number(gender),
                ]
            );
            userRow = rows[0];

            // Cüzdanı aynı transaction'da aç (hata olursa user da geri alınır)
            let wallet = null;
            if (openWallet) {
                const { rows: wid } = await client.query(
                    `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1, 0::smallint, $2::smallint) AS wallet_id`,
                    [userRow.id, cur]
                );
                const { rows: w } = await client.query(
                    `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
           FROM nolbir_flutter.wallets WHERE id = $1`,
                    [wid[0].wallet_id]
                );
                wallet = {
                    id: w[0].id,
                    wallet_number: w[0].wallet_number,
                    wallet_type: Number(w[0].wallet_type),
                    currency: Number(w[0].currency),
                    balance: String(w[0].balance),
                    wallet_status: Number(w[0].wallet_status),
                    created_at: w[0].created_at,
                };
            }

            // ★ A1 EMAIL VERIFICATION OTOMATİK ★
            // Development/test: EMAIL_VERIFICATION_REQUIRED !== 'true' → doğrudan A1 aç
            // Production: EMAIL_VERIFICATION_REQUIRED === 'true' → email_verifications token üret,
            //             A1'i verifyEmail endpoint tetikler
            const emailVerificationRequired = process.env.EMAIL_VERIFICATION_REQUIRED === 'true';

            if (!emailVerificationRequired) {
                // Test/geliştirme: A1'i doğrudan aç + kullanıcıyı aktive et
                await client.query(
                    `INSERT INTO nolbir_flutter.user_verification_levels
                    (user_id, verification_level, level_status, verified_at)
                 VALUES ($1, 0, 0, CURRENT_TIMESTAMP)
                 ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
                    [userRow.id]
                );
                await client.query(
                    `UPDATE nolbir_flutter.users SET is_active = true WHERE id = $1`,
                    [userRow.id]
                );
                fastify.log.info({ userId: userRow.id, branch: 'auto-A1' }, '🟢 A1 doğrulaması otomatik açıldı');
            } else {
                // Production: email doğrulama token üret
                const emailToken = crypto.randomBytes(32).toString('hex');
                const emailTokenHash = crypto.createHash('sha256').update(emailToken).digest('hex');
                await client.query(
                    `INSERT INTO nolbir_flutter.email_verifications (user_id, email, token_hash)
                 VALUES ($1, $2, $3)`,
                    [userRow.id, normalizedEmail, emailTokenHash]
                );
                // Kullanıcı A1 doğrulanana kadar pasif
                await client.query(
                    `UPDATE nolbir_flutter.users SET is_active = false WHERE id = $1`,
                    [userRow.id]
                );
                // Production'da SMTP ile gönderilir; test'te log'a düş
                fastify.log.info({ userId: userRow.id, email: normalizedEmail, token: emailToken },
                    '📧 A1 email doğrulama token üretildi (verifyEmail ile onaylanacak)');
            }

            await client.query('COMMIT');

            const session = await createSession({
                userId: userRow.id, deviceInfo: 'register-flow', ipAddress: null,
            });
            return { user: normalizeUser(userRow), session, wallet };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            const m = mapPgError(err);
            if (m) throw Object.assign(new Error(m.message), { statusCode: m.status, code: m.code, cause: err });
            // supported_currencies doğrulamasından gelen özel mesajlar:
            if (/Para birimi/.test(err.message)) {
                throw Object.assign(new Error(err.message), { statusCode: 400, code: 'CURRENCY_NOT_READY' });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // GİRİŞ
    // ============================================================
    async function login({ email, password, deviceInfo, ipAddress }) {
        if (!email || !password) throw Object.assign(new Error('E-posta ve parola zorunlu.'), { statusCode: 400 });

        const normalizedEmail = lowerEmail(email);
        const { rows } = await pg().query(
            `SELECT id, email, user_name, full_name, is_active, password_hash
         FROM nolbir_flutter.users
        WHERE lower(email) = $1
        LIMIT 1`,
            [normalizedEmail]
        );

        // Kullanıcı yok / parola yok / yanlış → hep aynı mesaj (timing attack azaltma: bcrypt yine de çalıştır)
        const row = rows[0];
        // Sabit dummy hash — geçerli bcrypt formatında (60 char), gerçek hash'lerle ASLA eşleşmez.
        // Timing attack koruması: kullanıcı yoksa da bcrypt.compare çalıştırılır (aynı süre).
        const DUMMY_BCRYPT_HASH = '$2b$12$' + 'x'.repeat(53);
        const ok = row && row.password_hash
            ? await bcrypt.compare(password, row.password_hash)
            : (await bcrypt.compare(password, DUMMY_BCRYPT_HASH), false);

        if (!row || !ok) {
            throw Object.assign(new Error('E-posta veya parola hatalı.'), { statusCode: 401, code: 'INVALID_CREDENTIALS' });
        }
        if (!row.is_active) {
            throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403, code: 'USER_INACTIVE' });
        }

        const session = await createSession({
            userId: row.id, deviceInfo, ipAddress, ttlDays: 30,
        });

        return { user: normalizeUser(row), session };
    }

    // ============================================================
    // ÇIKIŞ (kendi jti'sini kapat)
    // ============================================================
    // auth_service.js — logout
    async function logout({ jti }) {
        if (!jti) throw Object.assign(new Error('jti yok.'), { statusCode: 400 });
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_revoke_session($1::uuid, $2::smallint, $3::integer) AS revoked`,
            [jti, 0, null]
        );
        return { revoked: rows[0].revoked };
    }

    // Tüm oturumları kapat (kendi jti'si hariç)
    async function logoutAll({ userId, currentJti }) {
        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, $2::smallint, $3::integer, $4::uuid) AS revoked_count`,
            [userId, 0, null, currentJti]
        );
        return { revoked_count: Number(rows[0].revoked_count) };
    }

    // ============================================================
    // JWT MIDDLEWARE — her istekte çağrılır
    // ============================================================
    //
    // 1) JWT imza doğrulaması (@fastify/jwt)
    // 2) DB'de oturum geçerli mi? (fn_is_session_valid) — Redis cache'te de var ama
    //    soğuk başlangıç / cache miss durumunda DB'ye düşüyoruz
    // 3) last_seen_at en fazla 60 saniyede bir güncellenir (fn_touch_auth_session)
    async function authenticate(request, reply) {
        let payload;
        try {
            payload = await request.jwtVerify();
        } catch {
            return reply.code(401).send({ error: 'Yetkisiz', code: 'INVALID_TOKEN' });
        }

        if (!payload.jti || !payload.sub) {
            return reply.code(401).send({ error: 'Geçersiz token', code: 'INVALID_TOKEN' });
        }

        const { rows } = await pg().query(
            `SELECT nolbir_flutter.fn_touch_auth_session($1::uuid, 60) AS ok`,
            [payload.jti]
        );

        if (!rows[0].ok) {
            return reply.code(401).send({ error: 'Oturum sona ermiş', code: 'SESSION_INVALID' });
        }

        request.userId = payload.sub;
        request.jti = payload.jti;
        request.authPayload = payload;
    }

    // ============================================================
    // /me — Postgres kritik alanlar + Mongo detay (varsa)
    // ============================================================
    async function me({ userId }) {
        // 1) Postgres: kritik ve tek doğruluk kaynağı olan alanlar
        const { rows } = await pg().query(
            `SELECT id, email, user_name, full_name, phone_no, is_active,
            provisioning_status, gender, birth_date,
            nationality_country_code, created_at
       FROM nolbir_flutter.users WHERE id = $1 LIMIT 1`,
            [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı'), { statusCode: 404 });

        const pg_user = rows[0];

        // 2) Mongo: genişletilmiş profil (varsa)
        //    fastify.docs.read.getUserProfile (mongo.js'te tanımlı)
        let mongo_profile = null;
        if (fastify.docs) {
            try {
                mongo_profile = await fastify.docs.read.getUserProfile(Number(userId));
            } catch (e) {
                fastify.log.warn({ err: e.message, userId }, 'user_profiles Mongo okuması başarısız');
            }
        }

        // 3) Birleştir: Postgres kazanır (kritik alanlar), Mongo ek alan sağlar
        const user = {
            // Kritik alanlar → Postgres
            id: pg_user.id,
            email: pg_user.email,
            user_name: pg_user.user_name,
            full_name: pg_user.full_name,
            phone_no: pg_user.phone_no,
            is_active: pg_user.is_active,
            provisioning_status: Number(pg_user.provisioning_status ?? 0),
            gender: pg_user.gender == null ? null : Number(pg_user.gender),
            birth_date: pg_user.birth_date,
            nationality_country_code: pg_user.nationality_country_code == null
                ? null : Number(pg_user.nationality_country_code),
            created_at: pg_user.created_at,

            // Mongo'dan gelen ek alanlar (varsa)
            ...(mongo_profile ? {
                // Mongo'da okuma kopyasının camelCase alanları
                profile: {
                    display_name: mongo_profile.fullName ?? mongo_profile.userName ?? null,
                    avatar_url: mongo_profile.avatarUrl ?? null,
                    bio: mongo_profile.bio ?? null,
                    preferences: mongo_profile.preferences ?? {},
                    extra: mongo_profile.profile ?? null,   // collections.json `extra` alanı
                    synced_at: mongo_profile.syncedAt ?? null,
                    sync_seq: mongo_profile.syncSeq ?? null,
                },
            } : null),
        };

        // 4) Cüzdan özeti (Postgres, hızlı)
        const { rows: w } = await pg().query(
            `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status
                FROM nolbir_flutter.wallets WHERE user_id = $1 AND wallet_status <> 2
                ORDER BY currency, wallet_type`,
            [userId]
        );
        user.wallets = w.map((x) => ({
            id: x.id,
            wallet_number: x.wallet_number,
            wallet_type: Number(x.wallet_type),
            currency: Number(x.currency),
            balance: String(x.balance),
            wallet_status: Number(x.wallet_status),
        }));

        return { user };
    }

    // ============================================================
    // Oturumları listele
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

    // ------------------------------------------------------------
    // A1: EMAIL DOĞRULAMA
    // ------------------------------------------------------------
    async function requestEmailVerification({ userId }) {
        const { rows } = await pg().query(
            `SELECT id, email FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });

        const user = rows[0];
        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = crypto.createHash('sha256').update(token).digest('hex');

        await pg().query(
            `INSERT INTO nolbir_flutter.email_verifications (user_id, email, token_hash)
         VALUES ($1, $2, $3)`,
            [user.id, user.email, tokenHash]
        );

        // Production: SMTP/mail service. Test: log'a düş.
        fastify.log.info({ userId: user.id, email: user.email, token }, '📧 Email doğrulama token');

        // Test kolaylığı: production değilse token'ı response'a koy
        const out = { sent: true };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    async function verifyEmail({ token }) {
        const tokenHash = crypto.createHash('sha256').update(String(token)).digest('hex');
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, email, expires_at, verified_at, attempts
               FROM nolbir_flutter.email_verifications
              WHERE token_hash = $1 FOR UPDATE`,
                [tokenHash]
            );
            const ev = rows[0];
            if (!ev) throw Object.assign(new Error('Doğrulama bağlantısı geçersiz.'), { statusCode: 400, code: 'INVALID_TOKEN' });
            if (ev.verified_at) throw Object.assign(new Error('Bu bağlantı zaten kullanıldı.'), { statusCode: 409, code: 'ALREADY_VERIFIED' });
            if (new Date(ev.expires_at) < new Date()) throw Object.assign(new Error('Doğrulama bağlantısının süresi dolmuş.'), { statusCode: 400, code: 'EXPIRED' });
            if (ev.attempts >= 5) throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });

            // verified_at SET → trigger A1 açar + is_active=true
            await client.query(
                `UPDATE nolbir_flutter.email_verifications
                SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
              WHERE id = $1`,
                [ev.id]
            );
            await client.query('COMMIT');
            return { user_id: ev.user_id, email: ev.email, verified: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ------------------------------------------------------------
    // A2: TELEFON DOĞRULAMA
    // ------------------------------------------------------------
    async function requestPhoneVerification({ userId }) {
        const { rows } = await pg().query(
            `SELECT id, phone_no FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!rows[0] || !rows[0].phone_no) {
            throw Object.assign(new Error('Kullanıcının kayıtlı telefonu yok.'), { statusCode: 400, code: 'NO_PHONE' });
        }
        const user = rows[0];
        const code = String(Math.floor(100000 + Math.random() * 900000));   // 6 hane
        const codeHash = crypto.createHash('sha256').update(code).digest('hex');

        await pg().query(
            `INSERT INTO nolbir_flutter.phone_verifications (user_id, phone_no, code_hash)
         VALUES ($1, $2, $3)`,
            [user.id, user.phone_no, codeHash]
        );

        // Production: SMS gateway. Test: log'a düş.
        fastify.log.info({ userId: user.id, phone_no: user.phone_no, code }, '📱 SMS doğrulama kodu');

        const out = { sent: true };
        if (process.env.NODE_ENV !== 'production') out.code = code;
        return out;
    }

    async function verifyPhone({ userId, code }) {
        fastify.log.info({ userId, code, nodeEnv: process.env.NODE_ENV }, '🔍 verifyPhone çağrıldı');
        const isProduction = process.env.NODE_ENV === 'production';

        // ---- Development: sadece "boş değil" kontrolü ----
        // Production: gerçek 6 haneli kod DB'deki hash ile karşılaştırılır.
        if (!isProduction) {
            if (code === undefined || code === null || String(code).trim() === '') {
                throw Object.assign(
                    new Error('Kod alanı boş olamaz.'),
                    { statusCode: 400, code: 'CODE_REQUIRED' }
                );
            }

            const client = await pg().connect();
            try {
                await client.query('BEGIN');

                // Kullanıcının telefona sahip olduğundan emin ol
                const { rows: u } = await client.query(
                    `SELECT id, phone_no FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                    [userId]
                );
                if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
                if (!u[0].phone_no) {
                    throw Object.assign(new Error('Kullanıcının kayıtlı telefonu yok.'),
                        { statusCode: 400, code: 'NO_PHONE' });
                }

                // A1 açık mı? (A2 ⊂ A1)
                const { rows: a1 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 0 AND level_status = 0`,
                    [userId]
                );
                if (!a1[0]) {
                    throw Object.assign(
                        new Error('A2 için önce A1 (email) doğrulaması tamamlanmalı.'),
                        { statusCode: 409, code: 'A1_REQUIRED' }
                    );
                }

                // Zaten A2 açık mı?
                const { rows: a2 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 1 AND level_status = 0`,
                    [userId]
                );
                if (a2[0]) {
                    // Idempotent — zaten doğrulanmış, hata değil
                    await client.query('COMMIT');
                    return {
                        user_id: userId,
                        phone_no: u[0].phone_no,
                        verified: true,
                        already_verified: true,
                        mode: 'development',
                    };
                }

                // ★ Development: kodu karşılaştırmadan doğrudan A2 aç ★
                await client.query(
                    `INSERT INTO nolbir_flutter.user_verification_levels
                    (user_id, verification_level, level_status, verified_at)
                 VALUES ($1, 1, 0, CURRENT_TIMESTAMP)
                 ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
                    [userId]
                );
                // A2 doğrulama geçmişi için phone_verifications satırı aç (audit)
                await client.query(
                    `INSERT INTO nolbir_flutter.phone_verifications
                    (user_id, phone_no, code_hash, verified_at)
                 VALUES ($1, $2, $3, CURRENT_TIMESTAMP)`,
                    [
                        userId, u[0].phone_no,
                        crypto.createHash('sha256').update(`dev-${code}-${Date.now()}`).digest('hex'),
                    ]
                );

                await client.query('COMMIT');
                fastify.log.info(
                    { userId, phone_no: u[0].phone_no, code: String(code), mode: 'development' },
                    '🟢 A2 development modunda doğrudan açıldı (kod karşılaştırması yok)'
                );
                return {
                    user_id: userId,
                    phone_no: u[0].phone_no,
                    verified: true,
                    mode: 'development',
                };
            } catch (err) {
                fastify.log.error({ err: err.message, code: err.code, stack: err.stack, userId }, '🔴 verifyPhone hatası');
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        }

        // ---- Production: gerçek kod karşılaştırması ----
        if (!code) throw Object.assign(new Error('Kod gerekli.'), { statusCode: 400 });
        const codeHash = crypto.createHash('sha256').update(String(code)).digest('hex');

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, phone_no, expires_at, verified_at, attempts
               FROM nolbir_flutter.phone_verifications
              WHERE user_id = $1 AND code_hash = $2 AND verified_at IS NULL
              ORDER BY created_at DESC LIMIT 1
              FOR UPDATE`,
                [userId, codeHash]
            );
            const pv = rows[0];
            if (!pv) {
                throw Object.assign(new Error('Kod geçersiz.'), { statusCode: 400, code: 'INVALID_CODE' });
            }
            if (new Date(pv.expires_at) < new Date()) {
                throw Object.assign(new Error('Kodun süresi dolmuş.'), { statusCode: 400, code: 'EXPIRED' });
            }
            if (pv.attempts >= 5) {
                throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });
            }

            await client.query(
                `UPDATE nolbir_flutter.phone_verifications
                SET verified_at = CURRENT_TIMESTAMP,
                    attempts = attempts + 1,
                    last_attempt_at = CURRENT_TIMESTAMP
              WHERE id = $1`,
                [pv.id]
            );
            // Trigger A2'yi açacak (fn_emit_a2_on_phone_verified)
            await client.query('COMMIT');
            return {
                user_id: pv.user_id,
                phone_no: pv.phone_no,
                verified: true,
                mode: 'production',
            };
        } catch (err) {
            fastify.log.error({ err: err.message, code: err.code, stack: err.stack, userId }, '🔴 verifyPhone hatası');
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // ŞİFRE İŞLEMLERİ
    // ============================================================

    // Şifre değiştir: mevcut şifre doğrula, yeni şifre hashle, tüm oturumları kapat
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
            if (!ok) {
                throw Object.assign(new Error('Mevcut şifre hatalı.'), { statusCode: 401, code: 'INVALID_CURRENT_PASSWORD' });
            }

            const hash = await bcrypt.hash(newPassword, BCRYPT_ROUNDS);
            await client.query(
                `UPDATE nolbir_flutter.users SET password_hash = $1 WHERE id = $2`,
                [hash, userId]
            );

            // Güvenlik: mevcut oturum hariç tüm oturumları kapat
            // reason=1 (PASSWORD_CHANGED) — enum_maps.revocation_reason
            const { rows: rev } = await client.query(
                `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, 1::smallint, NULL, $2::uuid) AS revoked_count`,
                [userId, currentJti || null]
            );

            await client.query('COMMIT');
            return { changed: true, revoked_sessions: Number(rev[0].revoked_count) };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Şifremi unuttum: token üret (email'e gönderim — test modunda response'da)
    async function forgotPassword({ email, ipAddress }) {
        if (!email) throw Object.assign(new Error('E-posta zorunlu.'), { statusCode: 400 });
        const normalizedEmail = lowerEmail(email);

        const { rows } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE lower(email) = $1 LIMIT 1`,
            [normalizedEmail]
        );

        // Güvenlik: kullanıcı yoksa da "gönderildi" de (email enumeration koruması)
        const genericOut = { sent: true, message: 'Eğer bu e-posta kayıtlıysa sıfırlama bağlantısı gönderildi.' };
        if (!rows[0] || !rows[0].is_active) {
            fastify.log.info({ email: normalizedEmail }, '📧 forgot-password: kullanıcı yok veya pasif (generic yanıt)');
            return genericOut;
        }

        const user = rows[0];
        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = crypto.createHash('sha256').update(token).digest('hex');

        // Önceki kullanılmamış token'ları iptal et (used_at = now)
        await pg().query(
            `UPDATE nolbir_flutter.password_reset_tokens
                SET used_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND used_at IS NULL`,
            [user.id]
        );

        await pg().query(
            `INSERT INTO nolbir_flutter.password_reset_tokens (user_id, token_hash, ip_address)
             VALUES ($1, $2, $3)`,
            [user.id, tokenHash, ipAddress || null]
        );

        fastify.log.info({ userId: user.id, email: user.email, token }, '📧 Şifre sıfırlama token');
        const out = { ...genericOut };
        if (process.env.NODE_ENV !== 'production') out.token = token;   // dev/test
        return out;
    }

    // Şifre sıfırla: token + yeni şifre
    async function resetPassword({ token, newPassword, ipAddress }) {
        if (!token || !newPassword) {
            throw Object.assign(new Error('Token ve yeni şifre zorunlu.'), { statusCode: 400 });
        }
        if (String(newPassword).length < 8) {
            throw Object.assign(new Error('Yeni şifre en az 8 karakter olmalı.'), { statusCode: 400, code: 'WEAK_PASSWORD' });
        }

        const tokenHash = crypto.createHash('sha256').update(String(token)).digest('hex');
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, expires_at, used_at, attempts
                   FROM nolbir_flutter.password_reset_tokens
                  WHERE token_hash = $1 FOR UPDATE`,
                [tokenHash]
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
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [t.user_id]
            );
            if (!u[0] || !u[0].is_active) {
                throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            }

            const hash = await bcrypt.hash(newPassword, BCRYPT_ROUNDS);
            await client.query(
                `UPDATE nolbir_flutter.users SET password_hash = $1 WHERE id = $2`,
                [hash, t.user_id]
            );
            await client.query(
                `UPDATE nolbir_flutter.password_reset_tokens
                    SET used_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`,
                [t.id]
            );
            // Tüm oturumları kapat (reason=1 PASSWORD_CHANGED)
            await client.query(
                `SELECT nolbir_flutter.fn_revoke_user_sessions($1::integer, 1::smallint, NULL, NULL)`,
                [t.user_id]
            );

            await client.query('COMMIT');
            fastify.log.info({ userId: t.user_id, ipAddress }, '🔐 Şifre sıfırlandı');
            return { reset: true, user_id: t.user_id };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // PIN İŞLEMLERİ (6 haneli, bcrypt hash)
    // ============================================================

    // PIN oluştur (yoksa). Varsa changePin kullan.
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
                `SELECT id, password_hash, digital_pin, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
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
            if (!ok) {
                throw Object.assign(new Error('Şifre hatalı.'), { statusCode: 401, code: 'INVALID_PASSWORD' });
            }

            const pinHash = await bcrypt.hash(String(pin), BCRYPT_ROUNDS);
            await client.query(
                `UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`,
                [pinHash, userId]
            );
            await client.query('COMMIT');
            return { pin_set: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // PIN değiştir: mevcut pin doğrula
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
                `SELECT id, digital_pin, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            const u = rows[0];
            if (!u) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u.is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            if (!u.digital_pin) {
                throw Object.assign(new Error('PIN tanımlı değil. Önce pin/set ile oluşturun.'),
                    { statusCode: 409, code: 'PIN_NOT_SET' });
            }
            const ok = await bcrypt.compare(String(currentPin), u.digital_pin);
            if (!ok) {
                throw Object.assign(new Error('Mevcut PIN hatalı.'), { statusCode: 401, code: 'INVALID_CURRENT_PIN' });
            }

            const pinHash = await bcrypt.hash(String(newPin), BCRYPT_ROUNDS);
            await client.query(
                `UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`,
                [pinHash, userId]
            );
            await client.query('COMMIT');
            return { pin_changed: true };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // PIN sıfırlama talebi (email'e token)
    async function forgotPin({ userId, ipAddress }) {
        const { rows } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });

        const user = rows[0];
        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = crypto.createHash('sha256').update(token).digest('hex');

        await pg().query(
            `UPDATE nolbir_flutter.pin_reset_tokens SET used_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND used_at IS NULL`,
            [user.id]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.pin_reset_tokens (user_id, token_hash, ip_address)
             VALUES ($1, $2, $3)`,
            [user.id, tokenHash, ipAddress || null]
        );

        fastify.log.info({ userId: user.id, email: user.email, token }, '📧 PIN sıfırlama token');
        const out = { sent: true };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    // PIN sıfırla: token + yeni pin
    async function resetPin({ token, newPin, ipAddress }) {
        if (!token || !newPin) {
            throw Object.assign(new Error('Token ve yeni PIN zorunlu.'), { statusCode: 400 });
        }
        if (!/^\d{4,8}$/.test(String(newPin))) {
            throw Object.assign(new Error('Yeni PIN 4-8 haneli sayı olmalı.'), { statusCode: 400, code: 'INVALID_PIN' });
        }
        const tokenHash = crypto.createHash('sha256').update(String(token)).digest('hex');
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, expires_at, used_at, attempts
                   FROM nolbir_flutter.pin_reset_tokens
                  WHERE token_hash = $1 FOR UPDATE`,
                [tokenHash]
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
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [t.user_id]
            );
            if (!u[0] || !u[0].is_active) {
                throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
            }

            const pinHash = await bcrypt.hash(String(newPin), BCRYPT_ROUNDS);
            await client.query(
                `UPDATE nolbir_flutter.users SET digital_pin = $1 WHERE id = $2`,
                [pinHash, t.user_id]
            );
            await client.query(
                `UPDATE nolbir_flutter.pin_reset_tokens
                    SET used_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`,
                [t.id]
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

    // ============================================================
    // PROFİL GÜNCELLEME (user_name DEĞİŞMEZ)
    // ============================================================
    // İzin verilen: full_name, birth_date, gender, nationality_country_code
    // Yasak: user_name, email, phone_no (ayrı akışlar), password_hash, digital_pin
    async function updateProfile({ userId, fields }) {
        const allowed = {
            full_name: 'string',
            birth_date: 'date',
            gender: 'int',
            nationality_country_code: 'int',
            is_private: 'boolean',
        };
        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`),
                    { statusCode: 400, code: 'FIELD_NOT_ALLOWED', details: { field: k } });
            }
            if (v === undefined) continue;
            if (v === null || v === '') {
                updates[k] = null;
            } else if (allowed[k] === 'int') {
                const n = Number(v);
                if (!Number.isInteger(n)) throw Object.assign(new Error(`${k} sayı olmalı.`), { statusCode: 400 });
                updates[k] = n;
            } else if (allowed[k] === 'date') {
                // ISO date string kabul et: YYYY-MM-DD
                if (!/^\d{4}-\d{2}-\d{2}$/.test(String(v))) {
                    throw Object.assign(new Error(`${k} YYYY-MM-DD formatında olmalı.`), { statusCode: 400 });
                }
                updates[k] = v;
            } else {
                updates[k] = String(v).slice(0, 100);
            }
        }
        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });

            const cols = Object.keys(updates);
            const vals = Object.values(updates);
            const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
            const { rows: updated } = await client.query(
                `UPDATE nolbir_flutter.users SET ${setClause} WHERE id = $${cols.length + 1}
                 RETURNING id, email, user_name, full_name, phone_no, birth_date, gender,
                           nationality_country_code, is_active, created_at`,
                [...vals, userId]
            );
            await client.query('COMMIT');
            return { user: normalizeUser(updated[0]) };
        } catch (err) {
            // CHECK constraint: birth_date geçmiş + 18 yaş
            if (err.code === '23514') {
                throw Object.assign(new Error('Doğum tarihi geçerli değil (18 yaşından küçük olamaz).'),
                    { statusCode: 400, code: 'INVALID_BIRTH_DATE' });
            }
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // E-POSTA DEĞİŞİMİ (onay zorunlu)
    // ============================================================
    // Adım 1: Yeni email'e doğrulama token'ı gönder. Kullanıcı email'i HENÜZ değişmez.
    async function requestEmailChange({ userId, newEmail }) {
        if (!newEmail) throw Object.assign(new Error('Yeni e-posta zorunlu.'), { statusCode: 400 });
        const normalized = lowerEmail(newEmail);
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalized)) {
            throw Object.assign(new Error('Geçersiz e-posta.'), { statusCode: 400, code: 'INVALID_EMAIL' });
        }

        const { rows: u } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!u[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
        if (u[0].email.toLowerCase() === normalized) {
            throw Object.assign(new Error('Yeni e-posta mevcutla aynı.'), { statusCode: 400, code: 'SAME_EMAIL' });
        }

        // Başka kullanıcı bu email'i kullanıyor mu?
        const { rows: clash } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.users WHERE lower(email) = $1 AND id <> $2 LIMIT 1`,
            [normalized, userId]
        );
        if (clash[0]) {
            throw Object.assign(new Error('Bu e-posta başka bir hesapta kullanılıyor.'), { statusCode: 409, code: 'EMAIL_TAKEN' });
        }

        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = crypto.createHash('sha256').update(token).digest('hex');

        // Önceki pending email change'leri iptal et
        await pg().query(
            `UPDATE nolbir_flutter.email_verifications SET verified_at = NULL, expires_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND verified_at IS NULL`,
            [userId]
        );

        // Yeni email'e token (email alanına YENİ email yazılır; users.email DEĞİŞMEZ)
        await pg().query(
            `INSERT INTO nolbir_flutter.email_verifications (user_id, email, token_hash)
             VALUES ($1, $2, $3)`,
            [userId, normalized, tokenHash]
        );

        fastify.log.info({ userId, newEmail: normalized, token }, '📧 Email değişim doğrulama token');
        const out = { sent: true, new_email: normalized };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    // Adım 2: Token'ı doğrula → users.email güncelle
    async function confirmEmailChange({ token }) {
        if (!token) throw Object.assign(new Error('Token zorunlu.'), { statusCode: 400 });
        const tokenHash = crypto.createHash('sha256').update(String(token)).digest('hex');
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, email, expires_at, verified_at, attempts
                   FROM nolbir_flutter.email_verifications
                  WHERE token_hash = $1 FOR UPDATE`,
                [tokenHash]
            );
            const ev = rows[0];
            if (!ev) throw Object.assign(new Error('Bağlantı geçersiz.'), { statusCode: 400, code: 'INVALID_TOKEN' });
            if (ev.verified_at) throw Object.assign(new Error('Bu bağlantı zaten kullanıldı.'), { statusCode: 409 });
            if (new Date(ev.expires_at) < new Date()) {
                throw Object.assign(new Error('Bağlantının süresi dolmuş.'), { statusCode: 400, code: 'TOKEN_EXPIRED' });
            }
            if (ev.attempts >= 5) throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429 });

            // Email çakışma son kontrol (token üretildiğinden beri başkası almış olabilir)
            const { rows: clash } = await client.query(
                `SELECT 1 FROM nolbir_flutter.users WHERE lower(email) = lower($1) AND id <> $2 LIMIT 1`,
                [ev.email, ev.user_id]
            );
            if (clash[0]) {
                throw Object.assign(new Error('Bu e-posta artık başka bir hesapta.'), { statusCode: 409, code: 'EMAIL_TAKEN' });
            }

            await client.query(
                `UPDATE nolbir_flutter.email_verifications
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`,
                [ev.id]
            );
            // users.email GÜNCELLE — trigger fn_emit_a1_on_email_verified çalışmaz (zaten A1 var)
            await client.query(
                `UPDATE nolbir_flutter.users SET email = $1 WHERE id = $2`,
                [ev.email, ev.user_id]
            );

            await client.query('COMMIT');
            fastify.log.info({ userId: ev.user_id, newEmail: ev.email }, '📧 Email değiştirildi');
            return { changed: true, user_id: ev.user_id, new_email: ev.email };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // TELEFON DEĞİŞİMİ (SMS kodu zorunlu)
    // ============================================================
    async function requestPhoneChange({ userId, newPhone }) {
        if (!newPhone) throw Object.assign(new Error('Yeni telefon zorunlu.'), { statusCode: 400 });
        const normalized = String(newPhone).trim();
        if (normalized.length < 7 || normalized.length > 20) {
            throw Object.assign(new Error('Telefon 7-20 karakter olmalı.'), { statusCode: 400, code: 'INVALID_PHONE' });
        }

        const { rows: u } = await pg().query(
            `SELECT id, phone_no, is_active FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!u[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
        if (u[0].phone_no === normalized) {
            throw Object.assign(new Error('Yeni telefon mevcutla aynı.'), { statusCode: 400, code: 'SAME_PHONE' });
        }

        const { rows: clash } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.users WHERE phone_no = $1 AND id <> $2 LIMIT 1`,
            [normalized, userId]
        );
        if (clash[0]) {
            throw Object.assign(new Error('Bu telefon başka bir hesapta kullanılıyor.'), { statusCode: 409, code: 'PHONE_TAKEN' });
        }

        const code = String(Math.floor(100000 + Math.random() * 900000));
        const codeHash = crypto.createHash('sha256').update(code).digest('hex');

        await pg().query(
            `UPDATE nolbir_flutter.phone_verifications SET verified_at = NULL, expires_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND verified_at IS NULL`,
            [userId]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.phone_verifications (user_id, phone_no, code_hash)
             VALUES ($1, $2, $3)`,
            [userId, normalized, codeHash]
        );

        fastify.log.info({ userId, newPhone: normalized, code }, '📱 Telefon değişim SMS kodu');
        const out = { sent: true, new_phone: normalized };
        if (process.env.NODE_ENV !== 'production') out.code = code;
        return out;
    }

    async function confirmPhoneChange({ userId, code }) {
        if (!code) throw Object.assign(new Error('Kod zorunlu.'), { statusCode: 400 });
        const codeHash = crypto.createHash('sha256').update(String(code)).digest('hex');
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, phone_no, expires_at, verified_at, attempts
                   FROM nolbir_flutter.phone_verifications
                  WHERE user_id = $1 AND code_hash = $2 AND verified_at IS NULL
                  ORDER BY created_at DESC LIMIT 1 FOR UPDATE`,
                [userId, codeHash]
            );
            const pv = rows[0];
            if (!pv) throw Object.assign(new Error('Kod geçersiz.'), { statusCode: 400, code: 'INVALID_CODE' });
            if (new Date(pv.expires_at) < new Date()) {
                throw Object.assign(new Error('Kodun süresi dolmuş.'), { statusCode: 400, code: 'EXPIRED' });
            }
            if (pv.attempts >= 5) throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429 });

            // Çakışma son kontrol
            const { rows: clash } = await client.query(
                `SELECT 1 FROM nolbir_flutter.users WHERE phone_no = $1 AND id <> $2 LIMIT 1`,
                [pv.phone_no, pv.user_id]
            );
            if (clash[0]) {
                throw Object.assign(new Error('Bu telefon artık başka bir hesapta.'), { statusCode: 409, code: 'PHONE_TAKEN' });
            }

            await client.query(
                `UPDATE nolbir_flutter.phone_verifications
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`,
                [pv.id]
            );
            await client.query(
                `UPDATE nolbir_flutter.users SET phone_no = $1 WHERE id = $2`,
                [pv.phone_no, pv.user_id]
            );
            await client.query('COMMIT');
            fastify.log.info({ userId: pv.user_id, newPhone: pv.phone_no }, '📱 Telefon değiştirildi');
            return { changed: true, user_id: pv.user_id, new_phone: pv.phone_no };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ------------------------------------------------------------
    // B1/B2 BELGE YÜKLEME + APPROVAL KAYDI
    // ------------------------------------------------------------
    //
    // Kurallar (senin tasarımına göre):
    //  - B1: PASSPORT veya RESIDENCE_PERMIT belgesi + o ülkede ikamet/vatandaşlık
    //  - B2: PASSPORT/RESIDENCE_PERMIT + B1 zaten açık olmalı (kümülatif)
    //  - Belge yüklendiğinde user_country_documents(verification_status=0) ve
    //    approvals(approval_type=11/12, approval_status=0) birlikte açılır.
    //  - Onaylandığında (sonraki tur) fn_guard_verification_level_insert tetiklenir.

    async function requestB1Verification({ userId, files, fields }) {
        if (!files.id_document) {
            throw Object.assign(new Error('id_document zorunlu (PASSPORT veya RESIDENCE_PERMIT).'),
                { statusCode: 400, code: 'DOC_REQUIRED' });
        }
        const documentType = Number(fields.document_type ?? 0);   // 0=PASSPORT, 2=RESIDENCE_PERMIT
        if (![0, 2].includes(documentType)) {
            throw Object.assign(new Error('B1 için document_type 0 (PASSPORT) veya 2 (RESIDENCE_PERMIT) olmalı.'),
                { statusCode: 400, code: 'INVALID_DOC_TYPE' });
        }
        const countryCode = Number(fields.country_code ?? 0);
        const documentNumber = String(fields.document_number || '').trim();
        if (!documentNumber) {
            throw Object.assign(new Error('document_number zorunlu.'),
                { statusCode: 400, code: 'DOC_NUMBER_REQUIRED' });
        }

        const validFrom = fields.valid_from || null;
        const validUntil = fields.valid_until || null;

        if (!fastify.files) {
            throw Object.assign(new Error('fastify.files hazır değil.'), { statusCode: 500 });
        }

        const client = await pg().connect();
        const uploaded = [];
        try {
            await client.query('BEGIN');

            // Kullanıcı var mı?
            const { rows: u } = await client.query(
                `SELECT id, email, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Kullanıcı aktif değil.'), { statusCode: 403 });

            // A1 açık mı? (önce A1 olmalı)
            const { rows: a1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 0 AND level_status = 0`,
                [userId]
            );
            if (!a1[0]) throw Object.assign(new Error('Önce A1 (email) doğrulaması tamamlanmalı.'),
                { statusCode: 409, code: 'A1_REQUIRED' });

            // Bekleyen B1 approval var mı?
            const { rows: pend } = await client.query(
                `SELECT id FROM nolbir_flutter.approvals
              WHERE approval_type = 11 AND approval_status = 0
                AND (request_data ->> 'target_user_id')::int = $1
              LIMIT 1`,
                [userId]
            );
            if (pend[0]) {
                throw Object.assign(new Error('Zaten bekleyen bir B1 başvurunuz var.'),
                    { statusCode: 409, code: 'B1_ALREADY_PENDING' });
            }

            const { rows: a2 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                    WHERE user_id = $1 AND verification_level = 1 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
                    LIMIT 1`,
                [userId]
            );
            if (!a2[0]) {
                throw Object.assign(
                    new Error('B1 için önce A2 (telefon) doğrulaması gerekli.'),
                    { statusCode: 409, code: 'A2_REQUIRED' });
            }
            const { rows: activeB1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                    WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
                    LIMIT 1`,
                [userId]
            );
            if (activeB1[0]) {
                throw Object.assign(
                    new Error('Zaten aktif bir B1 doğrulamanız var. Süresi dolmadan yeni başvuru yapamazsınız.'),
                    { statusCode: 409, code: 'B1_ALREADY_ACTIVE' });
            }

            // Belge yükle (MinIO + media_assets)
            const assetId = crypto.randomUUID();
            const bucket = 'media-private';
            const safeName = (files.id_document.fileName || 'id_document.pdf').replace(/[^\w.\-]+/g, '_');
            const key = `${userId}/${assetId}/${safeName}`;
            const contentType = files.id_document.mimetype || 'application/pdf';
            await fastify.files.object.put(bucket, key, files.id_document.buffer, { contentType });
            uploaded.push({ bucket, key });

            const BUCKET_CODE = { 'media-quarantine': 0, 'media-private': 1, 'media-public': 2, 'media-hls': 3, 'media-thumbnails': 4 };
            const { rows: ma } = await client.query(
                `INSERT INTO nolbir_flutter.media_assets
                (id, owner_user_id, category, minio_bucket, minio_object_key,
                 mime_type, file_size_bytes, media_status, scan_result, scanned_at)
             VALUES ($1, $2, 0, $3, $4, 4, $5, 1, 1, CURRENT_TIMESTAMP)
             RETURNING id`,
                [assetId, userId, BUCKET_CODE[bucket], key, files.id_document.buffer.length]
            );
            await client.query(
                `INSERT INTO nolbir_flutter.media_asset_storage_refs
                (media_asset_id, storage_backend, bucket_name, object_key, content_type, size_bytes)
             VALUES ($1, 'MINIO', $2, $3, $4, $5)`,
                [ma[0].id, bucket, key, contentType, files.id_document.buffer.length]
            );

            // user_country_documents → PENDING (verification_status = 0)
            const { rows: ucd } = await client.query(
                `INSERT INTO nolbir_flutter.user_country_documents
                (user_id, country_code, document_type, document_number,
                 media_asset_id, valid_from, valid_until, verification_status)
             VALUES ($1, $2, $3, $4, $5, $6, $7, 0)
             RETURNING id`,
                [userId, countryCode, documentType, documentNumber,
                    ma[0].id, validFrom, validUntil]
            );

            // approvals — PENDING B1
            const { rows: ap } = await client.query(
                `INSERT INTO nolbir_flutter.approvals
                (requester_root_id, requester_role, approval_type, approval_status,
                 approval_threshold, request_data, expires_at)
             VALUES ($1, 0, 11, 0, 1.0000, $2::jsonb, CURRENT_TIMESTAMP + INTERVAL '7 days')
             RETURNING id, approval_status, expires_at`,
                [
                    userId,
                    JSON.stringify({
                        target_user_id: userId,
                        requested_level: 2,           // B1
                        document_id: ucd[0].id,
                        media_asset_id: ma[0].id,
                        country_code: countryCode,
                        document_type: documentType,
                        document_number: documentNumber,
                    }),
                ]
            );

            await client.query('COMMIT');
            return {
                approval_id: ap[0].id,
                approval_status: ap[0].approval_status,
                expires_at: ap[0].expires_at,
                document_id: ucd[0].id,
                media_asset_id: ma[0].id,
                requested_level: 2,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            for (const x of uploaded) {
                await fastify.files.object.remove(x.bucket, x.key).catch(() => { });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    async function requestB2Verification({ userId, files, fields }) {
        if (!files.id_document) {
            throw Object.assign(new Error('id_document zorunlu.'), { statusCode: 400, code: 'DOC_REQUIRED' });
        }
        const documentType = Number(fields.document_type ?? 0);
        if (![0, 2].includes(documentType)) {
            throw Object.assign(new Error('B2 için document_type 0 (PASSPORT) veya 2 (RESIDENCE_PERMIT) olmalı.'),
                { statusCode: 400, code: 'INVALID_DOC_TYPE' });
        }
        const countryCode = Number(fields.country_code ?? 0);
        const documentNumber = String(fields.document_number || '').trim();
        if (!documentNumber) {
            throw Object.assign(new Error('document_number zorunlu.'), { statusCode: 400, code: 'DOC_NUMBER_REQUIRED' });
        }

        const validFrom = fields.valid_from || null;
        const validUntil = fields.valid_until || null;

        const client = await pg().connect();
        const uploaded = [];
        try {
            await client.query('BEGIN');

            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Kullanıcı aktif değil.'), { statusCode: 403 });

            // B1 açık olmalı
            const { rows: b1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 2 AND level_status = 0`,
                [userId]
            );
            if (!b1[0]) {
                throw Object.assign(new Error('B2 için önce B1 doğrulaması tamamlanmalı.'),
                    { statusCode: 409, code: 'B1_REQUIRED' });
            }

            // Bekleyen B2 approval var mı?
            const { rows: pend } = await client.query(
                `SELECT id FROM nolbir_flutter.approvals
                    WHERE approval_type = 12 AND approval_status = 0
                    AND (request_data ->> 'target_user_id')::int = $1
                    LIMIT 1`,
                [userId]
            );
            if (pend[0]) {
                throw Object.assign(new Error('Zaten bekleyen bir B2 başvurunuz var.'),
                    { statusCode: 409, code: 'B2_ALREADY_PENDING' });
            }

            const { rows: activeB2 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                    WHERE user_id = $1 AND verification_level = 3 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
                    LIMIT 1`,
                [userId]
            );
            if (activeB2[0]) {
                throw Object.assign(
                    new Error('Zaten aktif bir B2 doğrulamanız var. Süresi dolmadan yeni başvuru yapamazsınız.'),
                    { statusCode: 409, code: 'B2_ALREADY_ACTIVE' });
            }

            // Belge yükle
            const assetId = crypto.randomUUID();
            const bucket = 'media-private';
            const safeName = (files.id_document.fileName || 'id_document.pdf').replace(/[^\w.\-]+/g, '_');
            const key = `${userId}/${assetId}/${safeName}`;
            const contentType = files.id_document.mimetype || 'application/pdf';
            await fastify.files.object.put(bucket, key, files.id_document.buffer, { contentType });
            uploaded.push({ bucket, key });

            const BUCKET_CODE = { 'media-quarantine': 0, 'media-private': 1, 'media-public': 2, 'media-hls': 3, 'media-thumbnails': 4 };
            const { rows: ma } = await client.query(
                `INSERT INTO nolbir_flutter.media_assets
                    (id, owner_user_id, category, minio_bucket, minio_object_key,
                    mime_type, file_size_bytes, media_status, scan_result, scanned_at)
                    VALUES ($1, $2, 0, $3, $4, 4, $5, 1, 1, CURRENT_TIMESTAMP)
                    RETURNING id`,
                [assetId, userId, BUCKET_CODE[bucket], key, files.id_document.buffer.length]
            );
            await client.query(
                `INSERT INTO nolbir_flutter.media_asset_storage_refs
                    (media_asset_id, storage_backend, bucket_name, object_key, content_type, size_bytes)
                    VALUES ($1, 'MINIO', $2, $3, $4, $5)`,
                [ma[0].id, bucket, key, contentType, files.id_document.buffer.length]
            );

            // user_country_documents → PENDING
            const { rows: ucd } = await client.query(
                `INSERT INTO nolbir_flutter.user_country_documents
                    (user_id, country_code, document_type, document_number,
                    media_asset_id, valid_from, valid_until, verification_status)
                    VALUES ($1, $2, $3, $4, $5, $6, $7, 0)
                    RETURNING id`,
                [userId, countryCode, documentType, documentNumber,
                    ma[0].id, validFrom, validUntil]
            );

            // approvals — PENDING B2
            const { rows: ap } = await client.query(
                `INSERT INTO nolbir_flutter.approvals
                    (requester_root_id, requester_role, approval_type, approval_status,
                    approval_threshold, request_data, expires_at)
                    VALUES ($1, 0, 12, 0, 1.0000, $2::jsonb, CURRENT_TIMESTAMP + INTERVAL '7 days')
                    RETURNING id, approval_status, expires_at`,
                [
                    userId,
                    JSON.stringify({
                        target_user_id: userId,
                        requested_level: 3,           // B2
                        document_id: ucd[0].id,
                        media_asset_id: ma[0].id,
                        country_code: countryCode,
                        document_type: documentType,
                        document_number: documentNumber,
                    }),
                ]
            );

            await client.query('COMMIT');
            return {
                approval_id: ap[0].id,
                approval_status: ap[0].approval_status,
                expires_at: ap[0].expires_at,
                document_id: ucd[0].id,
                media_asset_id: ma[0].id,
                requested_level: 3,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            for (const x of uploaded) {
                await fastify.files.object.remove(x.bucket, x.key).catch(() => { });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    // ------------------------------------------------------------
    // C1 BAŞVURUSU (yüksek değerli doğrulama — canlı görüşme)
    // ------------------------------------------------------------
    // C1 için ön koşul: B1 + B2 aktif.
    // Akış: kullanıcı başvuru açar (approval) → worker görüşme planlar →
    //       worker görüşmeyi tamamlar → worker onaylar.
    // Bu fonksiyon SADECE başvuru açar; session oluşturma worker'ın işi.
    async function requestC1Verification({ userId, fields }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Kullanıcı aktif mi?
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`,
                [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Kullanıcı aktif değil.'), { statusCode: 403 });

            // B1 aktif mi?
            const { rows: b1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
              LIMIT 1`,
                [userId]
            );
            if (!b1[0]) {
                throw Object.assign(
                    new Error('C1 için önce B1 doğrulaması tamamlanmalı.'),
                    { statusCode: 409, code: 'B1_REQUIRED' });
            }

            // B2 aktif mi?
            const { rows: b2 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 3 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
              LIMIT 1`,
                [userId]
            );
            if (!b2[0]) {
                throw Object.assign(
                    new Error('C1 için önce B2 doğrulaması tamamlanmalı.'),
                    { statusCode: 409, code: 'B2_REQUIRED' });
            }

            // Zaten aktif C1 var mı?
            const { rows: activeC1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 4 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
              LIMIT 1`,
                [userId]
            );
            if (activeC1[0]) {
                throw Object.assign(
                    new Error('Zaten aktif bir C1 doğrulamanız var.'),
                    { statusCode: 409, code: 'C1_ALREADY_ACTIVE' });
            }

            // Açık C1 approval var mı?
            const { rows: pend } = await client.query(
                `SELECT id FROM nolbir_flutter.approvals
              WHERE approval_type = 13 AND approval_status = 0
                AND (request_data ->> 'target_user_id')::int = $1
              LIMIT 1`,
                [userId]
            );
            if (pend[0]) {
                throw Object.assign(
                    new Error('Zaten bekleyen bir C1 başvurunuz var.'),
                    { statusCode: 409, code: 'C1_ALREADY_PENDING' });
            }

            // Opsiyonel: kullanıcı notu
            const userNote = fields?.note ? String(fields.note).slice(0, 500) : null;

            // approval kaydı aç (PENDING, approval_type=13)
            const { rows: ap } = await client.query(
                `INSERT INTO nolbir_flutter.approvals
                (requester_root_id, requester_role, approval_type, approval_status,
                 approval_threshold, request_data, expires_at)
             VALUES ($1, 0, 13, 0, 1.0000, $2::jsonb, CURRENT_TIMESTAMP + INTERVAL '14 days')
             RETURNING id, approval_status, expires_at, created_at`,
                [
                    userId,
                    JSON.stringify({
                        target_user_id: userId,
                        requested_level: 4,          // C1
                        user_note: userNote,
                    }),
                ]
            );

            await client.query('COMMIT');
            return {
                approval_id: ap[0].id,
                approval_status: Number(ap[0].approval_status),
                requested_level: 4,
                expires_at: ap[0].expires_at,
                created_at: ap[0].created_at,
                message: 'C1 başvurunuz alındı. Platform ekibi görüşme planlayacak.',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ------------------------------------------------------------
    // KULLANICININ DOĞRULAMA DURUMU
    // ------------------------------------------------------------
    async function getMyVerifications({ userId }) {
        const [levels, pendingApprovals, docs] = await Promise.all([
            pg().query(
                `SELECT verification_level, level_status, verified_at, valid_until
               FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND level_status = 0
              ORDER BY verification_level`,
                [userId]
            ),
            pg().query(
                `SELECT id, approval_type, approval_status, request_data, created_at, expires_at
               FROM nolbir_flutter.approvals
              WHERE approval_type IN (11, 12, 13)
                AND approval_status = 0
                AND (request_data ->> 'target_user_id')::int = $1
              ORDER BY created_at DESC`,
                [userId]
            ),
            pg().query(
                `SELECT id, country_code, document_type, document_number,
                    verification_status, valid_from, valid_until, reviewed_at
               FROM nolbir_flutter.user_country_documents
              WHERE user_id = $1
              ORDER BY created_at DESC
              LIMIT 20`,
                [userId]
            ),
        ]);

        const levelNames = { 0: 'A1', 1: 'A2', 2: 'B1', 3: 'B2', 4: 'C1' };
        return {
            active_levels: levels.rows.map((r) => ({
                level: Number(r.verification_level),
                name: levelNames[Number(r.verification_level)] || `L${r.verification_level}`,
                verified_at: r.verified_at,
                valid_until: r.valid_until,
            })),
            pending_approvals: pendingApprovals.rows.map((r) => ({
                approval_id: r.id,
                type: r.approval_type === 11 ? 'B1' : (r.approval_type === 12 ? 'B2' : 'C1'),
                status: 'PENDING',
                requested_level: (r.request_data && r.request_data.requested_level) || null,
                created_at: r.created_at,
                expires_at: r.expires_at,
            })),
            documents: docs.rows.map((r) => ({
                id: r.id,
                document_type: Number(r.document_type),
                document_number: r.document_number,
                verification_status: Number(r.verification_status),   // 0 pending, 1 verified, 2 rejected
                valid_from: r.valid_from,
                valid_until: r.valid_until,
                reviewed_at: r.reviewed_at,
            })),
        };
    }

    return {
        register, login, logout, logoutAll, authenticate, me,
        listSessions, createSession, ensureWallet,
        requestEmailVerification, verifyEmail,
        requestPhoneVerification, verifyPhone, requestB1Verification,
        requestB2Verification, requestC1Verification, getMyVerifications,
        changePassword, forgotPassword, resetPassword,
        setPin, changePin, forgotPin, resetPin, updateProfile,
        requestEmailChange, confirmEmailChange,
        requestPhoneChange, confirmPhoneChange,
    };
}

module.exports = authService;