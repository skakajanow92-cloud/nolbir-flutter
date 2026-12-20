/**
 * Nolbir Sentinel - PostgreSQL Provisioning Servisi (FOUNDER-ONLY)
 *
 * MİMARİ DEĞİŞİKLİK (bkz. sohbet geçmişi): Genesis artık worker/admin
 * OLUŞTURMAZ. Kurucu ortaklar henüz var olmayan kurumlarda yönetici/
 * çalışan olamaz (worker gereksiz) ve maaşlı admin olamaz (22 numaralı
 * patch'teki fn_assert_not_shareholder / fn_assert_not_admin görevler
 * ayrılığı ilkesiyle birebir uyumlu — shareholder ile admin/salaried-worker
 * karşılıklı dışlanıyor). Bu dosya SADECE şunu kurar:
 *
 *   users              (normal kullanıcı kimliği)
 *   user_wallets       (normal kullanıcı cüzdanı)
 *   system_shareholders (ortaklık kaydı — share_percentage, board_member)
 *   founder_wallets     (temettü cüzdanı)
 *
 * ESKİDEN bu dosyada olup ARTIK OLMAYANLAR: workers, worker_wallets,
 * worker_settings, admins, admin_wallets — ve bunlara bağlı tüm
 * validasyonlar (admin_level, permissions).
 *
 * Bu endpoint her çağrıldığında YENİ VE BAĞIMSIZ bir ortak oluşturur
 * (delta/expand kavramı yok — bkz. system_routes.js). system_shareholders
 * toplam %100 kuralı zaten DB seviyesinde fn_check_total_share_percentage
 * trigger'ı ile zorlanıyor (01core.sql) — burada tekrar edilmiyor.
 */
//const enums = require('../../enums/index.js');
//const { parseAppNoArray } = require('../../utils/app_no.js');

const ALL_APP_IDS = Array.from({ length: 30 }, (_, i) => i + 1); // app1..app30

const pgProvisioner = {
  async create(client, genesis) {
    const { identity, shareholder, modules } = genesis;

    // --- 1. Şema/Enum doğrulamaları ---

    if (!identity?.email) {
      throw new Error('genesis.json: identity.email zorunludur (users.email NOT NULL).');
    }

    if (!shareholder || typeof shareholder.share_percentage !== 'number') {
      throw new Error('genesis.json: shareholder.share_percentage zorunludur (0 < x <= 1.0000).');
    }
    if (shareholder.share_percentage <= 0 || shareholder.share_percentage > 1) {
      throw new Error(`genesis.json: shareholder.share_percentage 0 ile 1.0000 arasında olmalıdır (gelen: ${shareholder.share_percentage}).`);
    }
    if (typeof shareholder.board_member !== 'boolean') {
      // Bilinçli olarak sessiz varsayılan YOK — her ortağın oy hakkı açıkça belirtilmeli.
      throw new Error('genesis.json: shareholder.board_member (true/false) açıkça belirtilmelidir.');
    }

    const genderValue = enums.toValue('user_gender', (identity.gender || 'MALE').toString().toUpperCase());

    let countryCodeValue = null;
    if (identity.nationality_country_code) {
      countryCodeValue = enums.toValue('country_code', identity.nationality_country_code.toString().toUpperCase());
    }

    // modules.active_app_ids verilmemişse ortak varsayılan olarak platformun
    // TAMAMINA (app1..app30) normal kullanıcı sıfatıyla dahil edilir — bu
    // sadece users.app_ids (müşteri/kullanıcı ilgi alanı) alanıdır, ortaklığın
    // yönetim/onay yetkisiyle İLGİSİ YOKTUR (system_shareholders'ta app_ids
    // diye bir sütun zaten yok — ortağın yönetim kapsamı zaten kısıtsız).
    const appIds = modules?.active_app_ids?.length
      ? parseAppNoArray(modules.active_app_ids)
      : ALL_APP_IDS;

    const partnerTypeValue = enums.toValue('partner_type', shareholder.partner_type || 'FOUNDING_PARTNER');

    const provisioningStatusValue = enums.toValue('user_provisioning_status', 'ACTIVE');
    const verificationMethodValue = enums.toValue('identity_verification_method', 'DOCUMENT_REVIEW');

    const query = `
      WITH new_user AS (
        INSERT INTO users (
            full_name, user_name, local_doc_no, global_doc_no,
            email, phone_no, password_hash, digital_pin,
            gender, nationality_country_code, birth_date,
            local_doc_expiry_date, global_doc_expiry_date,
            app_ids, provisioning_status, is_active, is_verified,
            identity_verification_method, identity_verified_at
        )
        VALUES (
            $1, $2, $3, $4, $5, $6,
            crypt($7, gen_salt('bf', 10)),
            crypt($8, gen_salt('bf', 10)),
            $9, $10, $11, $12, $13,
            $14::SMALLINT[], $15, true, true,
            $16, CURRENT_TIMESTAMP
        )
        RETURNING id
      ),
      create_user_wallet AS (
        INSERT INTO user_wallets (user_id, wallet_number)
        SELECT id, 'UW-' || id || '-' || (floor(random() * 9000 + 1000))::text FROM new_user
      ),
      create_shareholder AS (
        -- users.is_founder diye bir kolon YOK — kurucu/ortaklık kaydı
        -- system_shareholders üzerinden tutulur (N-Founder mimarisi).
        -- identity_verified_by_admin_id KASITLI OLARAK NULL bırakılır: bu
        -- akışta hiçbir admin yok, doğrulama genesisGuard'dan geçmiş
        -- operatörün kendisine (self-attested) aittir.
        INSERT INTO system_shareholders (user_id, share_percentage, partner_type, board_member)
        SELECT id, $17, $18, $19 FROM new_user
        RETURNING id
      ),
      create_founder_wallet AS (
        -- fn_distribute_founder_dividends (03finance_accounting.sql) SADECE
        -- founder_wallets'ta satırı olan shareholder'lara temettü yazar —
        -- bu satır olmadan ortak sessizce hiçbir temettü alamaz.
        INSERT INTO founder_wallets (shareholder_id, user_id, wallet_number)
        SELECT cs.id, nu.id, 'FW-' || nu.id || '-' || (floor(random() * 9000 + 1000))::text
        FROM create_shareholder cs, new_user nu
      )
      SELECT nu.id AS user_id, cs.id AS shareholder_id
      FROM new_user nu, create_shareholder cs;
    `;

    const values = [
      identity.full_name,                        // $1
      identity.user_name,                        // $2
      identity.documents?.local || null,         // $3
      identity.documents?.global || null,        // $4
      identity.email,                             // $5
      identity.phone_no || null,                  // $6
      identity.credentials.password_raw,          // $7
      identity.credentials.digital_pin_raw,        // $8
      genderValue,                                 // $9
      countryCodeValue,                            // $10
      identity.birth_date || null,                 // $11
      identity.documents?.local_expiry || null,    // $12
      identity.documents?.global_expiry || null,   // $13
      appIds,                                       // $14 (smallint[])
      provisioningStatusValue,                     // $15
      verificationMethodValue,                     // $16
      shareholder.share_percentage,                // $17
      partnerTypeValue,                             // $18
      shareholder.board_member,                    // $19
    ];

    const res = await client.query(query, values);

    if (!res.rows[0]) {
      throw new Error('Ortak PostgreSQL katmanında oluşturulamadı.');
    }

    return { userId: res.rows[0].user_id, shareholderId: res.rows[0].shareholder_id };
  },

  /**
   * Rollback: transaction zaten ROLLBACK edilir (index.js), bu sadece
   * transaction DIŞINDA bir hata senaryosu için manuel temizlik.
   */
  async rollback(client, userId) {
    if (!userId) return;
    console.warn(`🚨 PG Provisioner: ${userId} ID'li kullanıcı siliniyor (Rollback)...`);
    await client.query('DELETE FROM users WHERE id = $1', [userId]);
  }
};

module.exports = pgProvisioner;