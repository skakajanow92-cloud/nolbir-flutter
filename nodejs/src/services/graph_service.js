// src/services/graph_service.js
//
// Neo4j öneri motoru — sadece OKUMA. Yazma Postgres → sync_outbox → Neo4j.
//
// Bu servis genişleyecek: e-ticaret, eğitim, seyahat, kurum ilişkileri.
// Şimdilik kapsam: kullanıcılar arası sosyal graf.
//
// Public/Private kuralları:
//   - User.isPrivate = true → sadece arkadaşları profili görür
//   - Channel.isPublic = false → sadece sahibi
//   - Öneri motoru: gizli hesapları önermez (ama "arkadaşın arkadaşı" önerisi
//     gizli hesabı gizlemez — sadece kim olduğunu göstermez, X kişi önerilir)
const neo4j = require('neo4j-driver');

function graphService(fastify) {
    const graph = () => fastify.graph;

    const MAX_LIMIT = 50;
    const DEFAULT_LIMIT = 20;

    // Neo4j LIMIT için integer bekler. neo4j.int() ile sarmalıyoruz.
    function assertPositiveInt(n, fallback, max) {
        const v = Number(n);
        const safe = (Number.isInteger(v) && v >= 1) ? Math.min(v, max) : fallback;
        return neo4j.int(safe);
    }

    // Kullanıcının kendisi mi?
    function isSelf(requesterUserId, targetUserId) {
        return requesterUserId != null && Number(requesterUserId) === Number(targetUserId);
    }

    // ============================================================
    // 1) ORTAK ARKADAŞ
    // ============================================================
    // İki kullanıcı arasındaki ortak arkadaşlar
    async function mutualFriends({ requesterUserId, targetUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);
        if (requesterUserId === targetUserId) {
            return { friends: [], count: 0 };
        }

        // Public/private: hedef gizliyse ve arkadaş değilsek → boş
        const targetIsPrivate = await _isUserPrivate(targetUserId);
        const areFriends = await _areFriends(requesterUserId, targetUserId);
        if (targetIsPrivate && !areFriends && !isSelf(requesterUserId, targetUserId)) {
            return { friends: [], count: 0, reason: 'target_private' };
        }

        const cypher = `
            MATCH (me:User {userId: $meId})-[:FRIENDS_WITH]-(mutual:User)-[:FRIENDS_WITH]-(target:User {userId: $targetId})
            WHERE NOT (me)-[:FRIENDS_WITH]-(mutual:User {userId: $targetId})
              AND mutual.isActive = true
              AND mutual.isPrivate = false
            RETURN DISTINCT mutual.userId AS userId, mutual.userName AS userName
            ORDER BY userId
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, {
            meId: requesterUserId,
            targetId: targetUserId,
            limit: lim,
        });
        return { friends: rows, count: rows.length };
    }

    // ============================================================
    // 2) ARKADAŞ ÖNERİSİ (Friends of Friends)
    // ============================================================
    // "Arkadaşının arkadaşı" — ortak arkadaş sayısına göre sırala
    async function suggestFriends({ requesterUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);

        // Mevcut arkadaşlar + swipe ettiğim kişiler hariç
        const cypher = `
            MATCH (me:User {userId: $meId})-[:FRIENDS_WITH]-(friend:User)
            MATCH (friend)-[:FRIENDS_WITH]-(candidate:User)
            WHERE candidate <> me
              AND NOT (me)-[:FRIENDS_WITH]-(candidate)
              AND NOT (me)-[:LIKED]-(candidate)
              AND candidate.isActive = true
              AND candidate.isPrivate = false
            WITH candidate, COUNT(DISTINCT friend) AS mutualFriends
            WHERE mutualFriends >= 1
            RETURN candidate.userId AS userId,
                   candidate.userName AS userName,
                   mutualFriends
            ORDER BY mutualFriends DESC, candidate.userId
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, { meId: requesterUserId, limit: lim });
        return { items: rows, count: rows.length };
    }

    // ============================================================
    // 3) TAKİP ÖNERİSİ (Friends of Friends / Followers of Followed)
    // ============================================================
    // "Arkadaşının takip ettiği" + "takip ettiğinin arkadaşı"
    async function suggestFollows({ requesterUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);

        const cypher = `
            // Kullanıcının arkadaşlarını ve takip ettiklerini topla
            MATCH (me:User {userId: $meId})
            OPTIONAL MATCH (me)-[:FRIENDS_WITH]-(friend:User)
            OPTIONAL MATCH (me)-[:FOLLOWS]->(followed:User)
            WITH me, COLLECT(DISTINCT friend) + COLLECT(DISTINCT followed) AS sources
            UNWIND sources AS source
            // Kaynakların takip ettiği kişiler
            MATCH (source)-[:FOLLOWS]->(candidate:User)
            WHERE candidate <> me
              AND NOT (me)-[:FOLLOWS]->(candidate)
              AND candidate.isActive = true
              AND candidate.isPrivate = false
            WITH candidate, COUNT(DISTINCT source) AS sourceCount
            WHERE sourceCount >= 1
            RETURN candidate.userId AS userId,
                   candidate.userName AS userName,
                   sourceCount
            ORDER BY sourceCount DESC, candidate.userId
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, { meId: requesterUserId, limit: lim });
        return { items: rows, count: rows.length };
    }

    // ============================================================
    // 4) KANAL ÖNERİSİ
    // ============================================================
    // "Arkadaşlarının abone olduğu kanallar" — en çok ortak abone
    async function suggestChannels({ requesterUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);

        const cypher = `
            MATCH (me:User {userId: $meId})
            // Kaynaklar: arkadaşlar + takip ettiklerim
            OPTIONAL MATCH (me)-[:FRIENDS_WITH]-(friend:User)
            OPTIONAL MATCH (me)-[:FOLLOWS]->(followed:User)
            WITH me, COLLECT(DISTINCT friend) + COLLECT(DISTINCT followed) AS sources
            UNWIND sources AS source
            MATCH (source)-[:SUBSCRIBES_TO]->(channel:Channel)
            WHERE NOT (me)-[:SUBSCRIBES_TO]->(channel)
              AND channel.isActive = true
              AND channel.isPublic = true
            WITH channel, COUNT(DISTINCT source) AS sourceCount
            RETURN channel.channelId AS channelId,
                   channel.channelName AS channelName,
                   channel.channelHandle AS channelHandle,
                   sourceCount
            ORDER BY sourceCount DESC, channel.subscriberCount DESC
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, { meId: requesterUserId, limit: lim });
        return { items: rows, count: rows.length };
    }

    // ============================================================
    // 5) VİDEO ÖNERİSİ
    // ============================================================
    // "Abone olduğun kanalların son videoları" + "arkadaşlarının abone olduğu kanalların videoları"
    async function suggestVideos({ requesterUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);

        const cypher = `
            MATCH (me:User {userId: $meId})
            // Kanal kaynakları: doğrudan abonelikler + arkadaşların abonelikleri
            OPTIONAL MATCH (me)-[:SUBSCRIBES_TO]->(myChannel:Channel)
            OPTIONAL MATCH (me)-[:FRIENDS_WITH]-(friend:User)-[:SUBSCRIBES_TO]->(friendChannel:Channel)
            WITH me,
                 COLLECT(DISTINCT myChannel) AS directChannels,
                 COLLECT(DISTINCT friendChannel) AS friendChannels
            WITH directChannels + friendChannels AS allChannels
            UNWIND allChannels AS channel
            MATCH (channel)-[hv:HAS_VIDEO]->(video:Video)
            WHERE video.videoStatus = 1
            RETURN DISTINCT video.videoId AS videoId,
                   video.title AS title,
                   channel.channelId AS channelId,
                   channel.channelName AS channelName,
                   video.publishedAt AS publishedAt,
                   video.viewCount AS viewCount
            ORDER BY publishedAt DESC
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, { meId: requesterUserId, limit: lim });
        return { items: rows, count: rows.length };
    }

    // ============================================================
    // 6) ORTAK KANALLAR (Kullanıcı + Kullanıcı)
    // ============================================================
    // İki kullanıcının ortak abone olduğu kanallar
    async function mutualChannels({ requesterUserId, targetUserId, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);
        if (requesterUserId === targetUserId) return { channels: [], count: 0 };

        const cypher = `
            MATCH (me:User {userId: $meId})-[:SUBSCRIBES_TO]->(c:Channel)<-[:SUBSCRIBES_TO]-(target:User {userId: $targetId})
            WHERE c.isActive = true AND c.isPublic = true
            RETURN c.channelId AS channelId,
                   c.channelName AS channelName,
                   c.channelHandle AS channelHandle
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, {
            meId: requesterUserId,
            targetId: targetUserId,
            limit: lim,
        });
        return { channels: rows, count: rows.length };
    }

    // ============================================================
    // 7) "ARKADAŞININ ARKADAŞI" — GENİŞLETİLMİŞ GRAF GEZİNTİSİ
    // ============================================================
    // Senin notundaki "arkadaşının arkadaşı", "takip ettiklerinin arkadaşları"...
    // Belirli bir kullanıcıdan N-hop uzaklıktaki kişiler
    async function neighborhood({ requesterUserId, maxHops = 2, limit }) {
        const lim = assertPositiveInt(limit, DEFAULT_LIMIT, MAX_LIMIT);
        const hops = Math.min(4, Math.max(1, Number(maxHops) || 2));

        const cypher = `
            MATCH (me:User {userId: $meId})
            MATCH path = (me)-[:FRIENDS_WITH|FOLLOWS*1..${hops}]-(candidate:User)
            WHERE candidate <> me
              AND candidate.isActive = true
              AND candidate.isPrivate = false
              AND NOT (me)-[:FRIENDS_WITH]-(candidate)
            WITH candidate, MIN(length(path)) AS hops, COUNT(DISTINCT path) AS paths
            RETURN candidate.userId AS userId,
                   candidate.userName AS userName,
                   hops, paths
            ORDER BY hops ASC, paths DESC
            LIMIT $limit
        `;
        const rows = await graph().read.run(cypher, { meId: requesterUserId, limit: lim });
        return { items: rows, count: rows.length };
    }

    // ============================================================
    // 8) KİŞİSEL GRAF İSTATİSTİKLERİ
    // ============================================================
    async function graphStats({ userId }) {
        const cypher = `
            MATCH (u:User {userId: $userId})
            OPTIONAL MATCH (u)-[:FRIENDS_WITH]-(f:User)
            OPTIONAL MATCH (u)-[:FOLLOWS]->(fw:User)
            OPTIONAL MATCH (u)<-[:FOLLOWS]-(fwer:User)
            OPTIONAL MATCH (u)-[:SUBSCRIBES_TO]->(c:Channel)
            OPTIONAL MATCH (u)-[:OWNS_CHANNEL]->(oc:Channel)
            RETURN
              COUNT(DISTINCT f) AS friends,
              COUNT(DISTINCT fw) AS following,
              COUNT(DISTINCT fwer) AS followers,
              COUNT(DISTINCT c) AS subscriptions,
              COUNT(DISTINCT oc) AS channels
        `;
        const rows = await graph().read.run(cypher, { userId });
        return rows[0] || { friends: 0, following: 0, followers: 0, subscriptions: 0, channels: 0 };
    }

    // ============================================================
    // 9) YARDIMCILAR
    // ============================================================
    async function _isUserPrivate(userId) {
        const rows = await graph().read.run(
            `MATCH (u:User {userId: $userId}) RETURN u.isPrivate AS isPrivate`,
            { userId }
        );
        return rows[0]?.isPrivate === true;
    }

    async function _areFriends(userIdA, userIdB) {
        const rows = await graph().read.run(
            `MATCH (a:User {userId: $a})-[:FRIENDS_WITH]-(b:User {userId: $b})
             RETURN 1 LIMIT 1`,
            { a: userIdA, b: userIdB }
        );
        return rows.length > 0;
    }

    return {
        mutualFriends,
        suggestFriends,
        suggestFollows,
        suggestChannels,
        suggestVideos,
        mutualChannels,
        neighborhood,
        graphStats,
    };
}

module.exports = graphService;