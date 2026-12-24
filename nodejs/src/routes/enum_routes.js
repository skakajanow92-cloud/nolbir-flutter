// src/routes/enum_routes.js
//
// Enum haritalarını frontend'e açan endpoint'ler.
//   POST /api/v1/enums  — seçili enum'ların { kod: LABEL } haritalarını döner
//   GET  /api/v1/enums  — mevcut enum isimlerini listeler (keşif)
//
// Auth: public (register öncesi currency listesi gerekebilir). Hassas veri
// yok; rate-limit global olarak server.js'te zaten açık.
//
// Cevap formatı: sendResponse ile standart zarf
//   { success, statusCode, message, data: { enums: {...} }, error }

const { sendResponse } = require('../utils/response_handler');
const { ENUM_LABELS } = require('../enums/definitions');
const { COLUMN_ENUM_MAP } = require('../enums/columnMap');

async function enumRoutes(fastify) {
    // ------------------------------------------------------------
    // POST /api/v1/enums
    // body: { enums: ["currency_code", "wallet_type"], columns?: ["wallets.currency"] }
    // data: { enums: { currency_code: { "3": "TRY", ... }, ... },
    //         columns?: { "wallets.currency": "currency_code" } }
    // ------------------------------------------------------------
    fastify.post('/api/v1/enums', {
        schema: {
            body: {
                type: 'object',
                required: ['enums'],
                additionalProperties: false,
                properties: {
                    enums: {
                        type: 'array',
                        items: { type: 'string', minLength: 1, maxLength: 100 },
                        minItems: 1,
                        maxItems: 50,
                    },
                    columns: {
                        type: 'array',
                        items: { type: 'string', minLength: 1, maxLength: 150 },
                        maxItems: 50,
                    },
                },
            },
        },
    }, async (req, reply) => {
        const requested = req.body.enums || [];
        const out = {};
        const unknown = [];

        for (const name of requested) {
            if (!ENUM_LABELS[name]) {
                unknown.push(name);
                continue;
            }
            // ENUM_LABELS: { "<kod>": "<LABEL>" } — JSON'a doğrudan uygun.
            // Sığ kopya al ki dışarıdan mutate edilemesin.
            out[name] = { ...ENUM_LABELS[name] };
        }

        if (unknown.length > 0) {
            return sendResponse(reply, {
                statusCode: 400,
                message: `Tanımsız enum: ${unknown.join(', ')}`,
                error: { code: 'UNKNOWN_ENUM', details: { unknown } },
            });
        }

        let columnsOut;
        if (Array.isArray(req.body.columns) && req.body.columns.length > 0) {
            columnsOut = {};
            for (const col of req.body.columns) {
                if (COLUMN_ENUM_MAP[col]) columnsOut[col] = COLUMN_ENUM_MAP[col];
            }
        }

        return sendResponse(reply, {
            statusCode: 200,
            message: 'OK',
            data: {
                enums: out,
                ...(columnsOut ? { columns: columnsOut } : {}),
            },
        });
    });

    // ------------------------------------------------------------
    // GET /api/v1/enums — mevcut enum isimleri (keşif için)
    // data: { available: ["currency_code", "wallet_type", ...] }
    // ------------------------------------------------------------
    fastify.get('/api/v1/enums', async (req, reply) => {
        const available = Object.keys(ENUM_LABELS).sort();
        return sendResponse(reply, {
            statusCode: 200,
            message: 'OK',
            data: { available },
        });
    });
}

module.exports = enumRoutes;