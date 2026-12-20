// src/utils/multipart.js
async function parseMultipart(req) {
    const files = {}; const fields = {};
    if (!req.isMultipart || !req.isMultipart()) {
        throw Object.assign(new Error('multipart/form-data gerekli.'), { statusCode: 415 });
    }
    for await (const part of req.parts()) {
        if (part.type === 'file') {
            const buffer = await part.toBuffer();
            const f = { buffer, mimetype: part.mimetype, fileName: part.filename, size: buffer.length };
            if (!files[part.fieldname]) files[part.fieldname] = [];
            files[part.fieldname].push(f);
        } else {
            fields[part.fieldname] = String(part.value);
        }
    }
    return { files, fields };
}
module.exports = { parseMultipart };