// src/services/profile_service.js
//
// Kapsamlı profil cevabı — TEK fonksiyon: buildProfileResponse(userId).
// me / login / register / updateProfile / confirmEmailChange / confirmPhoneChange
// hepsi bunu çağırır. Flutter tek tip UserProfile modeli kullanır.
//
// Enum dönüşümü: fastify.enums.decodeRow(tableName, row) — smallint -> string.
// Postgres tek doğruluk kaynağı; Mongo sadece extra.profile (hızlı okuma kopyası).
// wallets.balance Mongo'da exclude — bakiye HER ZAMAN PG'den okunur.

function profileService(fastify) {
    const pg = () => fastify.pg;
    const enums = () => fastify.enums;

    // ============================================================
    // YARDIMCILAR
    // ============================================================

    const lowerEmail = (email) => String(email || '').trim().toLowerCase();

    // Küçük yardımcı: enum label'ı güvenli çevir (null/undefined korunur)
    const label = (enumName, code) => {
        if (code === null || code === undefined) return null;
        return enums().toLabel(enumName, Number(code));
    };

    // Mongo user_profiles okuma (hata olursa null döner, akış bozulmaz)
    async function readMongoProfile(userId) {
        if (!fastify.docs) return null;
        try {
            return await fastify.docs.read.getUserProfile(Number(userId));
        } catch (e) {
            fastify.log.warn({ err: e.message, userId }, 'user_profiles Mongo okuması başarısız');
            return null;
        }
    }

    // ============================================================
    // KULLANICI ROLLERİ — frontend'in yetki kararları için
    // ============================================================
    // Tüm kontroller PG'den. Frontend bu bilgiye göre UI gösterir
    // (ör. "Worker cüzdanı aç" butonu sadece worker ise görünür),
    // ama asıl güvenlik PG'deki fn_get_or_create_user_wallet + trigger'da.
    async function buildUserRoles(userId) {
        // 1) Worker mı?
        const { rows: workerRows } = await pg().query(
            `SELECT id, worker_name, is_verified, rating
           FROM nolbir_flutter.workers
          WHERE user_id = $1 LIMIT 1`,
            [userId]
        );
        const worker = workerRows[0] || null;

        // 2) Şirket ortağı mı? (aktif hissesi olan ortaklıklar)
        //    NOT: institution_shareholders tablo adı/kolonları şemaya göre
        //    doğrulanmalı — aşağıdaki örnekte makul varsayım.
        const { rows: shareholderRows } = await pg().query(
            `SELECT s.institution_id, s.share_percentage, i.name AS institution_name
           FROM nolbir_flutter.institution_shareholders s
           JOIN nolbir_flutter.institutions i ON i.id = s.institution_id
          WHERE s.user_id = $1 AND s.is_active = true AND s.share_percentage > 0
          ORDER BY s.share_percentage DESC`,
            [userId]
        );

        // 3) Kurum çalışanı mı? (worker_institution_positions veya benzeri)
        //    Pozisyon + kurum + rol bilgisi.
        const { rows: employeeRows } = await pg().query(
            `SELECT p.institution_id, i.name AS institution_name,
                p.position_key, p.is_active
           FROM nolbir_flutter.worker_institution_positions p
           JOIN nolbir_flutter.institutions i ON i.id = p.institution_id
          WHERE p.user_id = $1 AND p.is_active = true`,
            [userId]
        );

        // 4) Platform yöneticisi mi? — license_type=0 (sistem lisansı)
        //    olan kurumun çalışanı/ortağı ise. institutions tablosunda
        //    license_type doğrudan var mı yoksa institution_licenses
        //    üzerinden mi geliyor, şemaya göre doğrulanmalı.
        const { rows: platformAdminRows } = await pg().query(
            `SELECT 1
           FROM nolbir_flutter.institution_employees e
           JOIN nolbir_flutter.institution_licenses l
             ON l.institution_id = e.institution_id
          WHERE e.user_id = $1
            AND e.is_active = true
            AND l.license_type = 0        -- PLATFORM lisansı (sistem)
            AND l.is_active = true
          LIMIT 1`,
            [userId]
        );
        const isPlatformAdmin = platformAdminRows.length > 0;

        // 5) Moderatör mü? — ayrı bir tablo/rol varsa (ör. user_roles,
        //    moderation_team) buradan okunur. Şemada görmedim; varsa ekle.
        //    Şimdilik false.
        const isModerator = false;

        return {
            // Worker bilgisi — cüzdan tipi 2 için gerekli
            worker: worker ? {
                id: worker.id,
                worker_name: worker.worker_name,
                is_verified: worker.is_verified,
                rating: worker.rating != null ? Number(worker.rating) : null,
            } : null,

            // Ortaklık bilgisi
            shareholdings: shareholderRows.map((r) => ({
                institution_id: r.institution_id,
                institution_name: r.institution_name,
                share_percentage: Number(r.share_percentage),
            })),

            // Çalışan bilgisi
            employments: employeeRows.map((r) => ({
                institution_id: r.institution_id,
                institution_name: r.institution_name,
                position_key: r.position_key,
            })),

            // Yüksek seviye bayraklar — frontend'in hızlı kontrolü için
            /*flags: {
                is_worker: worker != null,
                is_verified_worker: worker?.is_verified === true,
                is_shareholder: shareholderRows.length > 0,
                is_employee: employeeRows.length > 0,
                is_platform_admin: isPlatformAdmin,
                is_moderator: isModerator,
            },*/

            flags: {
                is_worker: worker != null,
                is_verified_worker: worker?.is_verified === true,
                is_shareholder: shareholderRows.length > 0,
                is_employee: employeeRows.length > 0,
                is_platform_admin: await pg().query(
                    `SELECT fn_is_platform_admin($1) AS v`, [userId]
                ).then(r => r.rows[0].v === true),
                is_moderator: await pg().query(
                    `SELECT fn_is_moderator($1) AS v`, [userId]
                ).then(r => r.rows[0].v === true),
                is_content_moderator: await pg().query(
                    `SELECT fn_is_content_moderator($1) AS v`, [userId]
                ).then(r => r.rows[0].v === true),
                is_financial_moderator: await pg().query(
                    `SELECT fn_is_financial_moderator($1) AS v`, [userId]
                ).then(r => r.rows[0].v === true),
            },

            // Cüzdan açma yetkileri — frontend'in wallet_type seçimi için
            wallet_capabilities: {
                can_open_user_wallet: true,        // herkes
                can_open_worker_wallet: worker != null,  // worker kaydı varsa
                can_open_institution_wallet: false,      // kurum cüzdanı ayrı akış (institution_routes)
            },
        };
    }

    // ============================================================
    // KAPSAMLI PROFİL CEVABI — TEK FONKSİYON
    // ============================================================
    //
    // Dönen şema (Flutter UserProfile modeli):
    // {
    //   user: {
    //     id, email, user_name, full_name, phone_no, is_active, is_private,
    //     provisioning_status: "DONE",          // enum label
    //     gender: "MALE",                        // enum label
    //     birth_date: "1990-01-01",
    //     nationality_country_code: 1,
    //     nationality_country: "TURKIYE",        // enum label
    //     created_at,
    //     profile: { avatar_url, bio, preferences, extra } | null,  // Mongo extra
    //     wallets: [{ id, wallet_number, wallet_type: "USER", currency: 3,
    //                 currency_code: "TRY", balance: "100.00", wallet_status: "ACTIVE" }],
    //     verification: {
    //       active_levels: [{ level: 0, name: "A1_EMAIL", verified_at, valid_until }],
    //       pending_approvals: [{ approval_id, type: "B1", status: "PENDING",
    //                             requested_level: 2, created_at, expires_at }],
    //       documents: [{ id, document_type: "PASSPORT", document_number,
    //                     verification_status: "PENDING", valid_from, valid_until, reviewed_at }]
    //     },
    //     active_modules: ["USER_ACCOUNT", "USER_WALLET", ...]
    //   }
    // }
    async function buildProfileResponse(userId, opts = {}) {
        // 1) Postgres: kritik alanlar (tek doğruluk kaynağı)
        const { rows } = await pg().query(
            `SELECT id, email, user_name, full_name, phone_no, is_active, is_private,
                    provisioning_status, gender, birth_date, nationality_country_code,
                    created_at
               FROM nolbir_flutter.users WHERE id = $1 LIMIT 1`,
            [userId]
        );
        if (!rows[0]) {
            throw Object.assign(new Error('Kullanıcı bulunamadı'), { statusCode: 404 });
        }
        const u = rows[0];

        // 2) Mongo: genişletilmiş profil (extra.profile)
        const mongo = await readMongoProfile(userId);

        // 3) Cüzdan özeti (PG — balance her zaman PG'den)
        const { rows: w } = await pg().query(
            `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status, created_at
               FROM nolbir_flutter.wallets
              WHERE user_id = $1 AND wallet_status <> 2
              ORDER BY currency, wallet_type`,
            [userId]
        );

        // 4) Doğrulama durumu (opsiyonel — opts.includeVerification !== false)
        let verification = null;
        if (opts.includeVerification !== false) {
            const [levels, pending, docs] = await Promise.all([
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
                    verification_status, valid_from, valid_until, reviewed_at, rejection_reason
                    FROM nolbir_flutter.user_country_documents
                    WHERE user_id = $1 ORDER BY created_at DESC LIMIT 20`,
                    [userId]
                ),
            ]);

            verification = {
                active_levels: levels.rows.map((r) => ({
                    level: Number(r.verification_level),
                    name: label('verification_level', r.verification_level),
                    verified_at: r.verified_at,
                    valid_until: r.valid_until,
                })),
                pending_approvals: pending.rows.map((r) => ({
                    approval_id: r.id,
                    type: r.approval_type === 11 ? 'B1'
                        : (r.approval_type === 12 ? 'B2' : 'C1'),
                    status: label('approval_status', r.approval_status),
                    requested_level: r.request_data?.requested_level ?? null,
                    created_at: r.created_at,
                    expires_at: r.expires_at,
                })),
                documents: docs.rows.map((r) => ({
                    id: r.id,
                    country_code: Number(r.country_code),
                    country: label('country_code', r.country_code),
                    document_type: label('document_type', r.document_type),
                    document_number: r.document_number,
                    verification_status: label('verification_status', r.verification_status),
                    valid_from: r.valid_from,
                    valid_until: r.valid_until,
                    reviewed_at: r.reviewed_at,
                    rejection_reason: r.rejection_reason,
                })),
            };
        }

        const roles = await buildUserRoles(userId);

        // 5) Aktif modüller — şimdilik 12_user.json'daki 5 modül (hepsi açık).
        //    İleride system_feature_flags ile filtrelenebilir.
        const active_modules = [
            'USER_ACCOUNT', 'USER_WALLET', 'USER_MARKETPLACE',
            'USER_SOCIAL', 'USER_INSTITUTION',
        ];

        // 6) Birleştir — Postgres kritik alanlar kazanır, Mongo extra sağlar
        const user = {
            id: u.id,
            email: u.email,
            user_name: u.user_name,
            full_name: u.full_name,
            phone_no: u.phone_no,
            is_active: u.is_active,
            is_private: u.is_private,
            provisioning_status: label('provisioning_status', u.provisioning_status),
            gender: label('gender', u.gender),
            birth_date: u.birth_date,
            nationality_country_code: u.nationality_country_code == null
                ? null : Number(u.nationality_country_code),
            nationality_country: label('country_code', u.nationality_country_code),
            created_at: u.created_at,

            // Mongo extra.profile (varsa) — avatar, bio, preferences, serbest extra
            profile: mongo ? {
                avatar_url: mongo.profile?.avatarUrl ?? mongo.avatarUrl ?? null,
                bio: mongo.profile?.bio ?? mongo.bio ?? null,
                preferences: mongo.profile?.preferences ?? mongo.preferences ?? {},
                extra: mongo.profile ?? null,
                synced_at: mongo.syncedAt ?? null,
                sync_seq: mongo.syncSeq ?? null,
            } : null,

            wallets: w.map((x) => ({
                id: x.id,
                wallet_number: x.wallet_number,
                wallet_type: label('wallet_type', x.wallet_type),
                currency: Number(x.currency),
                currency_code: label('currency_code', x.currency),
                balance: String(x.balance),
                wallet_status: label('wallet_status', x.wallet_status),
                created_at: x.created_at,
            })),

            verification,
            active_modules,
            roles,
        };

        return { user };
    }

    // ============================================================
    // PROFİL GÜNCELLEME — sadece izin verilen alanlar
    // ============================================================
    // İzin verilen: full_name, birth_date, gender, nationality_country_code, is_private
    // Yasak: user_name, email, phone_no (ayrı akışlar), password_hash, digital_pin
    async function updateProfile({ userId, fields }) {
        const allowed = {
            full_name: 'string',
            birth_date: 'date',
            gender: 'enum:gender',
            nationality_country_code: 'enum:country_code',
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
            } else if (allowed[k].startsWith('enum:')) {
                const enumName = allowed[k].slice(5);
                updates[k] = enums().toValue(enumName, v);   // label -> smallint
            } else if (allowed[k] === 'boolean') {
                updates[k] = Boolean(v);
            } else if (allowed[k] === 'date') {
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
            await client.query(
                `UPDATE nolbir_flutter.users SET ${setClause} WHERE id = $${cols.length + 1}`,
                [...vals, userId]
            );
            await client.query('COMMIT');
        } catch (err) {
            if (err.code === '23514') {
                throw Object.assign(new Error('Doğum tarihi geçerli değil (18 yaşından küçük olamaz).'),
                    { statusCode: 400, code: 'INVALID_BIRTH_DATE' });
            }
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }

        // Güncel kapsamlı profili dön
        return buildProfileResponse(userId);
    }

    return {
        buildProfileResponse,
        updateProfile,
        readMongoProfile,
    };
}

module.exports = profileService;