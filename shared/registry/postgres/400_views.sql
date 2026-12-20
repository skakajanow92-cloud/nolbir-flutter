-- ============================================================================
-- 400_views.sql
-- Raporlama ve okuma view'ları: kurum veri paylaşım metrikleri, kurum
-- şeffaflık skoru, kullanıcı doğrulama bekleyen onayları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE VIEW public_institution_metrics AS
SELECT
    src.source_institution_id,
    gr.consumer_institution_id,
    gr.metric_key,
    gr.granted_at,
    CASE gr.metric_key
        WHEN 1 THEN (SELECT count(*) FROM marketplace_orders mo
                     WHERE mo.seller_institution_id = src.source_institution_id
                       AND mo.created_at >= date_trunc('month', CURRENT_DATE)
                       AND mo.order_status IN (0,1,2,3,4))
        WHEN 2 THEN (SELECT COALESCE(SUM(oi.line_total),0) FROM order_items oi
                     JOIN marketplace_orders mo ON mo.id = oi.order_id
                     WHERE oi.seller_institution_id = src.source_institution_id
                       AND mo.created_at >= date_trunc('month', CURRENT_DATE))
        WHEN 3 THEN (SELECT COALESCE(AVG(score),0) FROM ratings r
                     WHERE r.target_institution_id = src.source_institution_id
                       AND r.rating_status = 1)
        WHEN 4 THEN (SELECT count(*) FROM ratings r
                     WHERE r.target_institution_id = src.source_institution_id
                       AND r.rating_status = 1)
        WHEN 5 THEN (SELECT CASE WHEN count(*) = 0 THEN 0 ELSE
                          (SELECT count(*) FROM transaction_disputes_and_refunds d
                           JOIN transactions t ON t.id = d.transaction_id
                           WHERE t.receiver_wallet_id IN (SELECT id FROM wallets WHERE institution_id = src.source_institution_id)
                             AND d.created_at >= date_trunc('month', CURRENT_DATE))::numeric
                          / NULLIF(count(*),0) END
                     FROM marketplace_orders mo
                     WHERE mo.seller_institution_id = src.source_institution_id
                       AND mo.created_at >= date_trunc('month', CURRENT_DATE))
        WHEN 7 THEN (SELECT width_bucket(count(*), 0, 1000, 10) FROM worker_institution_positions w
                     WHERE w.institution_id = src.source_institution_id AND w.is_active)
        WHEN 8 THEN (SELECT compliance_status FROM institutions i
                     WHERE i.id = src.source_institution_id)
        ELSE NULL
    END AS value,
    CASE gr.metric_key
        WHEN 1 THEN 'count' WHEN 2 THEN 'TMT' WHEN 3 THEN 'score'
        WHEN 4 THEN 'count' WHEN 5 THEN 'ratio' WHEN 7 THEN 'band'
        WHEN 8 THEN 'enum' ELSE 'unknown'
    END AS value_unit
FROM institution_data_exchange_grants gr
JOIN LATERAL (SELECT gr.source_institution_id AS source_institution_id) src ON true
WHERE gr.is_active AND gr.revoked_at IS NULL;

CREATE OR REPLACE VIEW institution_transparency_score AS
SELECT
    gr.source_institution_id,
    COUNT(DISTINCT gr.metric_key)
        FILTER (WHERE gr.is_active AND gr.revoked_at IS NULL) AS granted_metric_count,
    COALESCE(SUM(
        CASE gr.metric_key
            WHEN 1 THEN 10 WHEN 2 THEN 15 WHEN 3 THEN 20 WHEN 4 THEN 5
            WHEN 5 THEN 15 WHEN 6 THEN 10 WHEN 7 THEN 5  WHEN 8 THEN 20 WHEN 9 THEN 10
            ELSE 0
        END
    ) FILTER (WHERE gr.is_active AND gr.revoked_at IS NULL), 0)::int AS weight_sum,
    ROUND(
        (COALESCE(SUM(CASE gr.metric_key
            WHEN 1 THEN 10 WHEN 2 THEN 15 WHEN 3 THEN 20 WHEN 4 THEN 5
            WHEN 5 THEN 15 WHEN 6 THEN 10 WHEN 7 THEN 5  WHEN 8 THEN 20 WHEN 9 THEN 10
            ELSE 0
        END) FILTER (WHERE gr.is_active AND gr.revoked_at IS NULL), 0)::numeric / 110) * 100,
        2
    ) AS transparency_pct
FROM institution_data_exchange_grants gr
JOIN institutions src ON src.id = gr.source_institution_id
WHERE src.is_active
GROUP BY gr.source_institution_id;

CREATE OR REPLACE VIEW user_verification_pending_approvals AS SELECT
    a.id AS approval_id, a.approval_type, a.approval_status, a.created_at, a.expires_at,
    (a.request_data ->> 'target_user_id')::int              AS target_user_id,
    (a.request_data ->> 'requested_level')::smallint        AS requested_level,
    (a.request_data ->> 'document_id')::uuid                AS document_id,
    (a.request_data ->> 'country_code')::smallint           AS country_code,
    (a.request_data ->> 'session_id')::uuid                 AS session_id,
    (a.request_data ->> 'session_completed_at')             AS session_completed_at,
    (a.request_data ->> 'user_note')                        AS user_note,
    a.requester_root_id FROM approvals a
    WHERE a.approval_type IN (11, 12, 13)
  AND a.approval_status = 0;
COMMENT ON VIEW user_verification_pending_approvals IS
 'Kullanıcı doğrulama (B1/B2/C1) için açılmış bekleyen onay kayıtları. C1 için session_id ve session_completed_at dolu gelir.';

COMMIT;