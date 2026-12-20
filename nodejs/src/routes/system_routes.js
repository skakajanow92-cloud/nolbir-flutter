// src/routes/system_routes.js
const genesisService = require('../services/genesis_service');
const authService = require('../services/auth_service');

async function systemRoutes(fastify, _opts) {
  const genesis = genesisService(fastify);
  const svc = authService(fastify);

  // ============================================================
  // SAĞLIK
  // ============================================================
  fastify.get('/health', async () => ({
    status: 'online', engine: 'Nolbir Sentinel', version: '2.0.0',
  }));

  // ============================================================
  // GENESIS
  // ============================================================
  fastify.get('/genesis/status', async (_req, reply) => {
    try {
      const s = await genesis.status();
      return reply.send({ success: true, statusCode: 200, data: s, error: null });
    } catch (err) {
      return reply.code(500).send({
        success: false, statusCode: 500, data: null,
        message: err.message, error: { code: 'STATUS_FAILED' },
      });
    }
  });

  fastify.post('/genesis/run-all', { preHandler: [fastify.genesisGuard] }, async (req, reply) => {
    try {
      fastify.log.info('🟢 [genesis/run-all] başladı');
      const out = await genesis.runAll({
        ipAddress: req.genesisAuditContext?.ip || req.ip,
        deviceInfo: req.headers['user-agent'] || null,
      });
      return reply.code(201).send({
        success: true, statusCode: 201, data: out,
        message: `${out.companies.length} şirket kuruldu.`,
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 genesis/run-all');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'GENESIS_RUN_ALL_FAILED' },
      });
    }
  });

  fastify.post('/genesis/docs/company', { preHandler: [fastify.genesisGuard] }, async (req, reply) => {
    try {
      if (!req.isMultipart || !req.isMultipart()) {
        return reply.code(415).send({
          success: false, statusCode: 415, data: null,
          message: 'multipart/form-data gerekli.',
          error: { code: 'NOT_MULTIPART' },
        });
      }
      const files = {};
      const fields = {};
      for await (const part of req.parts()) {
        if (part.type === 'file') {
          const buffer = await part.toBuffer();
          files[part.fieldname] = {
            buffer, mimetype: part.mimetype,
            fileName: part.filename, size: buffer.length,
          };
        } else {
          fields[part.fieldname] = String(part.value);
        }
      }
      const companyId = Number(fields.company_id);
      if (!companyId || Number.isNaN(companyId)) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'company_id zorunlu.',
          error: { code: 'COMPANY_ID_REQUIRED' },
        });
      }
      const { rows } = await fastify.pg.query(
        `SELECT founder_user_id FROM nolbir_flutter.system_setup_state WHERE id = 1`
      );
      if (!rows[0]?.founder_user_id) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'Genesis tamamlanmamış.',
          error: { code: 'GENESIS_NOT_STARTED' },
        });
      }
      const out = await genesis.uploadCompanyDocs({
        companyId, files, fields,
        uploadedByUserId: rows[0].founder_user_id,
      });
      return reply.code(201).send({
        success: true, statusCode: 201, data: out,
        message: 'Şirket evrakları yüklendi.',
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 genesis/docs/company');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'COMPANY_DOCS_UPLOAD_FAILED' },
      });
    }
  });

  fastify.post('/genesis/docs/partner', { preHandler: [fastify.genesisGuard] }, async (req, reply) => {
    try {
      if (!req.isMultipart || !req.isMultipart()) {
        return reply.code(415).send({
          success: false, statusCode: 415, data: null,
          message: 'multipart/form-data gerekli.',
          error: { code: 'NOT_MULTIPART' },
        });
      }
      const files = {};
      const fields = {};
      for await (const part of req.parts()) {
        if (part.type === 'file') {
          const buffer = await part.toBuffer();
          files[part.fieldname] = {
            buffer, mimetype: part.mimetype,
            fileName: part.filename, size: buffer.length,
          };
        } else {
          fields[part.fieldname] = String(part.value);
        }
      }
      const companyId = Number(fields.company_id);
      const partnerEmail = String(fields.partner_email || '').trim().toLowerCase();
      if (!companyId) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'company_id zorunlu.',
          error: { code: 'COMPANY_ID_REQUIRED' },
        });
      }
      if (!partnerEmail) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'partner_email zorunlu.',
          error: { code: 'PARTNER_EMAIL_REQUIRED' },
        });
      }
      const { rows } = await fastify.pg.query(
        `SELECT founder_user_id FROM nolbir_flutter.system_setup_state WHERE id = 1`
      );
      if (!rows[0]?.founder_user_id) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'Genesis tamamlanmamış.',
          error: { code: 'GENESIS_NOT_STARTED' },
        });
      }
      const out = await genesis.uploadPartnerDocs({
        companyId, partnerEmail, files, fields,
        uploadedByUserId: rows[0].founder_user_id,
      });
      return reply.code(201).send({
        success: true, statusCode: 201, data: out,
        message: 'Ortak evrakları yüklendi.',
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 genesis/docs/partner');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'PARTNER_DOCS_UPLOAD_FAILED' },
      });
    }
  });

  // ============================================================
  // WORKER DOĞRULAMA YARDIMCISI
  // ============================================================
  async function getPlatformVerifierContext(fastify, userId) {
    const { rows: plt } = await fastify.pg.query(
      `SELECT i.id FROM nolbir_flutter.institutions i
         JOIN nolbir_flutter.institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active
        LIMIT 1`
    );
    if (!plt[0]) return { ok: false, code: 'PLATFORM_NOT_READY' };
    const platformInstId = plt[0].id;

    const { rows: perm } = await fastify.pg.query(
      `SELECT nolbir_flutter.fn_user_has_permission($1, $2, 3204::smallint) AS has`,
      [userId, platformInstId]
    );
    if (!perm[0]?.has) return { ok: false, code: 'FORBIDDEN', platformInstId };

    return { ok: true, platformInstId };
  }

  // ============================================================
  // B1/B2/C1 — BEKLEYEN ONAYLAR
  // ============================================================
  fastify.get('/verification/pending', { preHandler: [svc.authenticate] }, async (req, reply) => {
    try {
      const ctx = await getPlatformVerifierContext(fastify, req.userId);
      if (!ctx.ok) {
        return reply.code(ctx.code === 'FORBIDDEN' ? 403 : 409).send({
          success: false, statusCode: ctx.code === 'FORBIDDEN' ? 403 : 409, data: null,
          message: ctx.code === 'FORBIDDEN'
            ? 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.'
            : 'Platform kurumu (OPERATIONS_UI_MANAGEMENT) yok.',
          error: { code: ctx.code },
        });
      }

      const { rows } = await fastify.pg.query(
        `SELECT
                a.id AS approval_id,
                a.approval_type,
                a.approval_status,
                a.created_at,
                a.expires_at,
                a.request_data,
                u.id AS target_user_id,
                u.email AS target_email,
                u.full_name AS target_full_name,
                u.phone_no AS target_phone,
                d.id AS document_id,
                d.document_type,
                d.document_number,
                d.country_code,
                d.valid_from,
                d.valid_until,
                d.verification_status AS doc_verification_status,
                s.id AS session_id,
                s.verification_method AS session_method,
                s.session_status AS session_status,
                s.scheduled_at AS session_scheduled_at,
                s.conducted_at AS session_conducted_at,
                s.recording_media_id AS session_recording_media_id
             FROM nolbir_flutter.approvals a
             JOIN nolbir_flutter.users u
                  ON u.id = (a.request_data ->> 'target_user_id')::int
             LEFT JOIN nolbir_flutter.user_country_documents d
                  ON d.id = (a.request_data ->> 'document_id')::uuid
             LEFT JOIN nolbir_flutter.identity_verification_sessions s
                  ON s.id = (a.request_data ->> 'session_id')::uuid
             WHERE a.approval_type IN (11, 12, 13)
               AND a.approval_status = 0
             ORDER BY a.created_at ASC
             LIMIT 200`
      );

      const levelName = { 11: 'B1', 12: 'B2', 13: 'C1' };
      return reply.send({
        success: true, statusCode: 200,
        data: {
          items: rows.map((r) => ({
            approval_id: r.approval_id,
            type: levelName[r.approval_type] || 'UNKNOWN',
            approval_type: r.approval_type,
            requested_level: (r.request_data && r.request_data.requested_level) || null,
            target_user: {
              id: r.target_user_id,
              email: r.target_email,
              full_name: r.target_full_name,
              phone_no: r.target_phone,
            },
            document: r.document_id ? {
              id: r.document_id,
              document_type: Number(r.document_type),
              document_number: r.document_number,
              country_code: Number(r.country_code),
              valid_from: r.valid_from,
              valid_until: r.valid_until,
              verification_status: Number(r.doc_verification_status),
            } : null,
            session: r.session_id ? {
              id: r.session_id,
              method: Number(r.session_method),
              status: Number(r.session_status),
              scheduled_at: r.session_scheduled_at,
              conducted_at: r.session_conducted_at,
              recording_media_id: r.session_recording_media_id,
            } : null,
            requested_at: r.created_at,
            expires_at: r.expires_at,
          })),
          count: rows.length,
        },
        error: null,
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 /verification/pending');
      return reply.code(500).send({
        success: false, statusCode: 500, data: null,
        message: err.message, error: { code: 'PENDING_FAILED' },
      });
    }
  });

  // ============================================================
  // ONAY — B1 / B2 / C1 (session_id desteği ile)
  // ============================================================
  fastify.post('/verification/approve', {
    preHandler: [svc.authenticate],
    schema: {
      body: {
        type: 'object',
        required: ['approval_id'],
        properties: {
          approval_id: { type: 'string', format: 'uuid' },
          reviewer_notes: { type: 'string', maxLength: 1000 },
          valid_until: { type: 'string', format: 'date' },
          session_id: { type: 'string', format: 'uuid' },
        },
      },
    },
  }, async (req, reply) => {
    const workerUserId = req.userId;
    const approvalId = req.body.approval_id;
    const notes = req.body.reviewer_notes || null;
    const bodySessionId = req.body.session_id || null;

    try {
      const ctx = await getPlatformVerifierContext(fastify, workerUserId);
      if (!ctx.ok) {
        return reply.code(ctx.code === 'FORBIDDEN' ? 403 : 409).send({
          success: false, statusCode: ctx.code === 'FORBIDDEN' ? 403 : 409, data: null,
          message: ctx.code === 'FORBIDDEN'
            ? 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.'
            : 'Platform kurumu (OPERATIONS_UI_MANAGEMENT) yok.',
          error: { code: ctx.code },
        });
      }

      const client = await fastify.pg.connect();
      try {
        await client.query('BEGIN');

        const { rows: apRows } = await client.query(
          `SELECT id, approval_type, approval_status, request_data, requester_root_id
             FROM nolbir_flutter.approvals
            WHERE id = $1 AND approval_type IN (11, 12, 13)
            FOR UPDATE`,
          [approvalId]
        );
        const ap = apRows[0];
        if (!ap) {
          await client.query('ROLLBACK');
          return reply.code(404).send({
            success: false, statusCode: 404, data: null,
            message: 'Onay kaydı bulunamadı veya kullanıcı doğrulama başvurusu değil.',
            error: { code: 'APPROVAL_NOT_FOUND' },
          });
        }
        if (Number(ap.approval_status) !== 0) {
          await client.query('ROLLBACK');
          return reply.code(409).send({
            success: false, statusCode: 409, data: null,
            message: `Bu başvuru zaten sonuçlanmış (durum: ${ap.approval_status}).`,
            error: { code: 'APPROVAL_ALREADY_DECIDED' },
          });
        }

        const rd = (typeof ap.request_data === 'string')
          ? JSON.parse(ap.request_data) : ap.request_data;

        const targetUserId = Number(rd.target_user_id);
        const requestedLevel = Number(rd.requested_level);
        const documentId = rd.document_id || null;
        const sessionId = bodySessionId || rd.session_id || null;

        // Kendi kendini onaylama engeli
        if (targetUserId === Number(workerUserId)) {
          await client.query('ROLLBACK');
          return reply.code(409).send({
            success: false, statusCode: 409, data: null,
            message: 'Kendi başvurunuzu onaylayamazsınız.',
            error: { code: 'SELF_APPROVAL_FORBIDDEN' },
          });
        }

        // Hedef kullanıcı aktif mi?
        const { rows: u } = await client.query(
          `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`,
          [targetUserId]
        );
        if (!u[0] || !u[0].is_active) {
          await client.query('ROLLBACK');
          return reply.code(409).send({
            success: false, statusCode: 409, data: null,
            message: 'Hedef kullanıcı aktif değil.',
            error: { code: 'TARGET_INACTIVE' },
          });
        }

        // Belge kontrolü (B1, B2)
        if (requestedLevel === 2 || requestedLevel === 3) {
          if (!documentId) {
            await client.query('ROLLBACK');
            return reply.code(400).send({
              success: false, statusCode: 400, data: null,
              message: 'Onay kaydında document_id yok.',
              error: { code: 'DOCUMENT_MISSING' },
            });
          }
          const { rows: docRows } = await client.query(
            `SELECT id, verification_status FROM nolbir_flutter.user_country_documents WHERE id = $1 FOR UPDATE`,
            [documentId]
          );
          const doc = docRows[0];
          if (!doc) {
            await client.query('ROLLBACK');
            return reply.code(404).send({
              success: false, statusCode: 404, data: null,
              message: 'Belge bulunamadı.',
              error: { code: 'DOCUMENT_NOT_FOUND' },
            });
          }
          if (Number(doc.verification_status) !== 0) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: `Belge zaten işlenmiş (verification_status: ${doc.verification_status}).`,
              error: { code: 'DOCUMENT_ALREADY_PROCESSED' },
            });
          }
        }

        // B2 için B1 zorunlu
        if (requestedLevel === 3) {
          const { rows: b1 } = await client.query(
            `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
              LIMIT 1`,
            [targetUserId]
          );
          if (!b1[0]) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: 'B2 onayı için önce B1 onayı gerekli.',
              error: { code: 'B1_REQUIRED' },
            });
          }
        }

        // A2 zorunlu (B1+)
        if (requestedLevel >= 2) {
          const { rows: a2 } = await client.query(
            `SELECT 1 FROM nolbir_flutter.user_verification_levels
              WHERE user_id = $1 AND verification_level = 1 AND level_status = 0
                AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
              LIMIT 1`,
            [targetUserId]
          );
          if (!a2[0]) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: 'B1+ onayı için önce A2 (telefon) doğrulaması gerekli.',
              error: { code: 'A2_REQUIRED' },
            });
          }
        }

        // C1 için session zorunlu
        if (requestedLevel === 4) {
          if (!sessionId) {
            await client.query('ROLLBACK');
            return reply.code(400).send({
              success: false, statusCode: 400, data: null,
              message: 'C1 onayı için session_id zorunlu.',
              error: { code: 'SESSION_ID_REQUIRED' },
            });
          }
          const { rows: sessRows } = await client.query(
            `SELECT id, target_user_id, conducted_by_user_id, session_status, conducted_at,
                    recording_media_id, verification_method
               FROM nolbir_flutter.identity_verification_sessions
              WHERE id = $1 FOR UPDATE`,
            [sessionId]
          );
          const sess = sessRows[0];
          if (!sess) {
            await client.query('ROLLBACK');
            return reply.code(404).send({
              success: false, statusCode: 404, data: null,
              message: 'C1 session bulunamadı.',
              error: { code: 'SESSION_NOT_FOUND' },
            });
          }
          if (Number(sess.target_user_id) !== targetUserId) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: 'C1 session hedef kullanıcıyla eşleşmiyor.',
              error: { code: 'SESSION_USER_MISMATCH' },
            });
          }
          if (Number(sess.session_status) !== 1) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: 'C1 onayı için önce görüşme tamamlanmalı (session_status = 1).',
              error: { code: 'SESSION_NOT_COMPLETED' },
            });
          }
          if (!sess.conducted_at) {
            await client.query('ROLLBACK');
            return reply.code(409).send({
              success: false, statusCode: 409, data: null,
              message: 'C1 session için conducted_at zorunlu.',
              error: { code: 'SESSION_TIME_MISSING' },
            });
          }
          const requireRecording = process.env.C1_RECORDING_REQUIRED === 'true';
          if (requireRecording && !sess.recording_media_id) {
            await client.query('ROLLBACK');
            return reply.code(400).send({
              success: false, statusCode: 400, data: null,
              message: 'C1 onayı için recording_media_id zorunlu (production).',
              error: { code: 'RECORDING_REQUIRED' },
            });
          }
        }

        // Aynı seviyede süresi dolmuş eski kayıt varsa EXPIRED
        await client.query(
          `UPDATE nolbir_flutter.user_verification_levels
              SET level_status = 1
            WHERE user_id = $1
              AND verification_level = $2
              AND level_status = 0
              AND valid_until IS NOT NULL
              AND valid_until <= CURRENT_TIMESTAMP`,
          [targetUserId, requestedLevel]
        );

        // Belge doğrulandı
        if (documentId) {
          await client.query(
            `UPDATE nolbir_flutter.user_country_documents
                SET verification_status = 1,
                    reviewed_by_user_id = $1,
                    reviewed_at = CURRENT_TIMESTAMP,
                    rejection_reason = NULL
              WHERE id = $2`,
            [workerUserId, documentId]
          );
        }

        const validUntil = req.body.valid_until
          ? `${req.body.valid_until}T23:59:59Z`
          : null;

        const { rows: vRows } = await client.query(
          `INSERT INTO nolbir_flutter.user_verification_levels
              (user_id, verification_level, level_status,
               document_id, session_id, verified_at, valid_until)
           VALUES ($1, $2, 0, $3, $4, CURRENT_TIMESTAMP, $5)
           ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING
           RETURNING id`,
          [targetUserId, requestedLevel, documentId, sessionId, validUntil]
        );

        // approvals → APPROVED
        await client.query(
          `UPDATE nolbir_flutter.approvals
              SET approval_status = 1,
                  decided_at = CURRENT_TIMESTAMP,
                  updated_at = CURRENT_TIMESTAMP,
                  reviewer_notes = COALESCE($2, reviewer_notes)
            WHERE id = $1`,
          [approvalId, notes]
        );

        await client.query('COMMIT');

        fastify.log.info(
          { approvalId, targetUserId, requestedLevel, workerUserId, documentId, sessionId },
          '🟢 Kullanıcı doğrulama onaylandı'
        );

        return reply.send({
          success: true, statusCode: 200,
          data: {
            approval_id: approvalId,
            approval_status: 1,
            target_user_id: targetUserId,
            requested_level: requestedLevel,
            verification_inserted: vRows.length > 0,
            document_id: documentId,
            session_id: sessionId,
          },
          message: 'Başvuru onaylandı.',
        });
      } catch (err) {
        await client.query('ROLLBACK').catch(() => { });
        throw err;
      } finally {
        client.release();
      }
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code, stack: err.stack }, '🔴 /verification/approve');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'APPROVE_FAILED' },
      });
    }
  });

  // ============================================================
  // RED — B1 / B2 / C1
  // ============================================================
  fastify.post('/verification/reject', {
    preHandler: [svc.authenticate],
    schema: {
      body: {
        type: 'object',
        required: ['approval_id', 'rejection_reason'],
        properties: {
          approval_id: { type: 'string', format: 'uuid' },
          rejection_reason: { type: 'string', minLength: 3, maxLength: 1000 },
        },
      },
    },
  }, async (req, reply) => {
    const workerUserId = req.userId;
    const approvalId = req.body.approval_id;
    const reason = req.body.rejection_reason;

    try {
      const ctx = await getPlatformVerifierContext(fastify, workerUserId);
      if (!ctx.ok) {
        return reply.code(ctx.code === 'FORBIDDEN' ? 403 : 409).send({
          success: false, statusCode: ctx.code === 'FORBIDDEN' ? 403 : 409, data: null,
          message: ctx.code === 'FORBIDDEN'
            ? 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.'
            : 'Platform kurumu yok.',
          error: { code: ctx.code },
        });
      }

      const client = await fastify.pg.connect();
      try {
        await client.query('BEGIN');

        const { rows: apRows } = await client.query(
          `SELECT id, approval_status, request_data
             FROM nolbir_flutter.approvals
            WHERE id = $1 AND approval_type IN (11, 12, 13)
            FOR UPDATE`,
          [approvalId]
        );
        const ap = apRows[0];
        if (!ap) {
          await client.query('ROLLBACK');
          return reply.code(404).send({
            success: false, statusCode: 404, data: null,
            message: 'Onay kaydı bulunamadı.',
            error: { code: 'APPROVAL_NOT_FOUND' },
          });
        }
        if (Number(ap.approval_status) !== 0) {
          await client.query('ROLLBACK');
          return reply.code(409).send({
            success: false, statusCode: 409, data: null,
            message: 'Bu başvuru zaten sonuçlanmış.',
            error: { code: 'APPROVAL_ALREADY_DECIDED' },
          });
        }

        const rd = (typeof ap.request_data === 'string')
          ? JSON.parse(ap.request_data) : ap.request_data;
        const documentId = rd.document_id || null;

        if (documentId) {
          await client.query(
            `UPDATE nolbir_flutter.user_country_documents
                SET verification_status = 2,
                    reviewed_by_user_id = $1,
                    reviewed_at = CURRENT_TIMESTAMP,
                    rejection_reason = $2
              WHERE id = $3`,
            [workerUserId, reason, documentId]
          );
        }

        await client.query(
          `UPDATE nolbir_flutter.approvals
              SET approval_status = 2,
                  decided_at = CURRENT_TIMESTAMP,
                  updated_at = CURRENT_TIMESTAMP,
                  reviewer_notes = $2
            WHERE id = $1`,
          [approvalId, reason]
        );

        await client.query('COMMIT');

        fastify.log.info({ approvalId, workerUserId, reason }, '🟡 Kullanıcı doğrulama reddedildi');

        return reply.send({
          success: true, statusCode: 200,
          data: {
            approval_id: approvalId,
            approval_status: 2,
            document_id: documentId,
            rejection_reason: reason,
          },
          message: 'Başvuru reddedildi.',
        });
      } catch (err) {
        await client.query('ROLLBACK').catch(() => { });
        throw err;
      } finally {
        client.release();
      }
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code, stack: err.stack }, '🔴 /verification/reject');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'REJECT_FAILED' },
      });
    }
  });

  // ============================================================
  // C1 SESSION'LARI
  // ============================================================

  // POST /system/verification/sessions — C1 görüşmesi planla
  fastify.post('/verification/sessions', {
    preHandler: [svc.authenticate],
    schema: {
      body: {
        type: 'object',
        required: ['target_user_id', 'verification_method'],
        properties: {
          target_user_id: { type: 'integer' },
          verification_method: { type: 'integer', enum: [0, 1] },
          branch_id: { type: 'string', format: 'uuid' },
          scheduled_at: { type: 'string' },
          target_verification_tier: { type: 'integer', default: 4 },
          worker_notes: { type: 'string' },
        },
      },
    },
  }, async (req, reply) => {
    const workerUserId = req.userId;
    const {
      target_user_id, verification_method, branch_id,
      scheduled_at, target_verification_tier = 4, worker_notes,
    } = req.body;

    try {
      const ctx = await getPlatformVerifierContext(fastify, workerUserId);
      if (!ctx.ok) {
        return reply.code(403).send({
          success: false, statusCode: 403, data: null,
          message: 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.',
          error: { code: ctx.code },
        });
      }

      if (Number(target_user_id) === Number(workerUserId)) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'Kendi C1 görüşmenizi oluşturamazsınız.',
          error: { code: 'SELF_VERIFICATION_FORBIDDEN' },
        });
      }
      if (verification_method === 0 && !branch_id) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'IN_PERSON için branch_id zorunlu.',
          error: { code: 'BRANCH_REQUIRED' },
        });
      }
      if (verification_method === 1 && branch_id) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'LIVE_CALL için branch_id NULL olmalı.',
          error: { code: 'BRANCH_NOT_ALLOWED' },
        });
      }

      // Ön koşul 1: B1 aktif
      const { rows: b1 } = await fastify.pg.query(
        `SELECT 1 FROM nolbir_flutter.user_verification_levels
          WHERE user_id = $1 AND verification_level = 2 AND level_status = 0
            AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
          LIMIT 1`,
        [target_user_id]
      );
      if (!b1[0]) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'C1 başvurusu için önce B1 doğrulaması tamamlanmalı.',
          error: { code: 'B1_REQUIRED' },
        });
      }

      // Ön koşul 3: Kullanıcı C1 başvurusu açmış olmalı (approval_type=13, status=pending)
      const { rows: ap } = await fastify.pg.query(
        `SELECT id FROM nolbir_flutter.approvals
          WHERE approval_type = 13 AND approval_status = 0
            AND (request_data ->> 'target_user_id')::int = $1
          LIMIT 1`,
        [target_user_id]
      );
      if (!ap[0]) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'Kullanıcının bekleyen C1 başvurusu yok. Önce kullanıcı başvuru açmalı.',
          error: { code: 'C1_APPLICATION_MISSING' },
        });
      }

      const { rows: existing } = await fastify.pg.query(
        `SELECT id FROM nolbir_flutter.identity_verification_sessions
          WHERE target_user_id = $1 AND session_status IN (0, 1)
          LIMIT 1`,
        [target_user_id]
      );
      if (existing[0]) {
        return reply.code(409).send({
          success: false, statusCode: 409, data: null,
          message: 'Bu kullanıcı için zaten açık bir C1 görüşmesi var.',
          error: { code: 'C1_SESSION_EXISTS' },
        });
      }

      const { rows } = await fastify.pg.query(
        `INSERT INTO nolbir_flutter.identity_verification_sessions
            (target_user_id, conducted_by_user_id, branch_id,
             verification_method, target_verification_tier,
             scheduled_at, session_status, worker_notes)
         VALUES ($1, $2, $3, $4, $5, $6, 0, $7)
         RETURNING id, target_user_id, conducted_by_user_id,
                   branch_id, verification_method, target_verification_tier,
                   scheduled_at, session_status, created_at`,
        [
          target_user_id, workerUserId, branch_id || null,
          verification_method, target_verification_tier,
          scheduled_at || null, worker_notes || null,
        ]
      );
      // Session açıldı → approval'ın request_data'sına session_id ekle
      await fastify.pg.query(
        `UPDATE nolbir_flutter.approvals
            SET request_data = jsonb_set(
                  COALESCE(request_data, '{}'::jsonb),
                  '{session_id}',
                  to_jsonb($2::text)
                ),
                updated_at = CURRENT_TIMESTAMP
          WHERE id = $1 AND approval_type = 13 AND approval_status = 0`,
        [ap[0].id, rows[0].id]
      );
      return reply.code(201).send({
        success: true, statusCode: 201,
        data: { session: rows[0], approval_id: ap[0].id },
        message: 'C1 görüşmesi planlandı.',
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 /verification/sessions');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'SESSION_CREATE_FAILED' },
      });
    }
  });

  // POST /system/verification/sessions/:sessionId/complete
  fastify.post('/verification/sessions/:sessionId/complete', {
    preHandler: [svc.authenticate],
    schema: {
      body: {
        type: 'object',
        properties: {
          conducted_at: { type: 'string' },
          recording_media_id: { type: 'string', format: 'uuid' },
          worker_notes: { type: 'string' },
        },
      },
    },
  }, async (req, reply) => {
    const workerUserId = req.userId;
    const sessionId = req.params.sessionId;

    try {
      const ctx = await getPlatformVerifierContext(fastify, workerUserId);
      if (!ctx.ok) {
        return reply.code(403).send({
          success: false, statusCode: 403, data: null,
          message: 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.',
          error: { code: ctx.code },
        });
      }

      const client = await fastify.pg.connect();
      try {
        await client.query('BEGIN');

        const { rows: sessRows } = await client.query(
          `SELECT * FROM nolbir_flutter.identity_verification_sessions
            WHERE id = $1 FOR UPDATE`,
          [sessionId]
        );
        const sess = sessRows[0];
        if (!sess) {
          await client.query('ROLLBACK');
          return reply.code(404).send({
            success: false, statusCode: 404, data: null,
            message: 'C1 session bulunamadı.',
            error: { code: 'SESSION_NOT_FOUND' },
          });
        }
        if (Number(sess.conducted_by_user_id) !== Number(workerUserId)) {
          await client.query('ROLLBACK');
          return reply.code(403).send({
            success: false, statusCode: 403, data: null,
            message: 'Bu görüşmeyi yalnızca atanan worker tamamlayabilir.',
            error: { code: 'NOT_SESSION_OWNER' },
          });
        }
        if (Number(sess.session_status) !== 0) {
          await client.query('ROLLBACK');
          return reply.code(409).send({
            success: false, statusCode: 409, data: null,
            message: `Görüşme zaten sonuçlanmış (status: ${sess.session_status}).`,
            error: { code: 'SESSION_ALREADY_COMPLETED' },
          });
        }

        const requireRecording = process.env.C1_RECORDING_REQUIRED === 'true';
        const recordingMediaId = req.body.recording_media_id || null;
        if (requireRecording && !recordingMediaId && !sess.recording_media_id) {
          await client.query('ROLLBACK');
          return reply.code(400).send({
            success: false, statusCode: 400, data: null,
            message: 'C1 görüşmesi için recording_media_id zorunlu.',
            error: { code: 'RECORDING_REQUIRED' },
          });
        }

        const conductedAt = req.body.conducted_at || new Date().toISOString();

        await client.query(
          `UPDATE nolbir_flutter.identity_verification_sessions
              SET conducted_at = $1,
                  recording_media_id = COALESCE($2, recording_media_id),
                  session_status = 1,
                  worker_notes = COALESCE($3, worker_notes),
                  updated_at = CURRENT_TIMESTAMP
            WHERE id = $4`,
          [conductedAt, recordingMediaId, req.body.worker_notes || null, sessionId]
        );

        // Görüşme tamamlandı → approval'ın request_data'sına completed_at ekle
        await client.query(
          `UPDATE nolbir_flutter.approvals
              SET request_data = jsonb_set(
                    COALESCE(request_data, '{}'::jsonb),
                    '{session_completed_at}',
                    to_jsonb($2::text)
                  ),
                  updated_at = CURRENT_TIMESTAMP
            WHERE approval_type = 13 AND approval_status = 0
              AND (request_data ->> 'target_user_id')::int = $1`,
          [sess.target_user_id, conductedAt]
        );

        await client.query('COMMIT');
        return reply.send({
          success: true, statusCode: 200,
          data: {
            session_id: sessionId,
            session_status: 1,
            conducted_at: conductedAt,
            recording_media_id: recordingMediaId || sess.recording_media_id,
          },
          message: 'C1 görüşmesi tamamlandı.',
        });
      } catch (err) {
        await client.query('ROLLBACK').catch(() => { });
        throw err;
      } finally {
        client.release();
      }
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 /verification/sessions/:id/complete');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'SESSION_COMPLETE_FAILED' },
      });
    }
  });

  // GET /system/verification/sessions
  fastify.get('/verification/sessions', {
    preHandler: [svc.authenticate],
    schema: {
      querystring: {
        type: 'object',
        properties: {
          status: { type: 'integer' },
          target_user_id: { type: 'integer' },
          limit: { type: 'integer', default: 100 },
        },
      },
    },
  }, async (req, reply) => {
    try {
      const ctx = await getPlatformVerifierContext(fastify, req.userId);
      if (!ctx.ok) {
        return reply.code(403).send({
          success: false, statusCode: 403, data: null,
          message: 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.',
          error: { code: ctx.code },
        });
      }

      const conds = [];
      const vals = [];
      let i = 1;
      if (req.query.status !== undefined) { conds.push(`s.session_status = $${i++}`); vals.push(req.query.status); }
      if (req.query.target_user_id !== undefined) { conds.push(`s.target_user_id = $${i++}`); vals.push(req.query.target_user_id); }
      const where = conds.length ? `WHERE ${conds.join(' AND ')}` : '';
      const limit = Math.min(500, Math.max(1, Number(req.query.limit) || 100));

      const { rows } = await fastify.pg.query(
        `SELECT s.id, s.target_user_id, s.conducted_by_user_id, s.branch_id,
                s.verification_method, s.target_verification_tier,
                s.scheduled_at, s.conducted_at, s.recording_media_id,
                s.session_status, s.worker_notes,
                s.created_at, s.updated_at,
                u.email AS target_email, u.full_name AS target_full_name,
                w.email AS worker_email, w.full_name AS worker_full_name
           FROM nolbir_flutter.identity_verification_sessions s
           LEFT JOIN nolbir_flutter.users u ON u.id = s.target_user_id
           LEFT JOIN nolbir_flutter.users w ON w.id = s.conducted_by_user_id
           ${where}
           ORDER BY s.created_at DESC
           LIMIT ${limit}`,
        vals
      );

      return reply.send({
        success: true, statusCode: 200,
        data: { items: rows, count: rows.length },
        error: null,
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 /verification/sessions');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'SESSIONS_FAILED' },
      });
    }
  });

  // ============================================================
  // EVRAK GÖRÜNTÜLEME (presigned URL)
  // ============================================================
  fastify.get('/verification/document/:documentId/url', {
    preHandler: [svc.authenticate],
  }, async (req, reply) => {
    try {
      const ctx = await getPlatformVerifierContext(fastify, req.userId);
      if (!ctx.ok) {
        return reply.code(ctx.code === 'FORBIDDEN' ? 403 : 409).send({
          success: false, statusCode: 403, data: null,
          message: 'Bu işlem için VERIFICATION_LEVEL_GRANT yetkisi gerekli.',
          error: { code: ctx.code },
        });
      }

      const documentId = req.params.documentId;
      if (!documentId) {
        return reply.code(400).send({
          success: false, statusCode: 400, data: null,
          message: 'documentId zorunlu.',
          error: { code: 'DOCUMENT_ID_REQUIRED' },
        });
      }

      const { rows: docs } = await fastify.pg.query(
        `SELECT id, user_id, document_type, document_number, media_asset_id,
                verification_status, valid_from, valid_until
           FROM nolbir_flutter.user_country_documents
          WHERE id = $1`,
        [documentId]
      );
      const doc = docs[0];
      if (!doc) {
        return reply.code(404).send({
          success: false, statusCode: 404, data: null,
          message: 'Belge bulunamadı.',
          error: { code: 'DOCUMENT_NOT_FOUND' },
        });
      }
      if (!doc.media_asset_id) {
        return reply.code(404).send({
          success: false, statusCode: 404, data: null,
          message: 'Belge dosyası yok.',
          error: { code: 'DOCUMENT_FILE_MISSING' },
        });
      }

      const { rows: assets } = await fastify.pg.query(
        `SELECT ma.id, ma.owner_user_id, ma.minio_bucket, ma.minio_object_key,
                ma.mime_type, ma.file_size_bytes,
                sr.bucket_name, sr.object_key, sr.content_type
           FROM nolbir_flutter.media_assets ma
           LEFT JOIN nolbir_flutter.media_asset_storage_refs sr ON sr.media_asset_id = ma.id
          WHERE ma.id = $1`,
        [doc.media_asset_id]
      );
      const asset = assets[0];
      if (!asset) {
        return reply.code(404).send({
          success: false, statusCode: 404, data: null,
          message: 'Evrak kaydı bulunamadı.',
          error: { code: 'ASSET_NOT_FOUND' },
        });
      }

      const bucket = asset.bucket_name || 'media-private';
      const key = asset.object_key || asset.minio_object_key;

      const url = await fastify.files.object.presignedGet(bucket, key, { expirySeconds: 3600 });

      return reply.send({
        success: true, statusCode: 200,
        data: {
          document_id: doc.id,
          user_id: doc.user_id,
          document_type: Number(doc.document_type),
          document_number: doc.document_number,
          valid_from: doc.valid_from,
          valid_until: doc.valid_until,
          verification_status: Number(doc.verification_status),
          content_type: asset.content_type || 'application/pdf',
          size_bytes: Number(asset.file_size_bytes),
          url,
          expires_in: 3600,
        },
        error: null,
      });
    } catch (err) {
      fastify.log.error({ err: err.message, code: err.code }, '🔴 /verification/document/:id/url');
      return reply.code(err.statusCode || 500).send({
        success: false, statusCode: err.statusCode || 500, data: null,
        message: err.message,
        error: err.code ? { code: err.code } : { code: 'DOCUMENT_URL_FAILED' },
      });
    }
  });

  fastify.get('/licensed-banks', async (req, reply) => {
    try {
      const countryCode = req.query.country_code != null ? Number(req.query.country_code) : null;
      const conds = ['is_active = true'];
      const params = [];
      if (countryCode != null) {
        conds.push(`country_code = $${params.length + 1}`);
        params.push(countryCode);
      }
      const { rows } = await fastify.pg.query(
        `SELECT id, country_code, bank_name, bank_license_number,
                    bank_license_type, swift_code
               FROM nolbir_flutter.licensed_banks
              WHERE ${conds.join(' AND ')}
              ORDER BY country_code, bank_name`,
        params
      );
      return reply.send({
        success: true, statusCode: 200, data: {
          items: rows.map(r => ({
            id: Number(r.id),
            country_code: Number(r.country_code),
            bank_name: r.bank_name,
            bank_license_number: r.bank_license_number,
            bank_license_type: Number(r.bank_license_type),
            swift_code: r.swift_code,
          })),
          count: rows.length,
        },
      });
    } catch (err) {
      return reply.code(500).send({
        success: false, statusCode: 500, message: err.message
      });
    }
  });
}

module.exports = systemRoutes;