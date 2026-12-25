// src/services/institution/formation_service.js
//
// Kurum oluşturma başvurusu: açma, kullanıcının kendi başvuruları,
// platform için bekleyen başvurular.

const { assertUserActive, round8, encodeCursor, decodeCursor } = require('./helpers');

function formationService(fastify) {
    const pg = () => fastify.pg;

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

    return {
        submitFormationApplication,
        listMyFormationApplications,
        listPendingFormationApplications,
    };
}

module.exports = formationService;