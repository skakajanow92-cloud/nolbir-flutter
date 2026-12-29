// src/utils/response_handler.js
//
// Tek merkezi yanıt formatı:
//   { success, statusCode, message, data, error }
//
// success = (statusCode < 400)
// data    = başarılı yanıtın gövdesi (null olabilir)
// error   = { code, details } (null olabilir)

function normalizeError(err) {
    if (!err) return null;
    if (typeof err === 'string') return { code: 'ERROR', details: { message: err } };
    // Fastify validation hatası
    if (err.validation) return { code: 'VALIDATION', details: err.validation };
    // Bizim PG hata eşleyicimiz
    if (err.code) return { code: err.code, details: err.details || null };
    return { code: 'ERROR', details: { message: err.message || String(err) } };
}

function sendResponse(reply, opts = {}) {
    const statusCode = Number(opts.statusCode) || 200;
    const body = {
        success: statusCode < 400,
        statusCode,
        message: opts.message || '',
        data: opts.data === undefined ? null : opts.data,
        error: normalizeError(opts.error),
    };
    // response_handler.js — sendResponse içinde
    if (opts.error && opts.error.stack) {
        console.error('Stack:', opts.error.stack);
    }
    return reply.code(statusCode).send(body);
}

module.exports = { sendResponse };