// src/plugins/genesis_guard.js
//
// Genesis Guard — production'da 4 katmanlı savunma:
//   1. IP allowlist        (X-Forwarded-For'a GÜVENME, request.ip kullan)
//   2. HMAC imza           (timestamp + RAW BODY üzerinden, 60 sn tazelik)
//   3. mTLS fingerprint    (nginx $ssl_client_fingerprint header'ından)
//   4. Tek seferlik nonce  (opsiyonel — Redis ile replay penceresi daraltılır)
//
// Development: tüm kontroller bypass. Production: fail-fast (eksik env → sunucu açılmaz).
//
// Server.js tarafında:
//   - production: host = 127.0.0.1 (nginx arkasına saklan)
//   - production: trustProxy = ['127.0.0.1','::1'] (X-Forwarded-For sadece nginx'ten)
//
// İstemci (genesis çağırıcı script) üretmesi gereken header'lar:
//   X-Genesis-Signature  = HMAC-SHA256(masterKey, timestamp + "\n" + rawBody) → hex
//   X-Genesis-Timestamp  = Date.now() (ms)
//   X-Client-Cert-Fingerprint = nginx mTLS parmak izi (nginx set eder)

const fp = require('fastify-plugin');
const crypto = require('crypto');

const HEX64 = /^[0-9a-f]{64}$/i;

async function genesisGuard(fastify, _opts) {
    const isProduction = process.env.NODE_ENV === 'production';

    const allowedIps = (process.env.GENESIS_ALLOWED_IPS || '')
        .split(',').map((s) => s.trim()).filter(Boolean);

    const masterKey = process.env.GENESIS_MASTER_KEY;

    const allowedCertFingerprints = (process.env.GENESIS_ALLOWED_CERT_FINGERPRINTS || '')
        .split(',').map((s) => s.trim().toLowerCase()).filter(Boolean);

    const replayWindowMs = Number(process.env.GENESIS_REPLAY_WINDOW_MS || 60_000);

    // ------------------------------------------------------------
    // Production fail-fast: eksik config'le sunucu açılmaz
    // ------------------------------------------------------------
    if (isProduction) {
        const missing = [];
        if (!masterKey || masterKey.length < 32) missing.push('GENESIS_MASTER_KEY (min 32 char)');
        if (allowedIps.length === 0) missing.push('GENESIS_ALLOWED_IPS');
        if (allowedCertFingerprints.length === 0) missing.push('GENESIS_ALLOWED_CERT_FINGERPRINTS');
        if (missing.length > 0) {
            throw new Error(
                `🛑 Production modunda genesis rotası için zorunlu değişkenler eksik: ${missing.join(', ')}. ` +
                `Bu değişkenler olmadan sunucu başlatılamaz.`
            );
        }
    }

    // ------------------------------------------------------------
    // Raw body yakalama — sadece genesis rotaları için.
    // HMAC gövdeyi de imzalamalı ki 60 sn içinde farklı bir gövdeyle replay edilemesin.
    // ------------------------------------------------------------
    fastify.addHook('preParsing', async (request, reply, payload) => {
        if (String(request.headers['content-type'] || '').startsWith('multipart/')) {
            return payload;   // ← stream'e dokunma
        }
        if (!request.url.startsWith('/api/v1/system/genesis/')) return payload;
        // Stream'i tamponla, Fastify'a geri ver
        const chunks = [];
        for await (const chunk of payload) chunks.push(chunk);
        const raw = Buffer.concat(chunks);
        request.rawBody = raw;
        const { Readable } = require('stream');
        return Readable.from(raw);
    });

    // ------------------------------------------------------------
    // Guard decorator
    // ------------------------------------------------------------
    fastify.decorate('genesisGuard', async (request, reply) => {
        // DEV: hiçbir kontrol yok
        if (!isProduction) {
            request.genesisAuditContext = {
                ip: request.ip, certFingerprint: null, mode: 'development',
            };
            return;
        }

        // ------------------------------------------
        // 1. IP allowlist — request.ip (trustProxy yapılandırılmışsa doğru)
        // ------------------------------------------
        const clientIp = request.ip;
        if (!allowedIps.includes(clientIp)) {
            fastify.log.warn({ clientIp }, '🚨 [GENESIS-GUARD] İzinsiz IP');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Bu kaynaktan genesis işlemi başlatılamaz.',
                error: { code: 'IP_NOT_ALLOWED' },
            });
        }

        // ------------------------------------------
        // 2. HMAC imza (timestamp + raw body)
        // ------------------------------------------
        const signature = request.headers['x-genesis-signature'];
        const timestamp = request.headers['x-genesis-timestamp'];

        if (!signature || !timestamp) {
            fastify.log.warn({ clientIp }, '🚨 [GENESIS-GUARD] İmza/timestamp eksik');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Genesis kimlik doğrulaması eksik.',
                error: { code: 'SIGNATURE_MISSING' },
            });
        }

        // Biçim kontrolü — Buffer.from('xyz','hex') sessizce boşaltır, erkenden eleyelim
        if (typeof signature !== 'string' || !HEX64.test(signature)) {
            fastify.log.warn({ clientIp }, '🚨 [GENESIS-GUARD] Biçimsiz imza');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Genesis kimlik doğrulaması başarısız.',
                error: { code: 'SIGNATURE_INVALID' },
            });
        }

        const ts = Number(timestamp);
        if (!Number.isFinite(ts) || Math.abs(Date.now() - ts) > replayWindowMs) {
            fastify.log.warn({ clientIp, ts }, '🚨 [GENESIS-GUARD] Bayat timestamp');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Genesis isteği süresi dolmuş.',
                error: { code: 'TIMESTAMP_STALE' },
            });
        }

        const rawBody = request.rawBody ? request.rawBody.toString('utf8') : '';
        const expectedSig = crypto
            .createHmac('sha256', masterKey)
            .update(String(timestamp) + '\n' + rawBody)
            .digest('hex');

        const sigBuf = Buffer.from(signature, 'hex');
        const expBuf = Buffer.from(expectedSig, 'hex');
        if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
            fastify.log.warn({ clientIp }, '🚨 [GENESIS-GUARD] Geçersiz imza');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Genesis kimlik doğrulaması başarısız.',
                error: { code: 'SIGNATURE_INVALID' },
            });
        }

        // ------------------------------------------
        // 3. mTLS client certificate fingerprint
        // ------------------------------------------
        const certFingerprint = String(
            request.headers['x-client-cert-fingerprint'] || ''
        ).toLowerCase();

        if (!certFingerprint || !allowedCertFingerprints.includes(certFingerprint)) {
            fastify.log.warn({ clientIp, certFingerprint }, '🚨 [GENESIS-GUARD] Tanınmayan sertifika');
            return reply.status(403).send({
                success: false, statusCode: 403, data: null,
                message: 'Bu cihaz genesis işlemi için yetkili değil.',
                error: { code: 'CERT_NOT_ALLOWED' },
            });
        }

        request.genesisAuditContext = { ip: clientIp, certFingerprint, mode: 'production' };
    });

    fastify.log.info(
        { mode: isProduction ? 'production' : 'development' },
        '🛡️  Genesis Guard hazır'
    );
}

module.exports = fp(genesisGuard);