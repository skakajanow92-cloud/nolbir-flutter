// src/services/institution/helpers.js

/// Kullanıcı aktif mi? Değilse 404/403 fırlatır.
async function assertUserActive(pg, userId) {
    const { rows } = await pg.query(
        `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
    );
    if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
    if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
}

/// 8 ondalık basamağa yuvarla.
function round8(n) {
    return Math.round(Number(n) * 1e8) / 1e8;
}

/// Cursor encode/decode — sayfalama için.
function encodeCursor(createdAt, id) {
    const iso = (createdAt instanceof Date) ? createdAt.toISOString() : String(createdAt);
    return Buffer.from(`${iso}|${id}`, 'utf8').toString('base64url');
}

function decodeCursor(cursor) {
    if (!cursor) return null;
    try {
        const decoded = Buffer.from(cursor, 'base64url').toString('utf8');
        const [iso, id] = decoded.split('|');
        return { createdAt: new Date(iso), id };
    } catch {
        return null;
    }
}

module.exports = { assertUserActive, round8, encodeCursor, decodeCursor };