// src/services/verification_service.js
// A2 / B1 / B2 / C1 doğrulama + email/phone değişimi. A1 register içinde (auth_service).
// Belge yükleme: fastify.files.asset.create (karantina) + promote. enum: fastify.enums.

const crypto = require('crypto');

function verificationService(fastify) {
    const pg = () => fastify.pg;
    const enums = () => fastify.enums;
    const label = (enumName, code) => (code === null || code === undefined ? null : enums().toLabel(enumName, Number(code)));
    const hashToken = (t) => crypto.createHash('sha256').update(String(t)).digest('hex');

    // ============================================================
    // A2: TELEFON DOĞRULAMA
    // ============================================================
    async function requestPhoneVerification({ userId, phoneNo }) {
        if (!phoneNo || String(phoneNo).trim() === '') {
            throw Object.assign(new Error('Telefon numarası zorunlu.'), { statusCode: 400, code: 'PHONE_REQUIRED' });
        }
        const normalized = String(phoneNo).trim();
        if (normalized.length < 7 || normalized.length > 20) {
            throw Object.assign(new Error('Telefon 7-20 karakter olmalı.'), { statusCode: 400, code: 'INVALID_PHONE' });
        }

        // Bu telefon başka bir kullanıcıda kayıtlı mı?
        const { rows: clash } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.users WHERE phone_no = $1 AND id <> $2 LIMIT 1`,
            [normalized, userId]
        );
        if (clash[0]) {
            throw Object.assign(new Error('Bu telefon başka bir hesapta kullanılıyor.'), {
                statusCode: 409, code: 'PHONE_TAKEN',
            });
        }

        // Kullanıcı var mı?
        const { rows: u } = await pg().query(
            `SELECT id FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });

        const code = String(Math.floor(100000 + Math.random() * 900000));
        const codeHash = hashToken(code);

        await pg().query(
            `INSERT INTO nolbir_flutter.phone_verifications (user_id, phone_no, code_hash)
         VALUES ($1, $2, $3)`, [userId, normalized, codeHash]
        );
        fastify.log.info({ userId, phone_no: normalized, code }, '📱 SMS doğrulama kodu');
        const out = { sent: true, phone_no: normalized };
        if (process.env.NODE_ENV !== 'production') out.code = code;
        return out;
    }

    async function verifyPhone({ userId, code }) {
        const isProduction = process.env.NODE_ENV === 'production';
        fastify.log.info({ userId, code, nodeEnv: process.env.NODE_ENV }, '🔍 verifyPhone çağrıldı');

        // Development: sadece "boş değil" kontrolü
        if (!isProduction) {
            if (code === undefined || code === null || String(code).trim() === '') {
                throw Object.assign(new Error('Kod alanı boş olamaz.'), { statusCode: 400, code: 'CODE_REQUIRED' });
            }
            const client = await pg().connect();
            try {
                await client.query('BEGIN');
                const { rows: u } = await client.query(
                    `SELECT id FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [userId]
                );
                if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });

                // Son bekleyen phone_verification kaydını al
                const { rows: pv } = await client.query(
                    `SELECT id, phone_no FROM nolbir_flutter.phone_verifications
                  WHERE user_id = $1 AND verified_at IS NULL
                  ORDER BY created_at DESC LIMIT 1 FOR UPDATE`,
                    [userId]
                );
                if (!pv[0]) {
                    throw Object.assign(new Error('Önce telefon numarası gönderin (requestPhoneVerification).'),
                        { statusCode: 400, code: 'NO_PENDING_PHONE' });
                }
                const phoneNo = pv[0].phone_no;

                // A1 kontrolü
                const { rows: a1 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 0 AND level_status = 0`, [userId]
                );
                if (!a1[0]) {
                    throw Object.assign(new Error('A2 için önce A1 (email) doğrulaması tamamlanmalı.'),
                        { statusCode: 409, code: 'A1_REQUIRED' });
                }

                // Zaten A2 var mı?
                const { rows: a2 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 1 AND level_status = 0`, [userId]
                );
                if (a2[0]) {
                    await client.query('COMMIT');
                    return { user_id: userId, phone_no: phoneNo, verified: true, already_verified: true, mode: 'development' };
                }

                // A2 seviyesini ekle
                await client.query(
                    `INSERT INTO nolbir_flutter.user_verification_levels
                    (user_id, verification_level, level_status, verified_at)
                 VALUES ($1, 1, 0, CURRENT_TIMESTAMP)
                 ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`, [userId]
                );

                // phone_verifications.verified_at güncelle
                await client.query(
                    `UPDATE nolbir_flutter.phone_verifications
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`, [pv[0].id]
                );

                // users.phone_no güncelle
                await client.query(
                    `UPDATE nolbir_flutter.users SET phone_no = $1 WHERE id = $2`,
                    [phoneNo, userId]
                );

                await client.query('COMMIT');
                return { user_id: userId, phone_no: phoneNo, verified: true, mode: 'development' };
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        }

        // Production: kod karşılaştırması
        if (!code) throw Object.assign(new Error('Kod gerekli.'), { statusCode: 400 });
        const codeHash = hashToken(code);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, phone_no, expires_at, verified_at, attempts
                   FROM nolbir_flutter.phone_verifications
                  WHERE user_id = $1 AND code_hash = $2 AND verified_at IS NULL
                  ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [userId, codeHash]
            );
            const pv = rows[0];
            if (!pv) throw Object.assign(new Error('Kod geçersiz.'), { statusCode: 400, code: 'INVALID_CODE' });
            if (new Date(pv.expires_at) < new Date()) {
                throw Object.assign(new Error('Kodun süresi dolmuş.'), { statusCode: 400, code: 'EXPIRED' });
            }
            if (pv.attempts >= 5) {
                throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429, code: 'TOO_MANY_ATTEMPTS' });
            }
            await client.query(
                `UPDATE nolbir_flutter.phone_verifications
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`, [pv.id]
            );
            await client.query('COMMIT');
            return { user_id: pv.user_id, phone_no: pv.phone_no, verified: true, mode: 'production' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // B1 / B2 — ORTAK YARDIMCI
    // ============================================================
    // Belgeyi MinIO'ya yükle (karantina), scan_result=1 (CLEAN) olarak işaretle ve promote et.
    // (Güvenlik taraması worker'ı ayrı; burada basitlik için doğrudan promote.)
    async function uploadDocument({ userId, file, bucket = 'media-private' }) {
        // media_assets.category: 0 = ID_DOCUMENT (enum_maps.media_category)
        const created = await fastify.files.asset.create({
            ownerUserId: userId,
            category: 0,
            mimeTypeCode: 4,          // PDF (enum_maps.mime_type — örnek; gerçek kod ilgili enum'dan)
            contentType: file.mimetype || 'application/pdf',
            fileName: file.fileName || 'id_document.pdf',
            body: file.buffer,
        });
        // Tarama temiz varsay (dev/test). Production'da worker scan_result yazar.
        await pg().query(
            `UPDATE nolbir_flutter.media_assets
                SET scan_result = 1, scanned_at = CURRENT_TIMESTAMP
              WHERE id = $1`, [created.assetId]
        );
        // promote: karantina → hedef
        await fastify.files.asset.promote(created.assetId, bucket);
        return created.assetId;
    }

    async function requestDocumentVerification({ userId, files, fields, targetLevel }) {
        if (!files.id_document) {
            throw Object.assign(new Error('id_document zorunlu (PASSPORT veya RESIDENCE_PERMIT).'),
                { statusCode: 400, code: 'DOC_REQUIRED' });
        }
        const documentType = Number(fields.document_type ?? 0);   // 0=PASSPORT, 2=RESIDENCE_PERMIT
        if (![0, 2].includes(documentType)) {
            throw Object.assign(new Error(`B${targetLevel - 1} için document_type 0 (PASSPORT) veya 2 (RESIDENCE_PERMIT) olmalı.`),
                { statusCode: 400, code: 'INVALID_DOC_TYPE' });
        }
        const countryCode = Number(fields.country_code ?? 0);
        const documentNumber = String(fields.document_number || '').trim();
        if (!documentNumber) {
            throw Object.assign(new Error('document_number zorunlu.'), { statusCode: 400, code: 'DOC_NUMBER_REQUIRED' });
        }
        const validFrom = fields.valid_from || null;
        const validUntil = fields.valid_until || null;
        const approvalType = targetLevel === 2 ? 11 : 12;       // 11=B1, 12=B2
        const requestedLevel = targetLevel;                      // 2=B1, 3=B2

        const birthDate = fields.birth_date || null;   // YYYY-MM-DD
        const nationalityCountryCode = fields.nationality_country_code != null
            ? Number(fields.nationality_country_code)
            : null;

        // B1 için birth_date zorunlu (18+ yaş kontrolü ve belge karşılaştırması için)
        if (targetLevel === 2 && !birthDate) {
            throw Object.assign(new Error('B1 için doğum tarihi (birth_date) zorunlu.'),
                { statusCode: 400, code: 'BIRTH_DATE_REQUIRED' });
        }
        // YYYY-MM-DD format kontrolü
        if (birthDate && !/^\d{4}-\d{2}-\d{2}$/.test(String(birthDate))) {
            throw Object.assign(new Error('birth_date YYYY-MM-DD formatında olmalı.'),
                { statusCode: 400, code: 'INVALID_BIRTH_DATE' });
        }
        // 18+ yaş kontrolü (DB constraint de var ama erken hata dönelim)
        if (birthDate) {
            const age = new Date().getFullYear() - new Date(birthDate).getFullYear();
            if (age < 18) {
                throw Object.assign(new Error('18 yaşından küçük kullanıcılar doğrulanamaz.'),
                    { statusCode: 400, code: 'UNDERAGE' });
            }
        }

        const mediaAssetId = await uploadDocument({ userId, file: files.id_document });

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Kullanıcı aktif değil.'), { statusCode: 403 });

            // Ön koşul: B1 için A2; B2 için B1
            if (targetLevel === 2) {
                const { rows: a2 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                      WHERE user_id = $1 AND verification_level = 1 AND level_status = 0
                        AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`, [userId]
                );
                if (!a2[0]) {
                    throw Object.assign(new Error('B1 için önce A2 (telefon) doğrulaması gerekli.'),
                        { statusCode: 409, code: 'A2_REQUIRED' });
                }
            } else {
                const { rows: b1 } = await client.query(
                    `SELECT 1 FROM nolbir_flutter.user_verification_levels
                      WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                        AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`, [userId]
                );
                if (!b1[0]) {
                    throw Object.assign(new Error('B2 için önce B1 doğrulaması tamamlanmalı.'),
                        { statusCode: 409, code: 'B1_REQUIRED' });
                }
            }

            // Bekleyen approval var mı?
            const { rows: pend } = await client.query(
                `SELECT id FROM nolbir_flutter.approvals
                  WHERE approval_type = $1 AND approval_status = 0
                    AND (request_data ->> 'target_user_id')::int = $2 LIMIT 1`,
                [approvalType, userId]
            );
            if (pend[0]) {
                throw Object.assign(new Error(`Zaten bekleyen bir B${targetLevel - 1} başvurunuz var.`),
                    { statusCode: 409, code: `B${targetLevel - 1}_ALREADY_PENDING` });
            }

            // Zaten aktif mi?
            const { rows: active } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = $2 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`,
                [userId, targetLevel]
            );
            if (active[0]) {
                throw Object.assign(new Error(`Zaten aktif bir B${targetLevel - 1} doğrulamanız var.`),
                    { statusCode: 409, code: `B${targetLevel - 1}_ALREADY_ACTIVE` });
            }

            // 1) Belgeyi yükle + media_assets kaydı aç (transaction dışı — MinIO)
            // const mediaAssetId = await uploadDocument({ userId, file: files.id_document });

            // 2) user_country_documents — PENDING
            const { rows: ucd } = await client.query(
                `INSERT INTO nolbir_flutter.user_country_documents
                    (user_id, country_code, document_type, document_number, media_asset_id,
                     valid_from, valid_until, verification_status)
                 VALUES ($1, $2, $3, $4, $5, $6, $7, 0)
                 RETURNING id`,
                [userId, countryCode, documentType, documentNumber, mediaAssetId, validFrom, validUntil]
            );

            // 3) approvals — PENDING
            const { rows: ap } = await client.query(
                `INSERT INTO nolbir_flutter.approvals
                    (requester_root_id, requester_role, approval_type, approval_status,
                     approval_threshold, request_data, expires_at)
                 VALUES ($1, 0, $2, 0, 1.0000, $3::jsonb, CURRENT_TIMESTAMP + INTERVAL '7 days')
                 RETURNING id, approval_status, expires_at`,
                [
                    userId, approvalType,
                    JSON.stringify({
                        target_user_id: userId,
                        requested_level: requestedLevel,
                        document_id: ucd[0].id,
                        media_asset_id: mediaAssetId,
                        country_code: countryCode,
                        document_type: documentType,
                        document_number: documentNumber,
                    }),
                ]
            );

            if (birthDate) {
                await client.query(
                    `UPDATE nolbir_flutter.users SET birth_date = $1 WHERE id = $2`,
                    [birthDate, userId]
                );
            }
            if (nationalityCountryCode !== null) {
                await client.query(
                    `UPDATE nolbir_flutter.users SET nationality_country_code = $1 WHERE id = $2`,
                    [nationalityCountryCode, userId]
                );
            }

            await client.query('COMMIT');
            return {
                approval_id: ap[0].id,
                approval_status: label('approval_status', ap[0].approval_status),
                expires_at: ap[0].expires_at,
                document_id: ucd[0].id,
                media_asset_id: mediaAssetId,
                requested_level: requestedLevel,
                requested_level_name: label('verification_level', requestedLevel),
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    const requestB1Verification = ({ userId, files, fields }) =>
        requestDocumentVerification({ userId, files, fields, targetLevel: 2 });
    const requestB2Verification = ({ userId, files, fields }) =>
        requestDocumentVerification({ userId, files, fields, targetLevel: 3 });

    // ============================================================
    // C1 — CANLI GÖRÜŞME BAŞVURUSU
    // ============================================================
    async function requestC1Verification({ userId, fields }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows: u } = await client.query(
                `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1 FOR UPDATE`, [userId]
            );
            if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
            if (!u[0].is_active) throw Object.assign(new Error('Kullanıcı aktif değil.'), { statusCode: 403 });

            // B1 + B2 aktif olmalı
            const { rows: b1 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`, [userId]
            );
            if (!b1[0]) {
                throw Object.assign(new Error('C1 için önce B1 doğrulaması tamamlanmalı.'),
                    { statusCode: 409, code: 'B1_REQUIRED' });
            }
            const { rows: b2 } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 3 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`, [userId]
            );
            if (!b2[0]) {
                throw Object.assign(new Error('C1 için önce B2 doğrulaması tamamlanmalı.'),
                    { statusCode: 409, code: 'B2_REQUIRED' });
            }
            const { rows: active } = await client.query(
                `SELECT 1 FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND verification_level = 4 AND level_status = 0
                    AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) LIMIT 1`, [userId]
            );
            if (active[0]) {
                throw Object.assign(new Error('Zaten aktif bir C1 doğrulamanız var.'),
                    { statusCode: 409, code: 'C1_ALREADY_ACTIVE' });
            }
            const { rows: pend } = await client.query(
                `SELECT id FROM nolbir_flutter.approvals
                  WHERE approval_type = 13 AND approval_status = 0
                    AND (request_data ->> 'target_user_id')::int = $1 LIMIT 1`, [userId]
            );
            if (pend[0]) {
                throw Object.assign(new Error('Zaten bekleyen bir C1 başvurunuz var.'),
                    { statusCode: 409, code: 'C1_ALREADY_PENDING' });
            }

            const userNote = fields?.note ? String(fields.note).slice(0, 500) : null;
            const { rows: ap } = await client.query(
                `INSERT INTO nolbir_flutter.approvals
                    (requester_root_id, requester_role, approval_type, approval_status,
                     approval_threshold, request_data, expires_at)
                 VALUES ($1, 0, 13, 0, 1.0000, $2::jsonb, CURRENT_TIMESTAMP + INTERVAL '14 days')
                 RETURNING id, approval_status, expires_at, created_at`,
                [userId, JSON.stringify({ target_user_id: userId, requested_level: 4, user_note: userNote })]
            );

            // DEV: otomatik onay (C1 için canlı görüşme akışı henüz yok)
            const c1AutoApprove = process.env.NODE_ENV !== 'production';
            if (c1AutoApprove) {
                await client.query(
                    `UPDATE nolbir_flutter.approvals
                        SET approval_status = 1, decided_at = CURRENT_TIMESTAMP,
                            approve_weight = approval_threshold, total_weight = approval_threshold
                      WHERE id = $1::uuid`, [ap[0].id]
                );
                // C1 için session_id zorunlu (chk_uvl_valid) — dev'de sahte session aç
                const { rows: sess } = await client.query(
                    `INSERT INTO nolbir_flutter.identity_verification_sessions
                        (target_user_id, conducted_by_user_id, verification_method, target_verification_tier,
                         session_status, conducted_at, worker_notes)
                     VALUES ($1, $1, 1, 4, 1, CURRENT_TIMESTAMP, 'DEV auto-approved')
                     RETURNING id`,
                    [userId]
                );
                await client.query(
                    `INSERT INTO nolbir_flutter.user_verification_levels
                        (user_id, verification_level, level_status, verified_at, session_id)
                     VALUES ($1, 4, 0, CURRENT_TIMESTAMP, $2)
                     ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
                    [userId, sess[0].id]
                );
                fastify.log.info({ userId, approvalId: ap[0].id }, '🟢 [DEV] C1 otomatik onaylandı');
            }

            await client.query('COMMIT');
            return {
                approval_id: ap[0].id,
                approval_status: c1AutoApprove ? 'APPROVED' : label('approval_status', ap[0].approval_status),
                requested_level: 4,
                requested_level_name: label('verification_level', 4),
                expires_at: ap[0].expires_at,
                created_at: ap[0].created_at,
                auto_approved: c1AutoApprove,
                message: c1AutoApprove
                    ? 'C1 başvurunuz alındı ve otomatik onaylandı (dev modu).'
                    : 'C1 başvurunuz alındı. Platform ekibi görüşme planlayacak.',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // DOĞRULAMA DURUMU (me içinde de kullanılabilir)
    // ============================================================
    async function getMyVerifications({ userId }) {
        const [levels, pending, docs] = await Promise.all([
            pg().query(
                `SELECT verification_level, level_status, verified_at, valid_until
                   FROM nolbir_flutter.user_verification_levels
                  WHERE user_id = $1 AND level_status = 0
                  ORDER BY verification_level`, [userId]
            ),
            pg().query(
                `SELECT id, approval_type, approval_status, request_data, created_at, expires_at
                   FROM nolbir_flutter.approvals
                  WHERE approval_type IN (11, 12, 13) AND approval_status = 0
                    AND (request_data ->> 'target_user_id')::int = $1
                  ORDER BY created_at DESC`, [userId]
            ),
            pg().query(
                `SELECT id, country_code, document_type, document_number,
                        verification_status, valid_from, valid_until, reviewed_at
                   FROM nolbir_flutter.user_country_documents
                  WHERE user_id = $1
                  ORDER BY created_at DESC LIMIT 20`, [userId]
            ),
        ]);

        return {
            active_levels: levels.rows.map((r) => ({
                level: Number(r.verification_level),
                name: label('verification_level', r.verification_level),
                verified_at: r.verified_at,
                valid_until: r.valid_until,
            })),
            pending_approvals: pending.rows.map((r) => ({
                approval_id: r.id,
                type: r.approval_type === 11 ? 'B1' : (r.approval_type === 12 ? 'B2' : 'C1'),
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
            })),
        };
    }

    // ============================================================
    // E-POSTA DEĞİŞİMİ
    // ============================================================
    async function requestEmailChange({ userId, newEmail }) {
        if (!newEmail) throw Object.assign(new Error('Yeni e-posta zorunlu.'), { statusCode: 400 });
        const normalized = String(newEmail).trim().toLowerCase();
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalized)) {
            throw Object.assign(new Error('Geçersiz e-posta.'), { statusCode: 400, code: 'INVALID_EMAIL' });
        }
        const { rows: u } = await pg().query(
            `SELECT id, email, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!u[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!u[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
        if (u[0].email.toLowerCase() === normalized) {
            throw Object.assign(new Error('Yeni e-posta mevcutla aynı.'), { statusCode: 400, code: 'SAME_EMAIL' });
        }
        const { rows: clash } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.users WHERE lower(email) = $1 AND id <> $2 LIMIT 1`,
            [normalized, userId]
        );
        if (clash[0]) {
            throw Object.assign(new Error('Bu e-posta başka bir hesapta kullanılıyor.'),
                { statusCode: 409, code: 'EMAIL_TAKEN' });
        }

        const token = crypto.randomBytes(32).toString('hex');
        const tokenHash = hashToken(token);

        await pg().query(
            `UPDATE nolbir_flutter.email_verifications SET verified_at = NULL, expires_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND verified_at IS NULL`, [userId]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.email_verifications (user_id, email, token_hash)
             VALUES ($1, $2, $3)`, [userId, normalized, tokenHash]
        );
        fastify.log.info({ userId, newEmail: normalized, token }, '📧 Email değişim doğrulama token');
        const out = { sent: true, new_email: normalized };
        if (process.env.NODE_ENV !== 'production') out.token = token;
        return out;
    }

    async function confirmEmailChange({ token }) {
        if (!token) throw Object.assign(new Error('Token zorunlu.'), { statusCode: 400 });
        const tokenHash = hashToken(token);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, email, expires_at, verified_at, attempts
                   FROM nolbir_flutter.email_verifications
                  WHERE token_hash = $1 FOR UPDATE`, [tokenHash]
            );
            const ev = rows[0];
            if (!ev) throw Object.assign(new Error('Bağlantı geçersiz.'), { statusCode: 400, code: 'INVALID_TOKEN' });
            if (ev.verified_at) throw Object.assign(new Error('Bu bağlantı zaten kullanıldı.'), { statusCode: 409 });
            if (new Date(ev.expires_at) < new Date()) {
                throw Object.assign(new Error('Bağlantının süresi dolmuş.'), { statusCode: 400, code: 'TOKEN_EXPIRED' });
            }
            if (ev.attempts >= 5) throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429 });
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
                  WHERE id = $1`, [ev.id]
            );
            await client.query(`UPDATE nolbir_flutter.users SET email = $1 WHERE id = $2`, [ev.email, ev.user_id]);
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
    // TELEFON DEĞİŞİMİ
    // ============================================================
    async function requestPhoneChange({ userId, newPhone }) {
        if (!newPhone) throw Object.assign(new Error('Yeni telefon zorunlu.'), { statusCode: 400 });
        const normalized = String(newPhone).trim();
        if (normalized.length < 7 || normalized.length > 20) {
            throw Object.assign(new Error('Telefon 7-20 karakter olmalı.'), { statusCode: 400, code: 'INVALID_PHONE' });
        }
        const { rows: u } = await pg().query(
            `SELECT id, phone_no, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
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
            throw Object.assign(new Error('Bu telefon başka bir hesapta kullanılıyor.'),
                { statusCode: 409, code: 'PHONE_TAKEN' });
        }

        const code = String(Math.floor(100000 + Math.random() * 900000));
        const codeHash = hashToken(code);
        await pg().query(
            `UPDATE nolbir_flutter.phone_verifications SET verified_at = NULL, expires_at = CURRENT_TIMESTAMP
              WHERE user_id = $1 AND verified_at IS NULL`, [userId]
        );
        await pg().query(
            `INSERT INTO nolbir_flutter.phone_verifications (user_id, phone_no, code_hash)
             VALUES ($1, $2, $3)`, [userId, normalized, codeHash]
        );
        fastify.log.info({ userId, newPhone: normalized, code }, '📱 Telefon değişim SMS kodu');
        const out = { sent: true, new_phone: normalized };
        if (process.env.NODE_ENV !== 'production') out.code = code;
        return out;
    }

    async function confirmPhoneChange({ userId, code }) {
        if (!code) throw Object.assign(new Error('Kod zorunlu.'), { statusCode: 400 });
        const codeHash = hashToken(code);
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            const { rows } = await client.query(
                `SELECT id, user_id, phone_no, expires_at, verified_at, attempts
                   FROM nolbir_flutter.phone_verifications
                  WHERE user_id = $1 AND code_hash = $2 AND verified_at IS NULL
                  ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [userId, codeHash]
            );
            const pv = rows[0];
            if (!pv) throw Object.assign(new Error('Kod geçersiz.'), { statusCode: 400, code: 'INVALID_CODE' });
            if (new Date(pv.expires_at) < new Date()) {
                throw Object.assign(new Error('Kodun süresi dolmuş.'), { statusCode: 400, code: 'EXPIRED' });
            }
            if (pv.attempts >= 5) throw Object.assign(new Error('Çok fazla deneme.'), { statusCode: 429 });
            const { rows: clash } = await client.query(
                `SELECT 1 FROM nolbir_flutter.users WHERE phone_no = $1 AND id <> $2 LIMIT 1`,
                [pv.phone_no, pv.user_id]
            );
            if (clash[0]) {
                throw Object.assign(new Error('Bu telefon artık başka bir hesapta.'),
                    { statusCode: 409, code: 'PHONE_TAKEN' });
            }
            await client.query(
                `UPDATE nolbir_flutter.phone_verifications
                    SET verified_at = CURRENT_TIMESTAMP, attempts = attempts + 1, last_attempt_at = CURRENT_TIMESTAMP
                  WHERE id = $1`, [pv.id]
            );
            await client.query(`UPDATE nolbir_flutter.users SET phone_no = $1 WHERE id = $2`, [pv.phone_no, pv.user_id]);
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

    return {
        requestPhoneVerification, verifyPhone,
        requestB1Verification, requestB2Verification, requestC1Verification,
        getMyVerifications,
        requestEmailChange, confirmEmailChange,
        requestPhoneChange, confirmPhoneChange,
    };
}

module.exports = verificationService;