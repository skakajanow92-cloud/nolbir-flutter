// src/services/profile_service.js
//
// Kapsamlı profil cevabı — TEK fonksiyon: buildProfileResponse(userId).
// me / login / register / updateProfile / confirmEmailChange / confirmPhoneChange
// hepsi bunu çağırır. Flutter tek tip UserProfile modeli kullanır.
//
// Enum dönüşümü: fastify.enums.decodeRow(tableName, row) — smallint -> string.
// Postgres tek doğruluk kaynağı; Mongo sadece extra.profile (hızlı okuma kopyası).
// wallets.balance Mongo'da exclude — bakiye HER ZAMAN PG'den okunur.

const graphService = require('./graph_service');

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
        const { rows: shareholderRows } = await pg().query(
            `SELECT s.institution_id, s.share_percentage, s.partner_type,
                s.board_member, i.institution_name
           FROM nolbir_flutter.institution_shareholders s
           JOIN nolbir_flutter.institutions i ON i.id = s.institution_id
          WHERE s.user_id = $1 AND s.is_active = true AND s.share_percentage > 0
          ORDER BY s.share_percentage DESC`,
            [userId]
        );

        // 3) Kurum çalışanı mı? (worker_institution_positions)
        const { rows: employeeRows } = await pg().query(
            `SELECT p.institution_id, i.institution_name,
                p.position_type, p.job_title, p.work_mode
           FROM nolbir_flutter.worker_institution_positions p
           JOIN nolbir_flutter.institutions i ON i.id = p.institution_id
          WHERE p.user_id = $1 AND p.is_active = true`,
            [userId]
        );


        // 4) İçerik/finansal moderatör — SQL fonksiyonlarından
        const { rows: modRows } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_content_moderator($1)   AS is_content_moderator,
            nolbir_flutter.fn_is_financial_moderator($1) AS is_financial_moderator,
            nolbir_flutter.fn_is_moderator($1)           AS is_moderator,
            nolbir_flutter.fn_is_platform_admin($1)      AS is_platform_admin`,
            [userId]
        );
        const mod = modRows[0] || {};

        // B1 doğrulaması var mı?
        const { rows: b1Rows } = await pg().query(
            `SELECT EXISTS (
                SELECT 1 FROM nolbir_flutter.user_verification_levels
                WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
            ) AS has_b1`,
            [userId]
        );
        const hasB1 = b1Rows[0]?.has_b1 === true;

        // Platform doğrulama yetkisi (3204 = VERIFICATION_LEVEL_GRANT)
        const { rows: verPerm } = await pg().query(
            `SELECT EXISTS (
                SELECT 1 FROM unnest(
                ARRAY(
                    SELECT i.id FROM nolbir_flutter.institutions i
                    JOIN nolbir_flutter.institution_licenses l ON l.institution_id = i.id
                    WHERE l.license_type IN (0,1,2) AND l.license_status = 0 AND i.is_active
                )
            ) AS inst_id
                WHERE fn_user_has_permission($1, inst_id, 3204::smallint)
            ) AS has`,
            [userId]
        );
        const canVerifyUsers = verPerm[0]?.has === true;

        return {
            worker: worker ? {
                id: worker.id,
                worker_name: worker.worker_name,
                is_verified: worker.is_verified,
                rating: worker.rating != null ? Number(worker.rating) : null,
            } : null,

            shareholdings: shareholderRows.map((r) => ({
                institution_id: r.institution_id,
                institution_name: r.institution_name,
                share_percentage: Number(r.share_percentage),
                partner_type: r.partner_type,
                board_member: r.board_member,
            })),

            employments: employeeRows.map((r) => ({
                institution_id: r.institution_id,
                institution_name: r.institution_name,
                position_type: r.position_type,
                job_title: r.job_title,
                work_mode: r.work_mode,
            })),

            flags: {
                is_worker: worker != null,
                is_verified_worker: worker?.is_verified === true,
                is_shareholder: shareholderRows.length > 0,
                is_employee: employeeRows.length > 0,
                is_platform_admin: mod.is_platform_admin === true,
                is_moderator: mod.is_moderator === true,
                is_content_moderator: mod.is_content_moderator === true,
                is_financial_moderator: mod.is_financial_moderator === true,
                can_verify_users: canVerifyUsers,
                has_b1: hasB1,
            },

            wallet_capabilities: {
                can_open_user_wallet: hasB1,
                can_open_worker_wallet: worker != null,
                can_open_institution_wallet: false,
            },
        };
    }

    // ============================================================
    // ETKİLEŞİM ÖZETİ — sosyal istatistikler + takip önerileri
    // ============================================================
    // `buildProfileResponse` içinde çağrılır. Referans mekanizması henüz
    // yok — `referrals: []` ve `total_referrals: 0` döner. Takip önerileri
    // `graph_service`'ten (Neo4j) gelir — `suggestFollows`.
    async function buildEngagementSummary(userId) {

        // 1) Takipçi/takip sayıları (user_follows)
        const { rows: followRows } = await pg().query(
            `SELECT
            (SELECT COUNT(*) FROM nolbir_flutter.user_follows
              WHERE following_id = $1 AND follow_status = 0) AS followers_count,
            (SELECT COUNT(*) FROM nolbir_flutter.user_follows
              WHERE follower_id = $1 AND follow_status = 0) AS following_count`,
            [userId]
        );
        const f = followRows[0] || { followers_count: 0, following_count: 0 };

        // 1b) Arkadaş sayısı (friendships, status=0)
        const { rows: friendRows } = await pg().query(
            `SELECT COUNT(*)::int AS friend_count
       FROM nolbir_flutter.friendships
      WHERE (user_a_id = $1 OR user_b_id = $1) AND status = 0`,
            [userId]
        );
        const fr = friendRows[0] || { friend_count: 0 };

        // 2) Gönderi/izlenim/yorum toplamları (social_posts)
        const { rows: postRows } = await pg().query(
            `SELECT
            COUNT(*)::int AS total_posts,
            COALESCE(SUM(view_count), 0)::int AS total_impressions,
            COALESCE(SUM(comment_count), 0)::int AS total_comments
         FROM nolbir_flutter.social_posts
         WHERE author_user_id = $1 AND deleted_at IS NULL`,
            [userId]
        );
        const p = postRows[0] || { total_posts: 0, total_impressions: 0, total_comments: 0 };

        // 3) Toplam tartışma (reply) — social_post_comments parent_comment_id IS NOT NULL
        const { rows: replyRows } = await pg().query(
            `SELECT COUNT(*)::int AS total_replies
         FROM nolbir_flutter.social_post_comments c
         JOIN nolbir_flutter.social_posts p ON p.id = c.post_id
         WHERE p.author_user_id = $1
           AND c.parent_comment_id IS NOT NULL
           AND c.comment_status = 0`,
            [userId]
        );
        const r = replyRows[0] || { total_replies: 0 };

        // 4) En çok tartışılan 5 gönderi
        const { rows: topRows } = await pg().query(
            `SELECT p.id, p.caption, p.comment_count, p.view_count,
                (SELECT COUNT(*) FROM nolbir_flutter.social_post_comments c
                 WHERE c.post_id = p.id AND c.parent_comment_id IS NOT NULL
                   AND c.comment_status = 0) AS reply_count
         FROM nolbir_flutter.social_posts p
         WHERE p.author_user_id = $1 AND p.deleted_at IS NULL
           AND p.comment_count > 0
         ORDER BY p.comment_count DESC
         LIMIT 5`,
            [userId]
        );

        // 5) Takip önerileri — graph_service (Neo4j) suggestFollows
        let suggestedFollows = [];
        try {
            // buildEngagementSummary içinde:
            const graphSvc = graphService(fastify);
            const followsResult = await graphSvc.suggestFollows({
                requesterUserId: userId,
                limit: 10,
            });
            suggestedFollows = (followsResult.items || []).map((it) => ({
                user_id: Number(it.userId ?? it.user_id ?? 0),
                user_name: it.userName ?? it.user_name ?? '',
                source_count: Number(it.sourceCount ?? it.source_count ?? 0),
            }));
        } catch (e) {
            fastify.log.warn({ err: e.message, userId }, 'suggestFollows başarısız, boş dönülüyor');
            suggestedFollows = [];
        }

        return {
            summary: {
                follower_count: Number(f.followers_count),
                following_count: Number(f.following_count),
                friend_count: Number(fr.friend_count),
                total_posts: Number(p.total_posts),
                total_impressions: Number(p.total_impressions),
                total_comments: Number(p.total_comments),
                total_replies: Number(r.total_replies),
                total_referrals: 0,
            },
            top_discussions: topRows.map((row) => ({
                id: row.id,
                post_caption: row.caption || '',
                comment_count: Number(row.comment_count),
                reply_count: Number(row.reply_count),
                impression_count: Number(row.view_count),
            })),
            referrals: [],   // referral mekanizması henüz yok
            suggested_follows: suggestedFollows,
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

        // 3b) Galeri primary foto (profil kartı arkaplanı için)
        const { rows: galleryRows } = await pg().query(
            `SELECT g.id, g.media_asset_id, g.slot_no
                FROM nolbir_flutter.user_gallery_photos g
                WHERE g.user_id = $1 AND g.slot_status = 0 AND g.is_primary = true
                LIMIT 1`,
            [userId]
        );
        let gallery = null;
        if (galleryRows[0]) {
            const g = galleryRows[0];
            let primaryUrl = null;
            try {
                const u = await fastify.files.asset.getUrl(g.media_asset_id, { requesterUserId: userId });
                primaryUrl = u.url;
            } catch (e) {
                fastify.log.warn({ err: e.message, assetId: g.media_asset_id }, 'gallery primary URL alınamadı');
            }
            gallery = {
                primary_gallery_photo_id: g.id,
                primary_media_asset_id: g.media_asset_id,
                primary_url: primaryUrl,
                slot_no: Number(g.slot_no),
            };
        }

        // 3c) Kullanıcının kanalları (özet — videolar lazy)
        const { rows: channelRows } = await pg().query(
            `SELECT c.id, c.channel_name, c.channel_handle, c.description,
                    c.avatar_media_id, c.subscriber_count, c.video_count,
                    c.is_public, c.created_at
               FROM nolbir_flutter.channels c
              WHERE c.owner_user_id = $1 AND c.is_active = true
              ORDER BY c.created_at DESC`,
            [userId]
        );
        const channels = [];
        for (const c of channelRows) {
            let avatarUrl = null;
            if (c.avatar_media_id) {
                try {
                    const u = await fastify.files.asset.getUrl(c.avatar_media_id, { requesterUserId: userId });
                    avatarUrl = u.url;
                } catch (e) { /* yoksay */ }
            }
            channels.push({
                channel_id: c.id,
                channel_name: c.channel_name,
                channel_handle: c.channel_handle,
                description: c.description,
                avatar_url: avatarUrl,
                subscriber_count: Number(c.subscriber_count),
                video_count: Number(c.video_count),
                is_public: c.is_public,
                created_at: c.created_at,
            });
        }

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

        const engagement = await buildEngagementSummary(userId);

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
                tagline: mongo.profile?.tagline ?? null,
                sexual_orientation: label('sexual_orientation', mongo.profile?.sexual_orientation),
                relationship_goal: label('relationship_goal', mongo.profile?.relationship_goal),
                interests: Array.isArray(mongo.profile?.interests)
                    ? mongo.profile.interests.map((t) => ({
                        id: t.id ?? null,
                        category: label('interest_category', t.category),
                        label: t.label ?? '',
                    }))
                    : [],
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
            gallery,
            channels,
            verification,
            active_modules,
            roles,
            engagement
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

    // ============================================================
    // KULLANICI PUBLIC PROFİLİ
    // ============================================================
    // is_private ise: sadece kendisi veya arkadaşı görebilir.
    // Arkadaşlık kontrolü Postgres'ten (friendships tablosu).
    async function getPublicUserProfile({ userId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT id, user_name, full_name, is_active, is_private, created_at
           FROM nolbir_flutter.users WHERE id = $1`,
            [userId]
        );
        if (!rows[0] || !rows[0].is_active) {
            throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        }
        const u = rows[0];

        // is_private ise: sadece kendisi veya arkadaşı görebilir
        if (u.is_private && Number(userId) !== requesterUserId) {
            const { rows: fr } = await pg().query(
                `SELECT 1 FROM nolbir_flutter.friendships
              WHERE user_a_id = LEAST($1, $2) AND user_b_id = GREATEST($1, $2) AND status = 0
              LIMIT 1`,
                [userId, requesterUserId || 0]
            );
            if (!fr[0]) {
                return {
                    user_id: Number(u.id),
                    is_private: true,
                    message: 'Bu hesap gizli. Profili görmek için arkadaş olmalısınız.',
                };
            }
        }

        // Public profil detayları
        const { rows: extra } = await pg().query(
            `SELECT
            (SELECT COUNT(*) FROM nolbir_flutter.user_gallery_photos
             WHERE user_id = $1 AND slot_status = 0) AS gallery_count,
            (SELECT COUNT(*) FROM nolbir_flutter.institution_shareholders
             WHERE user_id = $1 AND is_active) AS partner_institutions,
            (SELECT COUNT(*) FROM nolbir_flutter.worker_institution_positions
             WHERE user_id = $1 AND is_active) AS worker_positions,
            (SELECT COUNT(*) FROM nolbir_flutter.friendships
             WHERE (user_a_id = $1 OR user_b_id = $1) AND status = 0) AS friend_count,
            (SELECT COUNT(*) FROM nolbir_flutter.channels
             WHERE owner_user_id = $1 AND is_active = true) AS channel_count
        `,
            [userId]
        );
        const e = extra[0];

        return {
            user_id: Number(u.id),
            user_name: u.user_name,
            full_name: u.full_name,
            is_private: u.is_private,
            gallery_count: Number(e.gallery_count),
            partner_institutions: Number(e.partner_institutions),
            worker_positions: Number(e.worker_positions),
            friend_count: Number(e.friend_count),
            channel_count: Number(e.channel_count),
            created_at: u.created_at,
        };
    }

    // ============================================================
    // PROFİL EXTRA GÜNCELLEME — sadece Mongo extra.profile
    // ============================================================
    // PG'ye DOKUNMAZ. bio, tagline, sexual_orientation, relationship_goal,
    // interests → user_profiles.profile (Mongo extra). Kategorik alanlar
    // (sexual_orientation, relationship_goal, interests[].category) smallint
    // enum code olarak saklanır; API'den label alınır → toValue ile code'a çevrilir.
    async function updateProfileExtra({ userId, fields }) {
        const allowed = {
            bio: 'string:500',
            tagline: 'string:200',
            sexual_orientation: 'enum:sexual_orientation',
            relationship_goal: 'enum:relationship_goal',
            interests: 'interests',
        };

        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`),
                    { statusCode: 400, code: 'FIELD_NOT_ALLOWED', details: { field: k } });
            }
            if (v === undefined) continue;

            if (allowed[k].startsWith('enum:')) {
                if (v === null || v === '') {
                    updates[k] = null;
                } else {
                    const enumName = allowed[k].slice(5);
                    updates[k] = enums().toValue(enumName, v);   // label -> smallint
                }
            } else if (allowed[k] === 'interests') {
                if (v === null) {
                    updates[k] = [];
                } else if (!Array.isArray(v)) {
                    throw Object.assign(new Error('interests bir dizi olmalı.'),
                        { statusCode: 400, code: 'INVALID_FIELD', details: { field: k } });
                } else if (v.length > 50) {
                    throw Object.assign(new Error('En fazla 50 ilgi alanı eklenebilir.'),
                        { statusCode: 400, code: 'TOO_MANY_INTERESTS' });
                } else {
                    updates[k] = v.map((t, idx) => {
                        if (!t || typeof t !== 'object') {
                            throw Object.assign(new Error(`interests[${idx}] geçersiz.`),
                                { statusCode: 400, code: 'INVALID_FIELD', details: { field: k, index: idx } });
                        }
                        const catCode = enums().toValue('interest_category', t.category);
                        return {
                            id: t.id != null ? String(t.id).slice(0, 50) : `int_${idx}_${Date.now()}`,
                            category: catCode,
                            label: String(t.label ?? '').slice(0, 100),
                        };
                    });
                }
            } else if (allowed[k].startsWith('string:')) {
                const max = Number(allowed[k].split(':')[1]);
                if (v === null || v === '') {
                    updates[k] = null;
                } else {
                    const s = String(v);
                    if (s.length > max) {
                        throw Object.assign(new Error(`${k} en fazla ${max} karakter olabilir.`),
                            { statusCode: 400, code: 'FIELD_TOO_LONG', details: { field: k } });
                    }
                    updates[k] = s;
                }
            }
        }

        if (Object.keys(updates).length === 0) {
            throw Object.assign(new Error('Değiştirilecek alan yok.'), { statusCode: 400 });
        }

        // Kullanıcı aktif mi?
        const { rows: u } = await pg().query(
            `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 LIMIT 1`,
            [userId]
        );
        if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!u[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });

        // Read-modify-write: writeExtra $set: { profile } shallow — tüm object'i göndermek gerek
        const mongo = await readMongoProfile(userId);
        const currentProfile = (mongo && typeof mongo.profile === 'object' && mongo.profile) ? mongo.profile : {};
        const merged = { ...currentProfile, ...updates };

        const out = await fastify.docs.writeExtra('user_profiles', [userId], { profile: merged });
        if (!out || out.matched === 0) {
            // Doküman henüz sync edilmemiş olabilir (yeni kullanıcı) — uyar, sessiz geçme
            throw Object.assign(new Error('Profil kaydı bulunamadı (Mongo sync gecikmesi olabilir, tekrar deneyin).'),
                { statusCode: 409, code: 'PROFILE_NOT_SYNCED' });
        }

        return buildProfileResponse(userId);
    }

    return {
        buildProfileResponse,
        updateProfile,
        readMongoProfile,
        getPublicUserProfile,
        updateProfileExtra
    };
}

module.exports = profileService;