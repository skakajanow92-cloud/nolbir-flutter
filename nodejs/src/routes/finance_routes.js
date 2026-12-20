// src/routes/finance_routes.js
// Finans mekanizması:
//   - Kupon: finans şirketi (FINANCE_SERVICES) tarafından basılır, kullanıcı QR ile bozdurur
//   - Kur dönüşümü: teklif + execute
//   - Komisyon: işlem başına kesinti
//   - Cüzdan bakiye ayarlama (admin/moderatör)
//
// Kupon kuralları:
//   - Kupon partisi (voucher_batches) sadece finans şirketi tarafından oluşturulur
//   - Parti onayı: iki kişi kuralı (created_by != approved_by)
//   - Parti onaylanmadan kuponlar kullanılamaz
//   - Kupon hash_code benzersiz, QR olarak kullanıcıya verilir
//   - Kullanıcı QR'ı okutur → sp_redeem_voucher çağrılır → cüzdana yüklenir

const authService = require('../services/auth_service');
const { sendResponse } = require('../utils/response_handler');

async function financeRoutes(fastify) {
    const auth = authService(fastify);

    async function assertPartnerOrModerator(userId, institutionId) {
        const { rows } = await fastify.pg.query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403, code: 'NOT_AUTHORIZED' });
        }
    }

    // Finans şirketi mi? (FINANCE_BANK_AGREEMENTS veya CASH_AGENT lisansı + kupon basma yetkisi)
    async function assertFinanceInstitution(userId, institutionId) {
        const { rows } = await fastify.pg.query(
            `SELECT
                nolbir_flutter.fn_is_institution_partner($1::int, $2::int) AS is_partner,
                nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
            [userId, institutionId]
        );
        if (!rows[0].is_partner && !rows[0].is_mod) {
            throw Object.assign(new Error('Yetkiniz yok.'), { statusCode: 403 });
        }
        // Finans lisansı kontrolü (11 = PAYMENT_SERVICES veya 17 = CASH_AGENT)
        const { rows: lic } = await fastify.pg.query(
            `SELECT 1 FROM nolbir_flutter.institution_licenses
              WHERE institution_id = $1::int
                AND license_type IN (11, 17, 1)
                AND license_status = 0
                AND valid_from <= CURRENT_DATE
                AND (valid_until IS NULL OR valid_until >= CURRENT_DATE)
              LIMIT 1`,
            [institutionId]
        );
        if (!lic[0]) {
            throw Object.assign(new Error('Bu kurumun finans/kupon lisansı yok.'), { statusCode: 403, code: 'NO_FINANCE_LICENSE' });
        }
    }

    // ★ YENİ: Sadece finans şirketinin kendi çalışanı/ortağı (platform yöneticisi değil)
    async function assertSameFinanceInstitution(userId, institutionId) {
        // 1) Finans lisansı var mı?
        const { rows: lic } = await fastify.pg.query(
            `SELECT 1 FROM nolbir_flutter.institution_licenses
              WHERE institution_id = $1::int
                AND license_type IN (11, 17, 1)
                AND license_status = 0
                AND valid_from <= CURRENT_DATE
                AND (valid_until IS NULL OR valid_until >= CURRENT_DATE)
              LIMIT 1`,
            [institutionId]
        );
        if (!lic[0]) {
            throw Object.assign(new Error('Bu kurumun finans/kupon lisansı yok.'), { statusCode: 403, code: 'NO_FINANCE_LICENSE' });
        }

        // 2) Kullanıcı bu finans şirketinin aktif ortağı mı?
        // Platform yöneticisi başka kurumun ortağıysa buradan geçemez
        const { rows: partner } = await fastify.pg.query(
            `SELECT 1 FROM nolbir_flutter.institution_shareholders
              WHERE institution_id = $1::int
                AND user_id = $2::int
                AND is_active
              LIMIT 1`,
            [institutionId, userId]
        );
        if (!partner[0]) {
            throw Object.assign(
                new Error('Bu işlem için finans şirketinin aktif ortağı olmalısınız. Platform yöneticisi bu işlemi yapamaz.'),
                { statusCode: 403, code: 'NOT_FINANCE_PARTNER' }
            );
        }
    }

    // ============================================================
    // 1) KUPON PARTİSİ OLUŞTURMA (finans şirketi)
    // ============================================================
    // POST /api/v1/institutions/:id/voucher-batches
    fastify.post('/api/v1/institutions/:id/voucher-batches', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['reserve_real_world_account_id', 'voucher_count', 'total_amount', 'currency'],
                properties: {
                    reserve_real_world_account_id: { type: 'integer' },
                    voucher_count: { type: 'integer', minimum: 1, maximum: 100000 },
                    total_amount: { type: 'number', minimum: 0.01 },
                    currency: { type: 'integer', minimum: 0 },
                    notes: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            // await assertFinanceInstitution(req.userId, institutionId);
            await assertSameFinanceInstitution(req.userId, institutionId);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // Reserve hesabı bu kuruma ait mi? + kupon basma lisansı
                const { rows: rwa } = await client.query(
                    `SELECT id, owner_institution_id, currency, account_role, is_active, verification_status
                       FROM nolbir_flutter.real_world_accounts
                      WHERE id = $1::int FOR UPDATE`,
                    [req.body.reserve_real_world_account_id]
                );
                if (!rwa[0]) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 404, message: 'Rezerv hesabı bulunamadı.' });
                }
                if (Number(rwa[0].owner_institution_id) !== institutionId) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 403, message: 'Rezerv hesabı bu kuruma ait değil.' });
                }
                if (Number(rwa[0].currency) !== Number(req.body.currency)) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 400, message: 'Rezerv hesabı para birimi uyuşmuyor.' });
                }
                if (!rwa[0].is_active || Number(rwa[0].verification_status) !== 1) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 400, message: 'Rezerv hesabı aktif ve doğrulanmış olmalı.' });
                }
                if (Number(rwa[0].account_role) !== 1) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 400, message: 'Sadece PLATFORM_RESERVE hesabı kullanılabilir.' });
                }

                // Voucher batch INSERT
                const { rows: vb } = await client.query(
                    `INSERT INTO nolbir_flutter.voucher_batches
                        (issuer_institution_id, reserve_real_world_account_id, created_by_user_id,
                         voucher_count, total_amount, currency, batch_status)
                     VALUES ($1::int, $2::int, $3::int, $4::int, $5::numeric, $6::smallint, 0::smallint)
                     RETURNING id, created_at`,
                    [
                        institutionId, req.body.reserve_real_world_account_id, req.userId,
                        req.body.voucher_count, String(req.body.total_amount), Number(req.body.currency),
                    ]
                );

                await client.query('COMMIT');
                return sendResponse(reply, {
                    statusCode: 201,
                    message: 'Kupon partisi oluşturuldu (onay bekliyor).',
                    data: {
                        batch_id: Number(vb[0].id),
                        voucher_count: req.body.voucher_count,
                        total_amount: String(req.body.total_amount),
                        currency: Number(req.body.currency),
                        batch_status: 0,
                        batch_status_label: 'PENDING_APPROVAL',
                        created_at: vb[0].created_at,
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 2) KUPON PARTİSİ ONAYI (iki kişi kuralı + finans şirketi ortağı)
    // ============================================================
    // POST /api/v1/voucher-batches/:batchId/approve
    fastify.post('/api/v1/voucher-batches/:batchId/approve', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                properties: {
                    notes: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const batchId = Number(req.params.batchId);

            // 1) Batch'i kilitsiz oku (ön kontrol)
            const { rows: vbPreview } = await fastify.pg.query(
                `SELECT id, issuer_institution_id, created_by_user_id, batch_status,
                        voucher_count, total_amount, currency
                   FROM nolbir_flutter.voucher_batches
                  WHERE id = $1::int`,
                [batchId]
            );
            if (!vbPreview[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Kupon partisi bulunamadı.' });
            }
            if (Number(vbPreview[0].batch_status) !== 0) {
                return sendResponse(reply, {
                    statusCode: 409,
                    message: `Bu parti zaten işlenmiş (durum: ${vbPreview[0].batch_status}).`,
                    error: { code: 'BATCH_ALREADY_PROCESSED' },
                });
            }

            // 2) İki kişi kuralı
            if (Number(vbPreview[0].created_by_user_id) === req.userId) {
                return sendResponse(reply, {
                    statusCode: 403,
                    message: 'İki kişi kuralı: partiyi oluşturan kişi onaylayamaz.',
                    error: { code: 'TWO_PEOPLE_RULE' },
                });
            }

            // 3) ★ YENİ: Onaylayan, partiyi oluşturan finans şirketinin aktif ortağı olmalı
            await assertSameFinanceInstitution(req.userId, Number(vbPreview[0].issuer_institution_id));

            // 4) Transaction başlat
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // Tekrar kilitle (yarış durumu)
                const { rows: vb } = await client.query(
                    `SELECT * FROM nolbir_flutter.voucher_batches
                      WHERE id = $1::int FOR UPDATE`,
                    [batchId]
                );
                if (Number(vb[0].batch_status) !== 0) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, {
                        statusCode: 409,
                        message: `Bu parti zaten işlenmiş (durum: ${vb[0].batch_status}).`,
                        error: { code: 'BATCH_ALREADY_PROCESSED' },
                    });
                }

                // Parti onayla
                await client.query(
                    `UPDATE nolbir_flutter.voucher_batches
                        SET batch_status = 1,
                            approved_by_user_id = $1::int,
                            updated_at = CURRENT_TIMESTAMP
                      WHERE id = $2::int`,
                    [req.userId, batchId]
                );

                // Kuponları üret
                const perVoucher = Number(vb[0].total_amount) / Number(vb[0].voucher_count);
                const currency = Number(vb[0].currency);
                const issuerId = Number(vb[0].issuer_institution_id);
                const createdBy = Number(vb[0].created_by_user_id);

                await client.query(
                    `INSERT INTO nolbir_flutter.vouchers
                        (hash_code, batch_id, issuer_institution_id, created_by_user_id,
                         amount, currency, expiry_date)
                     SELECT
                        encode(sha256(gen_random_uuid()::text::bytea), 'hex'),
                        $1::int, $2::int, $3::int,
                        $4::numeric, $5::smallint,
                        CURRENT_TIMESTAMP + INTERVAL '180 days'
                     FROM generate_series(1, $6::int)`,
                    [batchId, issuerId, createdBy, String(perVoucher), currency, Number(vb[0].voucher_count)]
                );

                await client.query('COMMIT');

                // PDF kuyruğuna mesaj at
                try {
                    await fastify.mq.publishRaw(
                        'work.voucher_pdf',
                        { batch_id: batchId },
                        { exchange: '', headers: { outboxId: null } }
                    );
                } catch (mqErr) {
                    fastify.log.warn({ err: mqErr.message, batchId }, 'voucher_pdf kuyruğuna mesaj atılamadı');
                }

                // Sample kuponlar
                const { rows: sample } = await fastify.pg.query(
                    `SELECT id, hash_code, amount, currency, expiry_date
                       FROM nolbir_flutter.vouchers
                      WHERE batch_id = $1::int
                      ORDER BY id
                      LIMIT 5`,
                    [batchId]
                );

                return sendResponse(reply, {
                    statusCode: 200,
                    message: `Parti onaylandı. ${vb[0].voucher_count} kupon üretildi.`,
                    data: {
                        batch_id: batchId,
                        voucher_count: Number(vb[0].voucher_count),
                        total_amount: String(vb[0].total_amount),
                        currency,
                        batch_status: 1,
                        batch_status_label: 'APPROVED',
                        per_voucher_amount: String(perVoucher),
                        sample_vouchers: sample.map(v => ({
                            voucher_id: v.id,
                            hash_code: v.hash_code,
                            qr_payload: `NOLBIR:VOUCHER:${v.hash_code}`,
                            amount: String(v.amount),
                            currency: Number(v.currency),
                            expiry_date: v.expiry_date,
                        })),
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 3) KUPON PARTİSİ LİSTESİ (finans şirketi)
    // ============================================================
    // GET /api/v1/institutions/:id/voucher-batches
    fastify.get('/api/v1/institutions/:id/voucher-batches', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const institutionId = Number(req.params.id);
            await assertFinanceInstitution(req.userId, institutionId);

            const lim = Math.min(100, Math.max(1, Number(req.query.limit) || 50));
            const { rows } = await fastify.pg.query(
                `SELECT vb.id, vb.issuer_institution_id, vb.reserve_real_world_account_id,
                        vb.created_by_user_id, vb.approved_by_user_id,
                        vb.voucher_count, vb.total_amount, vb.currency,
                        vb.batch_status, vb.created_at,
                        rwa.account_code, rwa.account_name,
                        u1.email AS created_by_email,
                        u2.email AS approved_by_email,
                        (SELECT COUNT(*) FROM nolbir_flutter.vouchers v WHERE v.batch_id = vb.id) AS generated_count,
                        (SELECT COUNT(*) FROM nolbir_flutter.vouchers v WHERE v.batch_id = vb.id AND v.is_used) AS used_count,
                        (SELECT COUNT(*) FROM nolbir_flutter.vouchers v WHERE v.batch_id = vb.id AND v.is_cancelled) AS cancelled_count
                   FROM nolbir_flutter.voucher_batches vb
                   JOIN nolbir_flutter.real_world_accounts rwa ON rwa.id = vb.reserve_real_world_account_id
                   LEFT JOIN nolbir_flutter.users u1 ON u1.id = vb.created_by_user_id
                   LEFT JOIN nolbir_flutter.users u2 ON u2.id = vb.approved_by_user_id
                  WHERE vb.issuer_institution_id = $1::int
                  ORDER BY vb.created_at DESC
                  LIMIT $2`,
                [institutionId, lim]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    institution_id: institutionId,
                    items: rows.map(r => ({
                        batch_id: Number(r.id),
                        reserve_real_world_account: {
                            id: Number(r.reserve_real_world_account_id),
                            account_code: r.account_code,
                            account_name: r.account_name,
                        },
                        created_by: { user_id: Number(r.created_by_user_id), email: r.created_by_email },
                        approved_by: r.approved_by_user_id ? { user_id: Number(r.approved_by_user_id), email: r.approved_by_email } : null,
                        voucher_count: Number(r.voucher_count),
                        total_amount: String(r.total_amount),
                        currency: Number(r.currency),
                        batch_status: Number(r.batch_status),
                        batch_status_label: ['PENDING_APPROVAL', 'APPROVED', 'ISSUED', 'CANCELLED'][Number(r.batch_status)],
                        generated_count: Number(r.generated_count),
                        used_count: Number(r.used_count),
                        cancelled_count: Number(r.cancelled_count),
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 4) KUPON LİSTESİ (parti bazlı)
    // ============================================================
    // GET /api/v1/voucher-batches/:batchId/vouchers
    fastify.get('/api/v1/voucher-batches/:batchId/vouchers', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const batchId = Number(req.params.batchId);
            const { rows: vb } = await fastify.pg.query(
                `SELECT issuer_institution_id FROM nolbir_flutter.voucher_batches WHERE id = $1::int`,
                [batchId]
            );
            if (!vb[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Parti bulunamadı.' });
            }
            await assertFinanceInstitution(req.userId, Number(vb[0].issuer_institution_id));

            const lim = Math.min(500, Math.max(1, Number(req.query.limit) || 100));
            const { rows } = await fastify.pg.query(
                `SELECT v.id, v.hash_code, v.amount, v.currency, v.is_used, v.used_by_user_id,
                        v.used_at, v.is_cancelled, v.cancel_reason, v.expiry_date, v.created_at,
                        u.email AS used_by_email
                   FROM nolbir_flutter.vouchers v
                   LEFT JOIN nolbir_flutter.users u ON u.id = v.used_by_user_id
                  WHERE v.batch_id = $1::int
                  ORDER BY v.id
                  LIMIT $2`,
                [batchId, lim]
            );

            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    batch_id: batchId,
                    items: rows.map(r => ({
                        voucher_id: r.id,
                        hash_code: r.hash_code,
                        qr_payload: `NOLBIR:VOUCHER:${r.hash_code}`,
                        amount: String(r.amount),
                        currency: Number(r.currency),
                        is_used: r.is_used,
                        used_by: r.used_by_user_id ? { user_id: Number(r.used_by_user_id), email: r.used_by_email } : null,
                        used_at: r.used_at,
                        is_cancelled: r.is_cancelled,
                        cancel_reason: r.cancel_reason,
                        expiry_date: r.expiry_date,
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 5) KUPON BOZDURMA (kullanıcı QR ile)
    // ============================================================
    // POST /api/v1/vouchers/redeem
    fastify.post('/api/v1/vouchers/redeem', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['hash_code'],
                properties: {
                    hash_code: { type: 'string', minLength: 32, maxLength: 128 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_redeem_voucher($1::int, $2::text)`,
                    [req.userId, req.body.hash_code]
                );
                await client.query('COMMIT');

                // Kupon detayı + cüzdan bilgisi
                const { rows: v } = await client.query(
                    `SELECT id, amount, currency, used_at, redeemed_transaction_id
                       FROM nolbir_flutter.vouchers
                      WHERE hash_code = $1`,
                    [req.body.hash_code]
                );
                const { rows: w } = await client.query(
                    `SELECT id, wallet_number, currency, balance
                       FROM nolbir_flutter.wallets
                      WHERE user_id = $1::int AND wallet_type = 0
                        AND currency = $2::smallint AND wallet_status <> 2
                      LIMIT 1`,
                    [req.userId, v[0]?.currency]
                );

                return sendResponse(reply, {
                    statusCode: 200,
                    message: 'Kupon bozduruldu, cüzdana yüklendi.',
                    data: {
                        voucher_id: v[0]?.id,
                        amount: String(v[0]?.amount),
                        currency: Number(v[0]?.currency),
                        used_at: v[0]?.used_at,
                        transaction_id: v[0]?.redeemed_transaction_id,
                        wallet: w[0] ? {
                            wallet_id: w[0].id,
                            wallet_number: w[0].wallet_number,
                            currency: Number(w[0].currency),
                            balance: String(w[0].balance),
                        } : null,
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 6) KUR TEKLİFİ
    // ============================================================
    // POST /api/v1/currency-conversions/quote
    fastify.post('/api/v1/currency-conversions/quote', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['from_currency', 'to_currency', 'amount'],
                properties: {
                    from_currency: { type: 'integer', minimum: 0 },
                    to_currency: { type: 'integer', minimum: 0 },
                    amount: { type: 'number', minimum: 0.01 },
                    pivot_currency: { type: 'integer' },
                    quote_ttl_seconds: { type: 'integer', minimum: 10, maximum: 300, default: 60 },
                    reason: { type: 'integer', enum: [0, 1], default: 0 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                const { rows } = await client.query(
                    `SELECT nolbir_flutter.fn_quote_currency_conversion(
                        $1::int, $2::smallint, $3::smallint, $4::numeric,
                        $5::smallint, $6::int, $7::smallint
                    ) AS conversion_id`,
                    [
                        req.userId,
                        req.body.from_currency,
                        req.body.to_currency,
                        String(req.body.amount),
                        req.body.pivot_currency || null,
                        req.body.quote_ttl_seconds || 60,
                        req.body.reason || 0,
                    ]
                );
                const conversionId = rows[0]?.conversion_id;

                const { rows: cc } = await client.query(
                    `SELECT id, from_currency, to_currency, from_amount, to_amount,
                            applied_rate, rate_id, cross_rate_id, fee_amount,
                            conversion_status, quote_expires_at, created_at
                       FROM nolbir_flutter.currency_conversions
                      WHERE id = $1::uuid`,
                    [conversionId]
                );
                await client.query('COMMIT');

                return sendResponse(reply, {
                    statusCode: 201,
                    message: 'Kur teklifi oluşturuldu.',
                    data: {
                        conversion_id: cc[0].id,
                        from_currency: Number(cc[0].from_currency),
                        to_currency: Number(cc[0].to_currency),
                        from_amount: String(cc[0].from_amount),
                        to_amount: String(cc[0].to_amount),
                        applied_rate: String(cc[0].applied_rate),
                        fee_amount: String(cc[0].fee_amount),
                        conversion_status: Number(cc[0].conversion_status),
                        conversion_status_label: 'QUOTE',
                        quote_expires_at: cc[0].quote_expires_at,
                        created_at: cc[0].created_at,
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 7) KUR DÖNÜŞÜMÜ GERÇEKLEŞTİR
    // ============================================================
    // POST /api/v1/currency-conversions/:conversionId/execute
    fastify.post('/api/v1/currency-conversions/:conversionId/execute', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['fx_pool_institution_id'],
                properties: {
                    fx_pool_institution_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_execute_wallet_currency_swap($1::uuid, $2::int, $3::int)`,
                    [req.params.conversionId, req.userId, req.body.fx_pool_institution_id]
                );
                await client.query('COMMIT');

                const { rows: cc } = await client.query(
                    `SELECT id, from_currency, to_currency, from_amount, to_amount,
                            applied_rate, conversion_status, completed_at,
                            debit_transaction_id, credit_transaction_id
                       FROM nolbir_flutter.currency_conversions
                      WHERE id = $1::uuid`,
                    [req.params.conversionId]
                );

                return sendResponse(reply, {
                    statusCode: 200,
                    message: 'Kur dönüşümü tamamlandı.',
                    data: {
                        conversion_id: cc[0].id,
                        from_currency: Number(cc[0].from_currency),
                        to_currency: Number(cc[0].to_currency),
                        from_amount: String(cc[0].from_amount),
                        to_amount: String(cc[0].to_amount),
                        applied_rate: String(cc[0].applied_rate),
                        conversion_status: Number(cc[0].conversion_status),
                        conversion_status_label: 'COMPLETED',
                        completed_at: cc[0].completed_at,
                        debit_transaction_id: cc[0].debit_transaction_id,
                        credit_transaction_id: cc[0].credit_transaction_id,
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 8) İŞLEM KOMİSYONU UYGULA
    // ============================================================
    // POST /api/v1/transactions/:transactionId/apply-commission
    fastify.post('/api/v1/transactions/:transactionId/apply-commission', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['transaction_created_at', 'base_amount', 'commission_pool_wallet_id'],
                properties: {
                    transaction_created_at: { type: 'string' },
                    category_code: { type: 'integer' },
                    base_amount: { type: 'number', minimum: 0.01 },
                    currency: { type: 'integer' },
                    commission_pool_wallet_id: { type: 'string', format: 'uuid' },
                    user_id: { type: 'integer' },
                    worker_user_id: { type: 'integer' },
                    institution_id: { type: 'integer' },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');

                // İşlem var mı?
                const { rows: tx } = await client.query(
                    `SELECT id, created_at, currency, initiated_by_user_id
                       FROM nolbir_flutter.transactions
                      WHERE id = $1::uuid AND created_at = $2::timestamptz`,
                    [req.params.transactionId, req.body.transaction_created_at]
                );
                if (!tx[0]) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 404, message: 'İşlem bulunamadı.' });
                }

                // Yetki: işlemi başlatan veya moderatör
                const { rows: mod } = await client.query(
                    `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                    [req.userId]
                );
                if (Number(tx[0].initiated_by_user_id) !== req.userId && !mod[0].is_mod) {
                    await client.query('ROLLBACK');
                    return sendResponse(reply, { statusCode: 403, message: 'Bu işlem için komisyon uygulama yetkiniz yok.' });
                }

                await client.query(
                    `CALL nolbir_flutter.sp_apply_transaction_commission(
                        $1::uuid, $2::timestamptz, $3::smallint, $4::numeric,
                        $5::smallint, $6::uuid, $7::int, $8::int, $9::int
                    )`,
                    [
                        req.params.transactionId,
                        req.body.transaction_created_at,
                        req.body.category_code ?? null,
                        String(req.body.base_amount),
                        req.body.currency ?? Number(tx[0].currency),
                        req.body.commission_pool_wallet_id,
                        req.body.user_id ?? null,
                        req.body.worker_user_id ?? null,
                        req.body.institution_id ?? null,
                    ]
                );
                await client.query('COMMIT');

                // Kesilen komisyonları döndür
                const { rows: commissions } = await client.query(
                    `SELECT id, commission_rule_id, charged_actor_type,
                            charged_user_id, charged_institution_id,
                            amount, currency, system_wallet_id, created_at
                       FROM nolbir_flutter.transaction_commissions
                      WHERE transaction_id = $1::uuid
                        AND transaction_created_at = $2::timestamptz`,
                    [req.params.transactionId, req.body.transaction_created_at]
                );

                return sendResponse(reply, {
                    statusCode: 200,
                    message: `${commissions.length} komisyon uygulandı.`,
                    data: {
                        transaction_id: req.params.transactionId,
                        commissions: commissions.map(c => ({
                            commission_id: c.id,
                            commission_rule_id: Number(c.commission_rule_id),
                            charged_actor_type: Number(c.charged_actor_type),
                            charged_actor_type_label: ['USER', 'WORKER', 'INSTITUTION'][Number(c.charged_actor_type)],
                            charged_user_id: c.charged_user_id ? Number(c.charged_user_id) : null,
                            charged_institution_id: c.charged_institution_id ? Number(c.charged_institution_id) : null,
                            amount: String(c.amount),
                            currency: Number(c.currency),
                            system_wallet_id: c.system_wallet_id,
                            created_at: c.created_at,
                        })),
                    },
                });
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 9) CÜZDAN BAKİYE AYARLAMA (admin/moderatör)
    // ============================================================
    // POST /api/v1/wallets/:walletId/adjust
    fastify.post('/api/v1/wallets/:walletId/adjust', {
        preHandler: [auth.authenticate],
        schema: {
            body: {
                type: 'object',
                required: ['amount'],
                properties: {
                    amount: { type: 'number' },
                    reason: { type: 'string', maxLength: 500 },
                },
            },
        },
    }, async (req, reply) => {
        try {
            const { rows: mod } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_is_moderator($1::int) AS is_mod`,
                [req.userId]
            );
            if (!mod[0].is_mod) {
                return sendResponse(reply, { statusCode: 403, message: 'Moderatör değilsiniz.' });
            }

            const { rows: w } = await fastify.pg.query(
                `SELECT id, wallet_type, user_id, institution_id, currency, balance, wallet_status
                   FROM nolbir_flutter.wallets
                  WHERE id = $1::uuid`,
                [req.params.walletId]
            );
            if (!w[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Cüzdan bulunamadı.' });
            }

            const walletType = Number(w[0].wallet_type);
            const ownerId = walletType === 1 ? Number(w[0].institution_id) : Number(w[0].user_id);

            const client = await fastify.pg.connect();
            try {
                await client.query('BEGIN');
                await client.query(
                    `CALL nolbir_flutter.sp_adjust_wallet_balance($1::smallint, $2::int, $3::smallint, $4::numeric)`,
                    [walletType, ownerId, Number(w[0].currency), String(req.body.amount)]
                );
                await client.query('COMMIT');
            } catch (err) {
                await client.query('ROLLBACK').catch(() => { });
                throw err;
            } finally {
                client.release();
            }

            const { rows: wAfter } = await fastify.pg.query(
                `SELECT id, wallet_number, wallet_type, currency, balance, wallet_status
                   FROM nolbir_flutter.wallets WHERE id = $1::uuid`,
                [req.params.walletId]
            );

            return sendResponse(reply, {
                statusCode: 200,
                message: 'Cüzdan bakiyesi ayarlandı.',
                data: {
                    wallet_id: wAfter[0].id,
                    wallet_number: wAfter[0].wallet_number,
                    wallet_type: Number(wAfter[0].wallet_type),
                    currency: Number(wAfter[0].currency),
                    old_balance: String(w[0].balance),
                    adjustment: String(req.body.amount),
                    new_balance: String(wAfter[0].balance),
                    reason: req.body.reason || null,
                    adjusted_by: req.userId,
                    adjusted_at: new Date().toISOString(),
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 10) KUPON PARTİSİ PDF İNDİRME
    // ============================================================
    // GET /api/v1/voucher-batches/:batchId/pdf
    fastify.get('/api/v1/voucher-batches/:batchId/pdf', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const batchId = Number(req.params.batchId);
            const { rows: vb } = await fastify.pg.query(
                `SELECT issuer_institution_id, pdf_object_key, batch_status, pdf_generated_at
                   FROM nolbir_flutter.voucher_batches
                  WHERE id = $1::int`,
                [batchId]
            );
            if (!vb[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Parti bulunamadı.' });
            }
            await assertFinanceInstitution(req.userId, Number(vb[0].issuer_institution_id));
            if (Number(vb[0].batch_status) !== 1) {
                return sendResponse(reply, {
                    statusCode: 409,
                    message: `Parti onaylı değil (durum: ${vb[0].batch_status}). Önce onaylayın.`,
                    error: { code: 'BATCH_NOT_APPROVED' },
                });
            }
            if (!vb[0].pdf_object_key) {
                return sendResponse(reply, {
                    statusCode: 404,
                    message: 'PDF henüz hazır değil. Birkaç saniye sonra tekrar deneyin.',
                    error: { code: 'PDF_NOT_READY' },
                });
            }
            const url = await fastify.files.object.presignedGet(
                'media-private', vb[0].pdf_object_key, { expirySeconds: 3600 }
            );
            return sendResponse(reply, {
                statusCode: 200,
                message: 'OK',
                data: {
                    batch_id: batchId,
                    pdf_url: url,
                    expires_in: 3600,
                    pdf_generated_at: vb[0].pdf_generated_at,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });

    // ============================================================
    // 11) KUPON AUDIT LOG (finans şirketi + moderatör)
    // ============================================================
    // GET /api/v1/voucher-batches/:batchId/audit
    fastify.get('/api/v1/voucher-batches/:batchId/audit', {
        preHandler: [auth.authenticate],
    }, async (req, reply) => {
        try {
            const batchId = Number(req.params.batchId);
            const { rows: vb } = await fastify.pg.query(
                `SELECT issuer_institution_id FROM nolbir_flutter.voucher_batches WHERE id = $1::int`,
                [batchId]
            );
            if (!vb[0]) {
                return sendResponse(reply, { statusCode: 404, message: 'Parti bulunamadı.' });
            }
            await assertFinanceInstitution(req.userId, Number(vb[0].issuer_institution_id));

            const lim = Math.min(200, Math.max(1, Number(req.query.limit) || 100));
            const { rows } = await fastify.pg.query(
                `SELECT val.id, val.batch_id, val.action_type, val.actor_user_id,
                        val.actor_institution_id, val.voucher_id, val.amount,
                        val.currency, val.details, val.created_at,
                        u.email AS actor_email,
                        i.institution_name AS actor_institution_name
                   FROM nolbir_flutter.voucher_audit_log val
                   LEFT JOIN nolbir_flutter.users u ON u.id = val.actor_user_id
                   LEFT JOIN nolbir_flutter.institutions i ON i.id = val.actor_institution_id
                  WHERE val.batch_id = $1::int
                  ORDER BY val.created_at DESC
                  LIMIT $2`,
                [batchId, lim]
            );

            const actionLabels = ['CREATED', 'APPROVED', 'REJECTED', 'CANCELLED', 'PDF_GENERATED', 'VOUCHER_REDEEMED'];
            return sendResponse(reply, {
                statusCode: 200, message: 'OK',
                data: {
                    batch_id: batchId,
                    items: rows.map(r => ({
                        audit_id: Number(r.id),
                        action_type: Number(r.action_type),
                        action_label: actionLabels[Number(r.action_type)] || 'UNKNOWN',
                        actor: r.actor_user_id ? {
                            user_id: Number(r.actor_user_id),
                            email: r.actor_email,
                            institution_id: r.actor_institution_id ? Number(r.actor_institution_id) : null,
                            institution_name: r.actor_institution_name,
                        } : null,
                        voucher_id: r.voucher_id,
                        amount: r.amount ? String(r.amount) : null,
                        currency: r.currency ? Number(r.currency) : null,
                        details: r.details,
                        created_at: r.created_at,
                    })),
                    count: rows.length,
                },
            });
        } catch (err) {
            return sendResponse(reply, {
                statusCode: err.statusCode || 500, message: err.message,
                error: err.code ? { code: err.code } : undefined,
            });
        }
    });
}

module.exports = financeRoutes;