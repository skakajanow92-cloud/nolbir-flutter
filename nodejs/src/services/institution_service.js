// src/services/institution_service.js
//
// Kurum yaşam döngüsü servisi:
//   - Kurum oluşturma başvurusu
//   - Platform onay/ret
//   - Ortaklık başvurusu (mevcut fn_open_partner_application)
//   - İşe alım başvurusu (mevcut sp_decide_employment_application)
//   - Kurum profili / arama
//   - Kullanıcı public profili
//
// Tüm yazma işlemleri prosedürler/fonksiyonlar üzerinden.
// Node doğrudan tablo UPDATE/INSERT yapmaz.

const crypto = require('crypto');

function institutionService(fastify) {
    const pg = () => fastify.pg;
    const files = () => fastify.files;

    async function assertUserActive(userId) {
        const { rows } = await pg().query(
            `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
        if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
    }

    // ============================================================
    // KURUM OLUŞTURMA BAŞVURUSU
    // ============================================================

    // Kurum oluşturma başvurusu aç
    async function submitFormationApplication({
        applicantUserId, institutionName, taxNumber, taxOffice, countryCode,
        registrationNumber, legalForm, boardApprovalThreshold, officeAddress,
        officeLat, officeLng, incorporationContractMediaId, tradeRegistryGazetteMediaId,
        currencyCode, licenses, partners, bankAccounts, fixedAssets,
        walletCurrencies, partnerBanks,
    }) {
        await assertUserActive(applicantUserId);

        // board_approval_threshold doğrulama
        const threshold = Number(boardApprovalThreshold ?? 0.5);
        if (!Number.isFinite(threshold) || threshold <= 0 || threshold > 1) {
            throw Object.assign(
                new Error(`board_approval_threshold 0 < x ≤ 1 olmalı (gelen: ${boardApprovalThreshold})`),
                { statusCode: 400, code: 'INVALID_THRESHOLD' }
            );
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Mevcut pending kontrolü
            const { rows: existing } = await client.query(
                `SELECT id FROM nolbir_flutter.institution_formation_applications
             WHERE applicant_user_id = $1::int AND institution_formation_application_status = 0
             LIMIT 1`, [applicantUserId]
            );
            if (existing[0]) {
                throw Object.assign(
                    new Error('Zaten bekleyen bir kurum oluşturma başvurunuz var.'),
                    { statusCode: 409, code: 'ALREADY_PENDING' });
            }

            // ★ wallet_currencies doğrulama
            let walletCurArr = Array.isArray(walletCurrencies) ? walletCurrencies.map(Number) : [];
            // Ana para birimi her zaman listede olmalı
            const mainCur = currencyCode != null ? Number(currencyCode) : null;
            if (mainCur != null && !walletCurArr.includes(mainCur)) {
                walletCurArr.unshift(mainCur);
            }
            // Geçersizleri filtrele
            walletCurArr = walletCurArr.filter(c => Number.isFinite(c) && c >= 0 && c <= 4);
            // Duplicate kaldır
            walletCurArr = Array.from(new Set(walletCurArr));

            // ★ partner_banks doğrulama
            const pbArr = Array.isArray(partnerBanks) ? partnerBanks : [];
            for (const pb of pbArr) {
                if (!pb.licensed_bank_id) {
                    throw Object.assign(
                        new Error('partner_banks[].licensed_bank_id zorunlu.'),
                        { statusCode: 400, code: 'PARTNER_BANK_ID_MISSING' });
                }
                const { rows: lb } = await client.query(
                    `SELECT id FROM nolbir_flutter.licensed_banks
                 WHERE id = $1::int AND is_active LIMIT 1`,
                    [Number(pb.licensed_bank_id)]
                );
                if (!lb[0]) {
                    throw Object.assign(
                        new Error(`Lisanslı banka bulunamadı veya pasif: ${pb.licensed_bank_id}`),
                        { statusCode: 400, code: 'LICENSED_BANK_NOT_FOUND' });
                }
            }

            // ★ Partners — email'den user_id çöz
            let resolvedPartners = [];
            if (Array.isArray(partners) && partners.length > 0) {
                const emails = partners.map(p => String(p.email || '').toLowerCase()).filter(Boolean);
                let emailToId = new Map();
                if (emails.length > 0) {
                    const { rows: users } = await client.query(
                        `SELECT id, lower(email) AS email FROM nolbir_flutter.users
                     WHERE lower(email) = ANY($1::text[])`,
                        [emails]
                    );
                    emailToId = new Map(users.map(u => [u.email, u.id]));
                }
                for (const p of partners) {
                    let uid = p.user_id;
                    if (!uid && p.email) {
                        const e = String(p.email).toLowerCase();
                        uid = emailToId.get(e);
                        if (!uid) {
                            throw Object.assign(
                                new Error(`Ortak bulunamadı: ${p.email}`),
                                { statusCode: 400, code: 'PARTNER_NOT_FOUND' });
                        }
                    }
                    if (!uid) {
                        throw Object.assign(
                            new Error(`Ortak user_id veya email eksik`),
                            { statusCode: 400, code: 'PARTNER_ID_MISSING' });
                    }
                    const pct = Number(p.contribution_percentage);
                    if (!Number.isFinite(pct) || pct <= 0 || pct > 1) {
                        throw Object.assign(
                            new Error(`Ortak ${uid}: contribution_percentage 0 < x ≤ 1 olmalı (gelen: ${pct})`),
                            { statusCode: 400, code: 'INVALID_CONTRIBUTION_PCT' });
                    }
                    resolvedPartners.push({
                        user_id: Number(uid),
                        contribution_percentage: pct,
                        position_type: Number(p.position_type ?? 2),
                        board_member: p.board_member !== false,
                    });
                }
                const totalPct = resolvedPartners.reduce((s, p) => s + p.contribution_percentage, 0);
                if (Math.abs(totalPct - 1.0) > 0.000001) {
                    throw Object.assign(
                        new Error(`Ortakların contribution_percentage toplamı 1.0 olmalı (şu an: ${totalPct})`),
                        { statusCode: 400, code: 'INVALID_CONTRIBUTION_TOTAL' });
                }
            } else {
                resolvedPartners = [{
                    user_id: applicantUserId,
                    contribution_percentage: 1.0,
                    position_type: 3,
                    board_member: true,
                }];
            }

            // INSERT
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.institution_formation_applications
                (applicant_user_id, institution_name, tax_number, tax_office, country_code,
                 registration_number, legal_form, board_approval_threshold, office_address,
                 office_latitude, office_longitude,
                 incorporation_contract_media_id, trade_registry_gazette_media_id,
                 institution_formation_application_status,
                 currency_code, licenses, partners, bank_accounts, fixed_assets,
                 wallet_currencies, partner_banks)
             VALUES ($1::int, $2::text, $3::text, $4::text, $5::smallint,
                     $6::text, $7::smallint, $8::numeric, $9::text,
                     $10::numeric, $11::numeric, $12::uuid, $13::uuid, 0::smallint,
                     $14::smallint, $15::smallint[], $16::jsonb, $17::jsonb, $18::jsonb,
                     $19::smallint[], $20::jsonb)
             RETURNING id, created_at`,
                [
                    applicantUserId, institutionName, taxNumber, taxOffice || null, countryCode,
                    registrationNumber || null, legalForm ?? 0, threshold,
                    officeAddress, officeLat || null, officeLng || null,
                    incorporationContractMediaId, tradeRegistryGazetteMediaId,
                    currencyCode != null ? Number(currencyCode) : null,
                    Array.isArray(licenses) ? licenses.map(Number) : [],
                    JSON.stringify(resolvedPartners),
                    JSON.stringify(bankAccounts || []),
                    JSON.stringify(fixedAssets || []),
                    walletCurArr,
                    JSON.stringify(pbArr),
                ]
            );

            // ★ YENİ: Partners için bloke
            const cur = currencyCode != null ? Number(currencyCode) : null;
            if (cur == null) {
                throw Object.assign(
                    new Error('currency_code zorunlu (bloke için)'),
                    { statusCode: 400, code: 'CURRENCY_REQUIRED' });
            }

            for (const p of resolvedPartners) {
                const uid = p.user_id;
                const pct = p.contribution_percentage;

                // Kullanıcı cüzdanı
                const { rows: w } = await client.query(
                    `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1::int, 0::smallint, $2::smallint) AS wallet_id`,
                    [uid, cur]
                );
                const walletId = w[0].wallet_id;

                // Bakiye
                const { rows: bal } = await client.query(
                    `SELECT balance FROM nolbir_flutter.wallets WHERE id = $1::uuid`, [walletId]
                );
                const balance = Number(bal[0].balance);

                // Bloke tutarı = bakiye × yüzde
                const holdAmount = round8(balance * pct);
                if (holdAmount <= 0) {
                    throw Object.assign(
                        new Error(`Ortak ${uid}: bloke tutarı 0 (bakiye: ${balance}, yüzde: ${pct})`),
                        { statusCode: 400, code: 'ZERO_HOLD' });
                }

                // Bloke (wallet_holds)
                await client.query(
                    `INSERT INTO nolbir_flutter.wallet_holds
                        (wallet_id, initiated_by_user_id, amount, currency, purpose,
                        reference_type, reference_id, wallet_hold_status, expires_at, metadata)
                    VALUES ($1::uuid, $2::int, $3::numeric, $4::smallint, 4::smallint,
                         4::smallint, $5::uuid, 0::smallint,
                         CURRENT_TIMESTAMP + INTERVAL '30 days',
                         jsonb_build_object('approval_id', $5::uuid, 'type', 'formation_contribution', 'user_id', $2::int))`,
                    [walletId, uid, holdAmount, cur, rows[0].id]
                );
            }

            const { rows: approvalRows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_formation_application(
                    $1::uuid, $2::int, $3::jsonb, $4::int
                    ) AS approval_id`,
                [rows[0].id, applicantUserId, JSON.stringify(resolvedPartners), 30]
            );

            await client.query('COMMIT');
            return {
                application_id: rows[0].id,
                status: 'PENDING',
                internal_approval_id: approvalRows[0].approval_id,
                partners: resolvedPartners,
                created_at: rows[0].created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Kullanıcının kendi başvuruları
    async function listMyFormationApplications({ applicantUserId, limit, cursor }) {
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const params = [applicantUserId];
        let i = 2;
        let cursorClause = '';
        if (cursor) {
            const decoded = decodeCursor(cursor);
            if (decoded) {
                cursorClause = ` AND a.created_at < $${i++}`;
                params.push(decoded.createdAt);
            }
        }
        params.push(lim + 1);
        const { rows } = await pg().query(
            `SELECT a.id, a.institution_name, a.tax_number, a.country_code,
                    a.institution_formation_application_status AS status,
                    a.rejection_reason, a.created_institution_id, a.created_at, a.reviewed_at
             FROM nolbir_flutter.institution_formation_applications a
             WHERE a.applicant_user_id = $1 ${cursorClause}
             ORDER BY a.created_at DESC
             LIMIT $${i}`,
            params
        );
        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;
        let nextCursor = null;
        if (hasMore && page.length > 0) {
            const last = page[page.length - 1];
            nextCursor = encodeCursor(last.created_at, last.id);
        }
        return {
            items: page.map((r) => ({
                application_id: r.id,
                institution_name: r.institution_name,
                tax_number: r.tax_number,
                country_code: Number(r.country_code),
                status: Number(r.status),
                status_label: ['PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'][Number(r.status)] || 'UNKNOWN',
                rejection_reason: r.rejection_reason,
                created_institution_id: r.created_institution_id ? Number(r.created_institution_id) : null,
                created_at: r.created_at,
                reviewed_at: r.reviewed_at,
            })),
            count: page.length,
            next_cursor: nextCursor,
            has_more: hasMore,
        };
    }

    // Platform için bekleyen başvurular
    async function listPendingFormationApplications({ reviewerUserId, limit }) {
        // Reviewer yetkisi kontrolü
        const { rows: perm } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1) AS is_mod`,
            [reviewerUserId]
        );
        if (!perm[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(50, Math.max(1, Number(limit) || 20));
        const { rows } = await pg().query(
            `SELECT a.id, a.applicant_user_id, a.institution_name, a.tax_number, a.tax_office,
                    a.country_code, a.legal_form, a.office_address, a.office_latitude, a.office_longitude,
                    a.incorporation_contract_media_id, a.trade_registry_gazette_media_id,
                    a.institution_formation_application_status AS status,
                    a.created_at,
                    u.email AS applicant_email, u.user_name AS applicant_username,
                    u.full_name AS applicant_full_name
             FROM nolbir_flutter.institution_formation_applications a
             JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
             WHERE a.institution_formation_application_status = 0
             ORDER BY a.created_at ASC
             LIMIT $1`,
            [lim]
        );
        return {
            items: rows.map((r) => ({
                application_id: r.id,
                applicant: {
                    user_id: Number(r.applicant_user_id),
                    email: r.applicant_email,
                    user_name: r.applicant_username,
                    full_name: r.applicant_full_name,
                },
                institution_name: r.institution_name,
                tax_number: r.tax_number,
                tax_office: r.tax_office,
                country_code: Number(r.country_code),
                legal_form: Number(r.legal_form),
                office_address: r.office_address,
                office_latitude: r.office_latitude ? Number(r.office_latitude) : null,
                office_longitude: r.office_longitude ? Number(r.office_longitude) : null,
                incorporation_contract_media_id: r.incorporation_contract_media_id,
                trade_registry_gazette_media_id: r.trade_registry_gazette_media_id,
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    // round8 yardımcı (dosya sonunda yoksa ekle)
    function round8(n) { return Math.round(Number(n) * 1e8) / 1e8; }


    // ============================================================
    // KURUM PROFİLİ / ARAMA
    // ============================================================

    async function getInstitutionProfile({ institutionId, requesterUserId }) {
        const { rows } = await pg().query(
            `SELECT i.id, i.institution_name, i.tax_number, i.tax_office, i.legal_form,
                    i.country_code, i.registration_number,
                    i.incorporation_contract_media_id, i.trade_registry_gazette_media_id,
                    i.board_approval_threshold, i.currency, i.reputation_score,
                    i.is_verified, i.is_active, i.compliance_status,
                    i.created_at,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_shareholders
                     WHERE institution_id = i.id AND is_active) AS shareholder_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.worker_institution_positions
                     WHERE institution_id = i.id AND is_active) AS worker_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_branches
                     WHERE institution_id = i.id AND is_active) AS branch_count,
                    (SELECT COUNT(*) FROM nolbir_flutter.institution_licenses
                     WHERE institution_id = i.id AND license_status = 0) AS license_count
             FROM nolbir_flutter.institutions i
             WHERE i.id = $1`,
            [institutionId]
        );
        if (!rows[0]) throw Object.assign(new Error('Kurum bulunamadı.'), { statusCode: 404 });
        const i = rows[0];

        // Private kurum kontrolü — kurum private ise sadece ortak/çalışan görür
        // (Şu an institutions.is_public yok; ileride eklenebilir. Şimdilik herkes görür.)

        return {
            institution_id: Number(i.id),
            institution_name: i.institution_name,
            tax_number: i.tax_number,
            tax_office: i.tax_office,
            legal_form: Number(i.legal_form),
            country_code: Number(i.country_code),
            registration_number: i.registration_number,
            incorporation_contract_media_id: i.incorporation_contract_media_id,
            trade_registry_gazette_media_id: i.trade_registry_gazette_media_id,
            board_approval_threshold: Number(i.board_approval_threshold),
            currency: Number(i.currency),
            reputation_score: Number(i.reputation_score),
            is_verified: i.is_verified,
            is_active: i.is_active,
            compliance_status: Number(i.compliance_status),
            shareholder_count: Number(i.shareholder_count),
            worker_count: Number(i.worker_count),
            branch_count: Number(i.branch_count),
            license_count: Number(i.license_count),
            created_at: i.created_at,
        };
    }

    async function searchInstitutions({ q, limit, cursor, countryCode }) {
        const term = String(q || '').trim();
        if (term.length < 2) {
            throw Object.assign(new Error('Arama en az 2 karakter olmalı.'), { statusCode: 400 });
        }
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));

        const conds = ['i.is_active = true', 'i.compliance_status = 0',
            '(i.institution_name ILIKE $1 OR i.tax_number ILIKE $1)'];
        const params = [`%${term}%`];
        let i = 2;
        if (countryCode != null) {
            conds.push(`i.country_code = $${i++}`);
            params.push(Number(countryCode));
        }
        params.push(lim + 1);

        const { rows } = await pg().query(
            `SELECT i.id, i.institution_name, i.country_code, i.legal_form,
                    i.reputation_score, i.is_verified,
                    (SELECT COUNT(*) FROM nolbir_flutter.worker_institution_positions
                     WHERE institution_id = i.id AND is_active) AS worker_count
             FROM nolbir_flutter.institutions i
             WHERE ${conds.join(' AND ')}
             ORDER BY i.reputation_score DESC, i.institution_name
             LIMIT $${i}`,
            params
        );

        const hasMore = rows.length > lim;
        const page = hasMore ? rows.slice(0, lim) : rows;

        return {
            items: page.map((r) => ({
                institution_id: Number(r.id),
                institution_name: r.institution_name,
                country_code: Number(r.country_code),
                legal_form: Number(r.legal_form),
                reputation_score: Number(r.reputation_score),
                is_verified: r.is_verified,
                worker_count: Number(r.worker_count),
            })),
            count: page.length,
            has_more: hasMore,
            next_cursor: null,  // Kurum arama şimdilik offset yok
        };
    }

    // ============================================================
    // ORTAKLIK BAŞVURUSU (mevcut fn_open_partner_application)
    // ============================================================
    async function submitPartnerApplication({
        applicantUserId, institutionId, applicationKind, positionType, currencyCode,
        companyValue, contributions, motivation, validDays = 30,
    }) {
        await assertUserActive(applicantUserId);

        // Kullanıcı kurumun aktif ortağı mı?
        const { rows: sh } = await pg().query(
            `SELECT nolbir_flutter.fn_is_institution_partner($1, $2) AS is_partner`,
            [applicantUserId, institutionId]
        );
        if (applicationKind === 0 && sh[0].is_partner) {
            throw Object.assign(new Error('Zaten bu kurumun aktif ortağısınız.'), { statusCode: 409 });
        }
        if (applicationKind === 1 && !sh[0].is_partner) {
            throw Object.assign(new Error('Sermaye artırımı için aktif ortak olmalısınız.'), { statusCode: 403 });
        }

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            // Mevcut prosedürü çağır
            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_partner_application($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $9) AS approval_id`,
                [
                    institutionId, applicantUserId, applicationKind,
                    applicationKind === 0 ? positionType : null,
                    currencyCode, companyValue, JSON.stringify(contributions),
                    motivation || null, validDays,
                ]
            );
            const approvalId = rows[0].approval_id;
            // 2) ★ Nakit katkıları bloke et (wallet_holds)
            for (const contrib of contributions) {
                if (contrib.type === 0 && contrib.cash_amount > 0) {
                    // Kullanıcı cüzdanı
                    const { rows: w } = await client.query(
                        `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1::int, 0::smallint, $2::smallint) AS wallet_id`,
                        [applicantUserId, currencyCode]
                    );
                    const walletId = w[0].wallet_id;

                    // Bakiye kontrolü
                    const { rows: bal } = await client.query(
                        `SELECT balance FROM nolbir_flutter.wallets WHERE id = $1::uuid`, [walletId]
                    );
                    if (Number(bal[0].balance) < Number(contrib.cash_amount)) {
                        throw Object.assign(
                            new Error(`Yetersiz bakiye: cüzdan ${bal[0].balance}, gerekli ${contrib.cash_amount}`),
                            { statusCode: 400, code: 'INSUFFICIENT_BALANCE' });
                    }

                    // Bloke
                    await client.query(
                        `INSERT INTO nolbir_flutter.wallet_holds
                        (wallet_id, initiated_by_user_id, amount, currency, purpose,
                         reference_type, reference_id, wallet_hold_status, expires_at, metadata)
                     VALUES ($1::uuid, $2::int, $3::numeric, $4::smallint, 4::smallint,
                             4::smallint, $5::uuid, 0::smallint,
                             CURRENT_TIMESTAMP + make_interval(days => $6),
                             jsonb_build_object('approval_id', $5::uuid, 'type', 'partner_contribution'))`,
                        [walletId, applicantUserId, contrib.cash_amount, currencyCode, approvalId, validDays]
                    );
                }
            }

            await client.query('COMMIT');
            return {
                approval_id: approvalId,
                status: 'PENDING',
                holds_created: contributions.filter(c => c.type === 0).length
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function submitPartnerExit({
        initiatorUserId, institutionId, shareholderId, redistributionMode, reason, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_partner_exit(
                $1::int, $2::int, $3::int, $4::smallint, $5::text, $6::int
            ) AS approval_id`,
                [institutionId, shareholderId, initiatorUserId,
                    redistributionMode, reason, validDays]
            );

            await client.query('COMMIT');
            return { approval_id: rows[0].approval_id, status: 'PENDING' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // İŞE ALIM BAŞVURUSU
    // ============================================================
    async function submitEmploymentApplication({
        applicantUserId, institutionId, positionType, proposedMonthlySalary,
        proposedCommissionRate, currencyCode, coverNote,
    }) {
        await assertUserActive(applicantUserId);

        // Zaten aktif pozisyon var mı?
        const { rows: pos } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.worker_institution_positions
             WHERE user_id = $1 AND institution_id = $2 AND is_active LIMIT 1`,
            [applicantUserId, institutionId]
        );
        if (pos[0]) {
            throw Object.assign(new Error('Bu kurumda zaten aktif pozisyonunuz var.'), { statusCode: 409 });
        }

        // Bekleyen başvuru var mı?
        const { rows: existing } = await pg().query(
            `SELECT 1 FROM nolbir_flutter.institution_employment_applications
             WHERE institution_id = $1 AND applicant_user_id = $2
               AND institution_employment_application_status = 0 LIMIT 1`,
            [institutionId, applicantUserId]
        );
        if (existing[0]) {
            throw Object.assign(new Error('Zaten bekleyen bir başvurunuz var.'), { statusCode: 409 });
        }

        const { rows } = await pg().query(
            `INSERT INTO nolbir_flutter.institution_employment_applications
                (institution_id, applicant_user_id, position_type,
                 proposed_monthly_salary, proposed_commission_rate, currency,
                 cover_note, institution_employment_application_status)
             VALUES ($1, $2, $3, $4, $5, $6, $7, 0)
             RETURNING id, created_at`,
            [
                institutionId, applicantUserId, positionType ?? 0,
                proposedMonthlySalary ?? 0, proposedCommissionRate ?? 0,
                currencyCode ?? 0, coverNote || null,
            ]
        );

        return { application_id: rows[0].id, status: 'PENDING', created_at: rows[0].created_at };
    }

    // İşe alım kararı (mevcut sp_decide_employment_application)
    async function decideEmploymentApplication({ reviewerUserId, applicationId, approve, reviewNote }) {
        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_decide_employment_application($1, $2, $3, $4)`,
                [applicationId, reviewerUserId, approve, reviewNote || null]
            );
            await client.query('COMMIT');
            return { decided: true, approved: approve };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // ============================================================
    // KULLANICI PUBLIC PROFİLİ
    // ============================================================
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
            // Arkadaşlık kontrolü (Postgres'ten)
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
    // PATCH /auth/profile — is_private ekle
    // ============================================================
    async function updateUserProfile({ userId, fields }) {
        const allowed = {
            full_name: 'string',
            birth_date: 'date',
            gender: 'int',
            nationality_country_code: 'int',
            is_private: 'boolean',   // YENİ
        };
        const updates = {};
        for (const [k, v] of Object.entries(fields || {})) {
            if (!allowed[k]) {
                throw Object.assign(new Error(`Bu alan değiştirilemez: ${k}`),
                    { statusCode: 400, code: 'FIELD_NOT_ALLOWED' });
            }
            if (v === undefined) continue;
            if (v === null || v === '') {
                updates[k] = null;
            } else if (allowed[k] === 'int') {
                updates[k] = Number(v);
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
            const cols = Object.keys(updates);
            const vals = Object.values(updates);
            const setClause = cols.map((c, i) => `"${c}" = $${i + 1}`).join(', ');
            const { rows: updated } = await client.query(
                `UPDATE nolbir_flutter.users SET ${setClause} WHERE id = $${cols.length + 1}
                 RETURNING id, email, user_name, full_name, phone_no, birth_date, gender,
                           nationality_country_code, is_active, is_private, created_at`,
                [...vals, userId]
            );
            await client.query('COMMIT');
            return {
                user: {
                    id: updated[0].id,
                    email: updated[0].email,
                    user_name: updated[0].user_name,
                    full_name: updated[0].full_name,
                    phone_no: updated[0].phone_no,
                    birth_date: updated[0].birth_date,
                    gender: updated[0].gender == null ? null : Number(updated[0].gender),
                    nationality_country_code: updated[0].nationality_country_code == null ? null : Number(updated[0].nationality_country_code),
                    is_active: updated[0].is_active,
                    is_private: updated[0].is_private,
                    created_at: updated[0].created_at,
                },
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    // Cursor helper
    function encodeCursor(createdAt, id) {
        const iso = (createdAt instanceof Date) ? createdAt.toISOString() : String(createdAt);
        return Buffer.from(`${iso}|${id}`, 'utf8').toString('base64url');
    }
    function decodeCursor(cursor) {
        if (!cursor) return null;
        try {
            const decoded = Buffer.from(cursor, 'base64url').toString('utf8');
            const [iso, id] = decoded.split('|');
            return { createdAt: new Date(iso), id };
        } catch {
            return null;
        }
    }

    // ============================================================
    // ŞUBE AÇILIŞ BAŞVURUSU
    // ============================================================
    async function submitBranchApplication({
        applicantUserId, institutionId, branchCode, branchName, countryCode,
        address, latitude, longitude, localTaxNumber, localTaxOffice,
        localRegistrationNumber, localRegistrationMediaId, addressProofMediaId,
    }) {
        await assertUserActive(applicantUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            // Bekleyen başvuru var mı?
            const { rows: existing } = await client.query(
                `SELECT id FROM nolbir_flutter.institution_branch_applications
             WHERE institution_id = $1::int AND branch_code = $2::text
               AND institution_branch_application_status = 0 LIMIT 1`,
                [institutionId, branchCode]
            );
            if (existing[0]) {
                throw Object.assign(
                    new Error('Bu şube kodu için bekleyen başvuru var.'),
                    { statusCode: 409, code: 'ALREADY_PENDING' });
            }

            // Trigger fn_check_branch_application_authority çalışır
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.institution_branch_applications
                (institution_id, applicant_user_id, branch_code, branch_name,
                 country_code, address, latitude, longitude,
                 local_tax_number, local_tax_office, local_registration_number,
                 local_registration_media_id, address_proof_media_id,
                 institution_branch_application_status)
             VALUES ($1::int, $2::int, $3::text, $4::text, $5::smallint,
                     $6::text, $7::numeric, $8::numeric,
                     $9::text, $10::text, $11::text,
                     $12::uuid, $13::uuid, 0::smallint)
             RETURNING id, created_at`,
                [
                    institutionId, applicantUserId, branchCode, branchName, countryCode,
                    address, latitude || null, longitude || null,
                    localTaxNumber || null, localTaxOffice || null,
                    localRegistrationNumber || null,
                    localRegistrationMediaId || null, addressProofMediaId,
                ]
            );

            // ★ İç onay aç
            const { rows: approvalRows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_opening_application(
                    $1::uuid, $2::int, $3::int, $4::int
                    ) AS approval_id`,
                [rows[0].id, applicantUserId, institutionId, 30]
            );

            await client.query('COMMIT');
            return {
                application_id: rows[0].id,
                status: 'PENDING',
                internal_approval_id: approvalRows[0].approval_id,
                created_at: rows[0].created_at,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listBranchApplications({ institutionId, requesterUserId, limit }) {
        // Yetki: kurum ortağı veya moderatör
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403, code: 'NOT_AUTHORIZED' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.*, a.internal_approval_id, a.external_approval_id, u.email AS applicant_email, u.full_name AS applicant_full_name
                FROM nolbir_flutter.institution_branch_applications a
                JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
                WHERE a.institution_id = $1::int
                ORDER BY a.created_at DESC
                LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map((r) => ({
                application_id: r.id,
                institution_id: Number(r.institution_id),
                applicant: {
                    user_id: Number(r.applicant_user_id),
                    email: r.applicant_email,
                    full_name: r.applicant_full_name,
                },
                branch_code: r.branch_code,
                branch_name: r.branch_name,
                country_code: Number(r.country_code),
                address: r.address,
                latitude: r.latitude ? Number(r.latitude) : null,
                longitude: r.longitude ? Number(r.longitude) : null,
                local_tax_number: r.local_tax_number,
                local_tax_office: r.local_tax_office,
                local_registration_number: r.local_registration_number,
                local_registration_media_id: r.local_registration_media_id,
                address_proof_media_id: r.address_proof_media_id,
                internal_approval_id: r.internal_approval_id,
                external_approval_id: r.external_approval_id,
                status: Number(r.institution_branch_application_status),
                status_label: ['PENDING', 'APPROVED', 'REJECTED'][Number(r.institution_branch_application_status)] || 'UNKNOWN',
                reviewed_by_user_id: r.reviewed_by_user_id != null ? Number(r.reviewed_by_user_id) : null,
                rejection_reason: r.rejection_reason,
                created_branch_id: r.created_branch_id,
                created_at: r.created_at,
                reviewed_at: r.reviewed_at,
            })),
            count: rows.length,
        };
    }

    async function listPendingBranchApplications({ reviewerUserId, limit }) {
        const { rows: mod } = await pg().query(
            `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`, [reviewerUserId]
        );
        if (!mod[0].is_mod) {
            throw Object.assign(new Error('Moderatör değilsiniz.'), { statusCode: 403, code: 'NOT_MODERATOR' });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.*, i.institution_name,
                u.email AS applicant_email, u.full_name AS applicant_full_name
         FROM nolbir_flutter.institution_branch_applications a
         JOIN nolbir_flutter.institutions i ON i.id = a.institution_id
         JOIN nolbir_flutter.users u ON u.id = a.applicant_user_id
         WHERE a.institution_branch_application_status = 0
         ORDER BY a.created_at ASC
         LIMIT $1`,
            [lim]
        );

        return {
            items: rows.map((r) => ({
                application_id: r.id,
                institution: { id: Number(r.institution_id), name: r.institution_name },
                applicant: {
                    user_id: Number(r.applicant_user_id),
                    email: r.applicant_email,
                    full_name: r.applicant_full_name,
                },
                branch_code: r.branch_code,
                branch_name: r.branch_name,
                country_code: Number(r.country_code),
                address: r.address,
                status: Number(r.institution_branch_application_status),
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    // ============================================================
    // İŞTEN ÇIKARMA (İKİ KATMANLI)
    // ============================================================
    async function openWorkerTermination({
        initiatorUserId, positionId, reason, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            await client.query(
                `CALL nolbir_flutter.sp_open_worker_termination($1::int, $2::text, $3::int, $4::int)`,
                [positionId, reason, initiatorUserId, validDays]
            );

            const { rows } = await client.query(
                `SELECT termination_internal_approval_id
               FROM nolbir_flutter.worker_institution_positions
              WHERE id = $1::int`,
                [positionId]
            );

            await client.query('COMMIT');
            return {
                position_id: positionId,
                internal_approval_id: rows[0]?.termination_internal_approval_id,
                status: 'PENDING',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listWorkerTerminations({ institutionId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.id AS approval_id,
                a.approval_type, a.approval_status, a.approval_threshold,
                a.approve_weight, a.reject_weight, a.total_weight,
                a.request_data, a.created_at, a.expires_at, a.decided_at,
                p.id AS position_id,
                p.user_id AS worker_user_id,
                p.termination_internal_approval_id,
                p.termination_external_approval_id,
                u.email AS worker_email,
                u.full_name AS worker_full_name
           FROM nolbir_flutter.approvals a
           LEFT JOIN nolbir_flutter.worker_institution_positions p
             ON p.termination_internal_approval_id = a.id
             OR p.termination_external_approval_id = a.id
           LEFT JOIN nolbir_flutter.users u ON u.id = p.user_id
          WHERE a.approval_type IN (20, 21)
            AND (a.request_data->>'institution_id')::int = $1::int
          ORDER BY a.created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map(r => ({
                approval_id: r.approval_id,
                approval_type: Number(r.approval_type),
                approval_status: Number(r.approval_status),
                approval_threshold: Number(r.approval_threshold),
                approve_weight: Number(r.approve_weight),
                reject_weight: Number(r.reject_weight),
                total_weight: Number(r.total_weight),
                request_data: r.request_data,
                created_at: r.created_at,
                expires_at: r.expires_at,
                decided_at: r.decided_at,
                position_id: r.position_id ? Number(r.position_id) : null,
                worker: {
                    user_id: r.worker_user_id ? Number(r.worker_user_id) : null,
                    email: r.worker_email,
                    full_name: r.worker_full_name,
                },
                termination_internal_approval_id: r.termination_internal_approval_id,
                termination_external_approval_id: r.termination_external_approval_id,
            })),
            count: rows.length,
        };
    }

    async function submitInstitutionClosure({
        initiatorUserId, institutionId, reason, closurePath,
        platformInstitutionId = null, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_closure(
                $1::int, $2::int, $3::text, $4::smallint, $5::int, $6::int
            ) AS application_id`,
                [institutionId, initiatorUserId, reason, closurePath, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                application_id: rows[0].application_id,
                status: 'PENDING',
                note: closurePath === 0
                    ? 'İç onay açıldı. İç onay sonrası dış onay açılacak.'
                    : 'Dış onay (platform) doğrudan açıldı.'
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listInstitutionClosures({ institutionId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT a.id AS application_id,
                a.institution_id, a.closure_path, a.reason,
                a.institution_closure_application_status AS status,
                a.internal_approval_id, a.external_approval_id,
                a.created_at, a.approved_at, a.closed_at,
                ia.approval_status AS internal_status,
                ia.approve_weight AS internal_approve_weight,
                ia.total_weight AS internal_total_weight,
                ea.approval_status AS external_status,
                ea.approve_weight AS external_approve_weight,
                ea.total_weight AS external_total_weight
           FROM nolbir_flutter.institution_closure_applications a
           LEFT JOIN nolbir_flutter.approvals ia ON ia.id = a.internal_approval_id
           LEFT JOIN nolbir_flutter.approvals ea ON ea.id = a.external_approval_id
          WHERE a.institution_id = $1::int
          ORDER BY a.created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map(r => ({
                application_id: r.application_id,
                institution_id: Number(r.institution_id),
                closure_path: Number(r.closure_path),
                reason: r.reason,
                status: Number(r.status),
                status_label: ['PENDING', 'IN_PROGRESS', 'CLOSED', 'REJECTED', 'CANCELLED'][Number(r.status)] || 'UNKNOWN',
                internal_approval: r.internal_approval_id ? {
                    id: r.internal_approval_id,
                    approval_status: Number(r.internal_status),
                    approve_weight: Number(r.internal_approve_weight),
                    total_weight: Number(r.internal_total_weight),
                } : null,
                external_approval: r.external_approval_id ? {
                    id: r.external_approval_id,
                    approval_status: Number(r.external_status),
                    approve_weight: Number(r.external_approve_weight),
                    total_weight: Number(r.external_total_weight),
                } : null,
                created_at: r.created_at,
                approved_at: r.approved_at,
                closed_at: r.closed_at,
            })),
            count: rows.length,
        };
    }

    async function finalizeInstitutionClosure({ executorUserId, applicationId }) {
        await assertUserActive(executorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');
            await client.query(
                `CALL nolbir_flutter.sp_finalize_institution_closure($1::uuid, $2::int)`,
                [applicationId, executorUserId]
            );
            await client.query('COMMIT');
            return { finalized: true, application_id: applicationId };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openInstitutionSuspension({
        initiatorUserId, institutionId, reason, effectiveUntil = null,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_suspension(
                $1::int, $2::int, $3::text, $4::timestamptz, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, initiatorUserId, reason, effectiveUntil, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return { approval_id: rows[0].approval_id, status: 'PENDING' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openInstitutionReactivation({
        initiatorUserId, institutionId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_institution_reactivation(
                $1::int, $2::int, $3::text, $4::int, $5::int
            ) AS approval_id`,
                [institutionId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return { approval_id: rows[0].approval_id, status: 'PENDING' };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listSuspensionLog({ institutionId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const { rows } = await pg().query(
            `SELECT id, institution_id, approval_id, action_type,
                previous_status, new_status, reason,
                effective_from, effective_until, performed_by_user_id, created_at
           FROM nolbir_flutter.institution_suspension_log
          WHERE institution_id = $1::int
          ORDER BY created_at DESC
          LIMIT $2`,
            [institutionId, lim]
        );

        return {
            items: rows.map(r => ({
                id: r.id,
                institution_id: Number(r.institution_id),
                approval_id: r.approval_id,
                action_type: Number(r.action_type),
                action_type_label: ['SUSPEND', 'REACTIVATE'][Number(r.action_type)] || 'UNKNOWN',
                previous_status: Number(r.previous_status),
                new_status: Number(r.new_status),
                reason: r.reason,
                effective_from: r.effective_from,
                effective_until: r.effective_until,
                performed_by_user_id: r.performed_by_user_id ? Number(r.performed_by_user_id) : null,
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    async function openBranchClosure({
        initiatorUserId, institutionId, branchId, reason,
        closurePath = 0, platformInstitutionId = null, validDays = 30,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_closure(
                $1::int, $2::uuid, $3::int, $4::text, $5::smallint, $6::int, $7::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason,
                    closurePath, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                institution_id: institutionId,        // ★ eklendi
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: closurePath === 0
                    ? 'İç onay açıldı. İç onay sonrası platform onayı açılacak.'
                    : 'Platform onayı doğrudan açıldı.',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openBranchSuspension({
        initiatorUserId, institutionId, branchId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_suspension(
                $1::int, $2::uuid, $3::int, $4::text, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                institution_id: institutionId,
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: 'Platform dış onayı açıldı (şube bazında).',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function openBranchReactivation({
        initiatorUserId, institutionId, branchId, reason,
        platformInstitutionId = null, validDays = 14,
    }) {
        await assertUserActive(initiatorUserId);

        const client = await pg().connect();
        try {
            await client.query('BEGIN');

            const { rows } = await client.query(
                `SELECT nolbir_flutter.fn_open_branch_reactivation(
                $1::int, $2::uuid, $3::int, $4::text, $5::int, $6::int
            ) AS approval_id`,
                [institutionId, branchId, initiatorUserId, reason, platformInstitutionId, validDays]
            );

            await client.query('COMMIT');
            return {
                branch_id: branchId,
                approval_id: rows[0].approval_id,
                status: 'PENDING',
                note: 'Platform dış onayı açıldı (şube bazında).',
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            throw err;
        } finally {
            client.release();
        }
    }

    async function listBranchClosures({ institutionId, branchId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const conds = ['d.institution_id = $1::int'];
        const params = [institutionId];
        if (branchId) {
            conds.push(`d.branch_id = $${params.length + 1}::uuid`);
            params.push(branchId);
        }
        params.push(lim);

        const { rows } = await pg().query(
            `SELECT d.approval_id, d.institution_id, d.branch_id, d.reason,
                d.closure_path, d.is_open, d.internal_approval_id, d.external_approval_id,
                d.created_at, d.closed_at,
                ia.approval_status AS internal_status,
                ia.approve_weight AS internal_approve_weight,
                ia.total_weight AS internal_total_weight,
                ea.approval_status AS external_status,
                ea.approve_weight AS external_approve_weight,
                ea.total_weight AS external_total_weight
           FROM nolbir_flutter.institution_branch_closure_details d
           LEFT JOIN nolbir_flutter.approvals ia ON ia.id = d.internal_approval_id
           LEFT JOIN nolbir_flutter.approvals ea ON ea.id = d.external_approval_id
          WHERE ${conds.join(' AND ')}
          ORDER BY d.created_at DESC
          LIMIT $${params.length}`,
            params
        );

        return {
            items: rows.map(r => ({
                approval_id: r.approval_id,
                institution_id: Number(r.institution_id),
                branch_id: r.branch_id,
                reason: r.reason,
                closure_path: Number(r.closure_path),
                is_open: r.is_open,
                internal_approval: r.internal_approval_id ? {
                    id: r.internal_approval_id,
                    approval_status: Number(r.internal_status),
                    approve_weight: Number(r.internal_approve_weight),
                    total_weight: Number(r.internal_total_weight),
                } : null,
                external_approval: r.external_approval_id ? {
                    id: r.external_approval_id,
                    approval_status: Number(r.external_status),
                    approve_weight: Number(r.external_approve_weight),
                    total_weight: Number(r.external_total_weight),
                } : null,
                created_at: r.created_at,
                closed_at: r.closed_at,
            })),
            count: rows.length,
        };
    }

    async function listBranchSuspensionLog({ institutionId, branchId, requesterUserId, limit }) {
        const { rows: auth } = await pg().query(
            `SELECT
            nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
            nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [requesterUserId, institutionId]
        );
        if (!auth[0].is_partner && !auth[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }

        const lim = Math.min(100, Math.max(1, Number(limit) || 50));
        const conds = ['institution_id = $1::int'];
        const params = [institutionId];
        if (branchId) {
            conds.push(`branch_id = $${params.length + 1}::uuid`);
            params.push(branchId);
        }
        params.push(lim);

        const { rows } = await pg().query(
            `SELECT id, branch_id, institution_id, approval_id, action_type,
                previous_status, new_status, reason, effective_until,
                performed_by_user_id, created_at
           FROM nolbir_flutter.branch_suspension_log
          WHERE ${conds.join(' AND ')}
          ORDER BY created_at DESC
          LIMIT $${params.length}`,
            params
        );

        return {
            items: rows.map(r => ({
                id: r.id,
                branch_id: r.branch_id,
                institution_id: Number(r.institution_id),
                approval_id: r.approval_id,
                action_type: Number(r.action_type),
                action_type_label: ['SUSPEND', 'REACTIVATE'][Number(r.action_type)] || 'UNKNOWN',
                previous_status: r.previous_status,
                new_status: r.new_status,
                reason: r.reason,
                effective_until: r.effective_until,
                performed_by_user_id: r.performed_by_user_id ? Number(r.performed_by_user_id) : null,
                created_at: r.created_at,
            })),
            count: rows.length,
        };
    }

    return {
        submitFormationApplication, listMyFormationApplications,
        listPendingFormationApplications, getInstitutionProfile, searchInstitutions,
        submitPartnerApplication, submitPartnerExit, submitEmploymentApplication,
        decideEmploymentApplication, getPublicUserProfile, updateUserProfile,
        submitBranchApplication, listBranchApplications, listPendingBranchApplications,
        openWorkerTermination, listWorkerTerminations, openBranchClosure,
        openBranchSuspension, openBranchReactivation, listBranchClosures, listBranchSuspensionLog,
        submitInstitutionClosure, listInstitutionClosures, finalizeInstitutionClosure,
        openInstitutionSuspension, openInstitutionReactivation, listSuspensionLog,
    };
}

module.exports = institutionService;