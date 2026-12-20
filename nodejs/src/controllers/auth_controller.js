const bcrypt = require('bcrypt');
const { sendResponse } = require('../utils/response_handler');
const { default: fastify } = require('fastify');

// Timing Attack (Zamanlama Saldırısı) için geçerli bcrypt salt/hash formatı (10 round)
const DUMMY_HASH = '$2b$10$e83pY6X0Zc0fT8h.P9K2u.R5L7bY0zW3qV2m1N8x5Y6Z7A8B9C0D1';

const register = async (fastify, request, reply) => {
    let { fullName, username, email, phoneNo, password, digitalePin, gender,
        birthDate, nationalityCountryCode, } = request.body;

    if (!email) {
        return sendResponse(reply, { statusCode: 400, success: false, message: 'E-posta adresi gereklidir.' });
    }
    email = email.toLowerCase().trim();

    phoneNo = phoneNo || null;
    username = username || null;

    if (!password || password.length < 10) {
        return sendResponse(reply, {
            statusCode: 400,
            success: false,
            message: 'Şifre en az 10 karakter uzunluğunda olmalıdır.'
        });
    }

    if (!digitalePin || !/^\d{6,8}$/.test(digitalePin.toString())) {
        return sendResponse(reply, {
            statusCode: 400,
            success: false,
            message: 'PIN kodu 6 ile 8 hane arasında sadece rakamlardan oluşmalıdır.'
        });
    }

    const lengthChecks = [
        [username, 20, 'Kullanıcı adı'],
        [phoneNo, 20, 'Telefon numarası'],
    ];
    for (const [value, maxLen, label] of lengthChecks) {
        if (value && value.toString().length > maxLen) {
            return sendResponse(reply, {
                statusCode: 400,
                success: false,
                message: `${label} en fazla ${maxLen} karakter olabilir.`
            });
        }
    }

    if (birthDate) {
        const age = Math.floor((new Date() - new Date(birthDate)) / (365.25 * 24 * 60 * 60 * 1000));
        if (age < 18) return sendResponse(reply, { statusCode: 400, success: false, message: 'Platform sadece 18 yaş ve üzeri kullanıcılara açıktır.' });
    }

    let client;
    try {
        client = await fastify.pg.connect();
        await client.query('BEGIN');

        const existingUserRes = await client.query(
            'SELECT * FROM users WHERE email = $1 OR phone_no = $2',
            [email, phoneNo]
        );

        const existingUser = existingUserRes.rows[0];

        if (existingUser) {
            const isPasswordValid = existingUser.password_hash
                ? await bcrypt.compare(password, existingUser.password_hash)
                : false;

            const isPinValid = existingUser.digital_pin
                ? await bcrypt.compare(digitalePin.toString(), existingUser.digital_pin)
                : false;

            if (!isPasswordValid || !isPinValid) {
                await client.query('ROLLBACK');

                return sendResponse(reply, {
                    statusCode: 401,
                    success: false,
                    message: 'Giriş/Kayıt bilgileri doğrulanamadı. Lütfen bilgilerinizi kontrol edin.'
                });
            }
        }

    } catch (err) {
        if (client) await client.query('ROLLBACK');
        fastify.log.error(`Register hatası: ${err.message}`);
        return sendResponse(reply, { statusCode: 500, success: false, message: 'Kayıt sırasında sunucu hatası oluştu.' });
    } finally {
        if (client) client.release();
    }
}

const login = async (fastify, request, reply) => {

}

const getProfile = async (fastify, request, reply) => {

}

const verifyAccount = async (fastify, request, reply) => {

}

module.exports = {
    register,
    login,
    getProfile,
    verifyAccount
}