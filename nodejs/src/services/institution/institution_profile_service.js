// src/services/institution/institution_profile_service.js
//
// Kurum profili görüntüleme + kurum arama.

function institutionProfileService(fastify) {
    const pg = () => fastify.pg;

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
        const lim = Math.min(50, Math.max(1, Number(limit) || 20));

        // q boş veya 2 karakterden azsa filtre uygulanmaz — tüm aktif kurumlar döner.
        // 2+ karakterse isim/vergi no'ya göre filtre uygulanır.
        const conds = ['i.is_active = true', 'i.compliance_status = 0'];
        const params = [];
        let i = 1;

        if (term.length >= 2) {
            conds.push(`(i.institution_name ILIKE $${i} OR i.tax_number ILIKE $${i})`);
            params.push(`%${term}%`);
            i++;
        }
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
            next_cursor: null,
        };
    }

    return {
        getInstitutionProfile,
        searchInstitutions,
    };
}

module.exports = institutionProfileService;