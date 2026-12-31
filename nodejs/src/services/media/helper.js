// src/services/media/helpers.js
//
// Media servislerinin ortak sabitleri ve yardımcıları.
// Tüm media servisleri bu dosyayı import eder.

// Kategori kodları (enum_maps.media_category)
const CAT = {
    IDENTITY_DOCUMENT: 0,
    LISTING_MEDIA: 10,
    SOCIAL_REEL: 20,
    SOCIAL_PHOTO_POST: 21,
    SOCIAL_STORY: 22,
    PROFILE_PHOTO: 23,
    DIRECT_MESSAGE: 24,
    SECOND_HAND_LISTING_MEDIA: 25,
    DATING_GALLERY: 26,
    CHANNEL_VIDEO: 27,
};

// Amaç kodları (enum_maps.media_purpose)
const PURPOSE = {
    POST_MEDIA: 0,
    STORY_MEDIA: 1,
    DM_ATTACHMENT: 2,
    PROFILE_AVATAR: 3,
    LISTING_COVER: 4,
    LISTING_GALLERY: 5,
    LISTING_VIDEO: 6,
    LISTING_DOCUMENT: 7,
    DATING_GALLERY_PHOTO: 8,
    CHANNEL_VIDEO_CONTENT: 9,
};

// Kategori başına izin verilen mime türleri (enum_maps.mime_type)
const ALLOWED_MIME = {
    [CAT.SOCIAL_REEL]: new Set([3, 7]),
    [CAT.SOCIAL_PHOTO_POST]: new Set([0, 1, 2, 5]),
    [CAT.SOCIAL_STORY]: new Set([0, 1, 2, 3, 5, 7]),
    [CAT.PROFILE_PHOTO]: new Set([0, 1, 2]),
    [CAT.DIRECT_MESSAGE]: new Set([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
    [CAT.SECOND_HAND_LISTING_MEDIA]: new Set([0, 1, 2, 3, 4, 5, 7]),
};

const LIMITS = {
    reelMaxBytes: 500 * 1024 * 1024,
    reelMaxDurationSeconds: 180,
    photoMaxBytes: 15 * 1024 * 1024,
    storyMaxBytes: 100 * 1024 * 1024,
    storyMaxDurationSeconds: 60,
    profilePhotoMaxBytes: 5 * 1024 * 1024,
    dmMaxBytes: 100 * 1024 * 1024,
    listingImageMaxBytes: 15 * 1024 * 1024,
    listingVideoMaxBytes: 200 * 1024 * 1024,
    listingMaxImages: 10,
    listingMaxVideos: 1,
    postMaxGallery: 10,
    galleryMaxPhotos: 10,
    galleryPhotoMaxBytes: 10 * 1024 * 1024,
    channelVideoMaxBytes: 2 * 1024 * 1024 * 1024,
    channelMaxVideos: 1000,
    channelMaxPlaylists: 100,
};

const MAX_FEED_LIMIT = 50;
const DEFAULT_FEED_LIMIT = 20;

/// Kullanıcı aktif mi? Değilse 404/403 fırlatır.
async function assertUserActive(pg, userId) {
    const { rows } = await pg.query(
        `SELECT id, is_active FROM nolbir_flutter.users WHERE id = $1`, [userId]
    );
    if (!rows[0]) throw Object.assign(new Error('Kullanıcı bulunamadı.'), { statusCode: 404 });
    if (!rows[0].is_active) throw Object.assign(new Error('Hesap aktif değil.'), { statusCode: 403 });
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

/// Public ve transcode'u bitmiş video için HLS adresi, değilse null.
/// Public ve transcode'u bitmiş video için göreli HLS yolu, değilse null.
function hlsUrlFor(r) {
    if (Number(r.minio_bucket) !== 2 || Number(r.media_status) !== 1
        || Number(r.transcoding_status) !== 2) return null;
    return `/api/v1/media/${r.id}/hls/index.m3u8`;
}

/// Medya asset'lerinin bucket/minio bilgisini Postgres'ten toplu oku.
/// `files` fastify.files, `pg` fastify.pg.
async function fetchAssetUrls(pg, files, assetIds, { requesterUserId, allowPrivate }) {
    if (!assetIds || assetIds.length === 0) return {};

    const { rows } = await pg.query(
        `SELECT id, owner_user_id, category, minio_bucket, minio_object_key,
                scan_result, media_status, transcoding_status, thumbnail_object_key
         FROM nolbir_flutter.media_assets
         WHERE id = ANY($1::uuid[]) AND media_status IN (0, 1)`,
        [assetIds]
    );
    const result = {};
    for (const r of rows) {
        const bucket = Number(r.minio_bucket);
        const owner = Number(r.owner_user_id);
        const isPrivate = bucket === 1;
        const isPublic = bucket === 2;
        const isQuarantine = bucket === 0;

        if (isQuarantine) continue;

        let url = null;
        try {
            if (isPublic) {
                url = await files.asset.getUrl(r.id, { requesterUserId });
                url = url.url;
            } else if (isPrivate && allowPrivate && (owner === requesterUserId || allowPrivate.allowOwnerId === owner)) {
                url = await files.asset.getUrl(r.id, { requesterUserId, canRead: () => true });
                url = url.url;
            }
        } catch (e) {
            // fastify.log.warn — çağıran loglar
        }

        const hlsUrl = hlsUrlFor(r);

        result[r.id] = {
            asset_id: r.id,
            url: hlsUrl ?? (isPublic && Number(r.media_status) === 1 && [0, 1, 2, 5].includes(Number(r.mime_type))
                ? `/api/v1/media/${r.id}/file` : url),
            is_hls: !!hlsUrl,
            bucket,
            ready: Number(r.scan_result) === 1 && Number(r.media_status) === 1,
            transcoding_status: Number(r.transcoding_status),
            thumbnail_available: !!r.thumbnail_object_key,
            thumbnail_url: (() => {
                if (!r.thumbnail_object_key) return null;
                if (isPublic && Number(r.media_status) === 1) return `/api/v1/media/${r.id}/thumb`;
                try { return files.object.publicUrl('media-thumbnails', r.thumbnail_object_key); }
                catch { return null; }
            })(),
        };
    }
    return result;
}

module.exports = {
    CAT, PURPOSE, ALLOWED_MIME, LIMITS,
    MAX_FEED_LIMIT, DEFAULT_FEED_LIMIT,
    assertUserActive, encodeCursor, decodeCursor,
    fetchAssetUrls, hlsUrlFor
};