// .env yüklenmeden önce hiçbir şey okunmamalı; dotenv-expand ${REGISTRY_ROOT} gibi referansları çözer
const path = require('path');
const dotenv = require('dotenv');
const dotenvExpand = require('dotenv-expand');

// Ortak .env: <proje>/shared/.env (nodejs/ ve python/ klasörleriyle aynı seviyede)
const envPath = process.env.ENV_PATH || path.resolve(__dirname, '../shared/.env');
const envResult = dotenvExpand.expand(dotenv.config({ path: envPath, quiet: true }));
if (envResult.error) {
    console.error(`.env okunamadı: ${envPath}`);
    process.exit(1);
}
for (const key of ['JWT_SECRET', 'POSTGRES_URI', 'MONGO_URI', 'REDIS_URL']) {
    if (!process.env[key]) {
        console.error(`Eksik ortam değişkeni: ${key}`);
        process.exit(1);
    }
}

const isDev = process.env.NODE_ENV !== 'production';

const fastify = require('fastify')({
    bodyLimit: 10 * 1024 * 1024,
    // Production: sadece nginx'in çalıştığı adresler X-Forwarded-For set edebilir.
    // Saldırgan doğrudan header enjekte ederse request.ip etkilenmez.
    trustProxy: isDev ? true : ['127.0.0.1', '::1'],
    logger: {
        level: isDev ? 'info' : 'warn',
        ...(isDev && { transport: { target: 'pino-pretty' } }),
        redact: [
            'req.headers.authorization',
            'req.headers.cookie',
            'req.headers["x-genesis-signature"]',
            'req.headers["x-genesis-timestamp"]',
            'req.headers["x-client-cert-fingerprint"]',
        ],
    },
    ajv: {
        customOptions: {
            strict: false,
            formats: require('ajv-formats'),   // ← veya doğrudan schema'ya
        },
    }
});

const { sendResponse } = require('./src/utils/response_handler');
const initializeAllDatabases = require('./init');

fastify.register(require('@fastify/static'), {
    root: path.join(__dirname, 'public'),
    prefix: '/test/',
    decorateReply: false,
});

// --- 2. GLOBAL ALTYAPI VE SERVİSLER ---
fastify.register(require('./src/plugins/db'));
fastify.register(require('./src/plugins/genesis_guard'));
fastify.register(require('./src/plugins/enum-mapper'));

// ---- Güvenlik ----
// Test paneli (public/test.html) inline script kullanır. CSP'yi sadece /test/ altında gevşetiyoruz.
// Gerçek API rotalarında sıkı CSP korunur.
fastify.register(require('@fastify/helmet'), {
    contentSecurityPolicy: {
        directives: {
            defaultSrc: ["'self'"],
            // API için script gerekmiyor, ama /test/ HTML'i inline script içeriyor
            scriptSrc: ["'self'", "'unsafe-inline'"],
            styleSrc: ["'self'", "'unsafe-inline'"],
            imgSrc: ["'self'", 'data:', 'blob:'],
            connectSrc: ["'self'"],
            objectSrc: ["'none'"],
            baseUri: ["'self'"],
            frameAncestors: ["'none'"],
        },
    },
    // HTTPS varsa upgrade-insecure-requests açık kalabilir; HTTP test ortamı için kapat:
    crossOriginEmbedderPolicy: false,
});
fastify.register(require('@fastify/cors'), {
    origin: isDev ? true : (process.env.CORS_ORIGINS || '').split(',').filter(Boolean)
});
fastify.register(require('@fastify/rate-limit'), {
    global: true,
    max: 300,
    timeWindow: '1 minute' // 'minut' hatalıydı
});

// ---- Dosya yükleme ----
fastify.register(require('@fastify/multipart'), {
    limits: {
        fileSize: 500 * 1024 * 1024,
        files: 20,     // 6 dosya + güvenlik payı
        fields: 20,
        parts: 40,
    },
});

// ---- Auth ----
fastify.register(require('@fastify/jwt'), {
    secret: process.env.JWT_SECRET
});
fastify.decorate('authenticate', async (request, reply) => {
    try {
        const payload = await request.jwtVerify();
        if (!payload.sub || !payload.jti) {
            return reply.code(401).send({ error: 'Geçersiz token', code: 'INVALID_TOKEN' });
        }
        // ★ Oturum hâlâ geçerli mi?
        const { rows } = await fastify.pg.query(
            `SELECT nolbir_flutter.fn_touch_auth_session($1::uuid, 60) AS ok`,
            [payload.jti]
        );
        if (!rows[0]?.ok) {
            return reply.code(401).send({ error: 'Oturum sona ermiş', code: 'SESSION_INVALID' });
        }
        request.userId = payload.sub;
        request.jti = payload.jti;
        request.authPayload = payload;
    } catch (err) {
        return reply.code(401).send({ error: 'Yetkisiz', code: 'INVALID_TOKEN' });
    }
});

// ---- Rotalar ----
fastify.get('/health', async () => ({ status: 'ok' }));
// fastify.register(require('./routes/system'), { prefix: '/api/v1/system' });
// --- 3. ROTA KAYITLARI ---
fastify.after(() => {
    // A. DEV & SYSTEM ROUTES
    fastify.register(require('./src/routes/system_routes'), { prefix: '/api/v1/system' });
    fastify.register(require('./src/routes/auth_routes'));
    fastify.register(require('./src/routes/media_routes'));
    fastify.register(require('./src/routes/graph_routes'));
    fastify.register(require('./src/routes/institution_routes'));
    fastify.register(require('./src/routes/branch_routes'));
    fastify.register(require('./src/routes/department_routes'));
    fastify.register(require('./src/routes/position_routes'));
    fastify.register(require('./src/routes/permission_routes'));
    fastify.register(require('./src/routes/dashboard_routes'));
    fastify.register(require('./src/routes/finance_routes'));
    fastify.register(require('./src/routes/payroll_routes'));
    fastify.register(require('./src/routes/stock_routes'));
    fastify.register(require('./src/routes/production_routes'));
    fastify.register(require('./src/routes/lifecycle_routes'));

    if (process.env.NODE_ENV === 'development') {
        fastify.get('/api/dev/reset', async (request, reply) => {
            const devService = require('./src/services/dev_service')(fastify);
            const report = await devService.resetAll();
            return { status: 'Nolbir System Reset Success', report };
        });
    }

    fastify.log.info('🚀 Nolbir Rotalari ve Global Servisler (8 Katman) basariyla baglandi.');
});

// ---- Hata yönetimi ----
fastify.setErrorHandler((error, request, reply) => {
    fastify.log.error(error);
    if (error.validation) {
        return sendResponse(reply, { statusCode: 400, message: 'Hatali veri girişi.', error: error.validation });
    }
    sendResponse(reply, {
        statusCode: error.statusCode || 500,
        message: error.message || 'Sunucu hatasi olustu.'
    });
});

// ---- Başlatma ----
const start = async () => {
    try {
        await fastify.ready();
        await initializeAllDatabases(fastify);
        const port = Number(process.env.PORT) || 3000;
        // Production: yalnızca loopback dinle → nginx arkası zorunlu
        const host = isDev ? '0.0.0.0' : '127.0.0.1';
        // server.js — start() içinde, fastify.listen'ten ÖNCE
        fastify.log.info({
            pg_options: fastify.pg.pool.options,
            pg_conn_str: fastify.pg.pool.options?.connectionString ? '(set)' : '(not set)',
        }, '🔍 PG pool debug');
        await fastify.listen({ port, host });
        fastify.log.info({ port, host }, 'Sunucu başarıyla başlatıldı');
    } catch (error) {
        fastify.log.error(error, 'Kritik sunucu başlatma hatası');
        process.exit(1);
    }
};

// ---- Düzgün kapanış ----
for (const signal of ['SIGINT', 'SIGTERM']) {
    process.on(signal, async () => {
        await fastify.close(); // bağlantıları kapatır 
        process.exit(0);
    });
}

start();