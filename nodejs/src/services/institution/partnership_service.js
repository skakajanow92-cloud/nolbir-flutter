// src/services/institution/partnership_service.js
//
// Ortaklık başvurusu (mevcut fn_open_partner_application) + ortak çıkışı.

const { assertUserActive } = require('./helpers');

function partnershipService(fastify) {
    const pg = () => fastify.pg;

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

    return {
        submitPartnerApplication,
        submitPartnerExit,
    };
}

module.exports = partnershipService;