module.exports = function startMediaCleanup(fastify) {
    setInterval(async () => {
        try {
            // 1) TTL dolu → soft delete
            const { rows } = await fastify.pg.query(
                `SELECT nolbir_flutter.fn_expire_media_assets(1000) AS n`
            );
            // 2) Purge zamanı gelenleri MinIO'dan + DB'den sil
            const { rows: purge } = await fastify.pg.query(
                `SELECT * FROM nolbir_flutter.fn_purge_media_assets(500)`
            );
            for (const p of purge) {
                // MinIO sil
                try {
                    const bucketCode = Number(p.o_bucket_code);
                    const bucketMap = { 0: 'media-quarantine', 1: 'media-private', 2: 'media-public', 3: 'media-hls', 4: 'media-thumbnails' };
                    await fastify.minio.removeObject(bucketMap[bucketCode], p.o_object_key).catch(() => { });
                    if (p.o_thumbnail_key) {
                        await fastify.minio.removeObject('media-thumbnails', p.o_thumbnail_key).catch(() => { });
                    }
                } catch (_) { /* yoksay */ }
            }
            // 3) Story expire
            await fastify.pg.query(`SELECT nolbir_flutter.fn_expire_social_stories(500)`);
        } catch (e) {
            fastify.log.error({ err: e.message }, 'media cleanup hata');
        }
    }, 15 * 60 * 1000);   // 15 dk
};