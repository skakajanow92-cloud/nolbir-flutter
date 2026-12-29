'use strict';
/**
 * neo4j.js — nolbir için Neo4j katmanı (tek dosya, tek nokta)
 *
 * İLKE
 *  - Postgres tek doğruluk kaynağıdır. Uygulama Neo4j'ye ASLA doğrudan yazmaz.
 *  - Postgres'te fn_emit_sync_event() trigger'ı değişiklikleri sync_outbox'a yazar (hedef 1 = NEO4J).
 *  - Bu dosyadaki sync worker outbox'ı sırayla okur, schema.json'daki kurallara göre Neo4j'yi günceller.
 *  - Her düğüm/ilişkide syncSeq (= sync_outbox.id) tutulur; yazma yalnızca daha yeni seq geldiğinde olur
 *    (tekrar oynatma ve sıra bozulmasına karşı idempotent).
 *  - Worker'ın ilerleme imleci (cursor) Neo4j'de (:SyncState {name:'pg_outbox'}) tutulur; sync_outbox'ın
 *    status/attempt alanlarına dokunulmaz (Mongo/Redis tüketicileriyle çakışmaz).
 *  - Tüm Cypher sorguları bu dosyadadır; uygulamanın geri kalanı yalnızca fastify.graph.* çağırır.
 *
 * KULLANIM
 *   const neo4jPlugin = require('./neo4j');
 *   await app.register(neo4jPlugin, { pgPool: pool });   // env: NEO4J_URI, NEO4J_USER, NEO4J_PASSWORD, NEO4J_DATABASE
 *   const rows = await app.graph.read.getInstitutionShareholders(12);
 *
 * Gerekli paketler: neo4j-driver (v5), pg  
 */

const neo4j = require('neo4j-driver');

/* ───────────────────────── Sabitler ───────────────────────── */

const ENUM = Object.freeze({
  OP_INSERT: 0,
  OP_UPDATE: 1,
  OP_DELETE: 2,
  TARGET_NEO4J: 1,          // sync_routing_rules: ARRAY[0,1] = MONGODB, NEO4J
  RATING_ACTIVE: 1,         // ratings.rating_status: 0 Pending, 1 Active, 2 Hidden  (enum_maps ile eşleşmeli)
});

// Düğüm tipleri (etiket + anahtar özellik)
const NODE = Object.freeze({
  User: { label: 'User', key: 'userId' },
  Institution: { label: 'Institution', key: 'institutionId' },
  Consortium: { label: 'Consortium', key: 'consortiumId' },
  Channel: { label: 'Channel', key: 'channelId' },
  Video: { label: 'Video', key: 'videoId' },
});

// Outbox'tan işlenen tablolar (aynı zamanda tam yeniden senkron sırası)
const GRAPH_TABLES = [
  'users', 'institutions', 'consortiums',
  'institution_shareholders', 'worker_institution_positions', 'consortium_members',
  'b2b_corporate_agreements', 'ratings', 'distributor_relationships',
  'friendships', 'friendship_swipes', 'user_follows', 'channels', 'channel_subscriptions',
  'channel_videos',
];

/* ───────────────────────── Dönüştürücüler ───────────────────────── */

const I = (v) => (v === null || v === undefined ? null : neo4j.int(v));            // Neo4j Integer
const F = (v) => (v === null || v === undefined ? null : Number(v));               // Float
const DT = (v) => {                                                                // ISO → DateTime
  if (!v) return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : neo4j.types.DateTime.fromStandardDate(d);
};
const clampInt = (v, min, max, def) => {
  const n = Number.isFinite(Number(v)) ? Math.trunc(Number(v)) : def;
  return Math.min(max, Math.max(min, n));
};

// Neo4j sonuçlarını düz JS'e çevirir (Integer → number, DateTime → ISO string, syncSeq gizlenir)
function plain(v) {
  if (v === null || v === undefined) return v;
  if (neo4j.isInt(v)) return v.toNumber();
  if (neo4j.isDateTime(v) || neo4j.isDate(v)) return v.toString();
  if (Array.isArray(v)) return v.map(plain);
  if (typeof v === 'object') {
    const out = {};
    for (const [k, val] of Object.entries(v)) if (k !== 'syncSeq') out[k] = plain(val);
    return out;
  }
  return v;
}

/* ───────────────────────── Cypher yazma yardımcıları (yalnızca sync kullanır) ───────────────────────── */

const SEQ_NEWER = '(x.syncSeq IS NULL OR x.syncSeq < $seq)';

// Düğüm upsert: yalnızca daha yeni seq ise yazar
const upsertNode = (tx, spec, id, seq, props) => tx.run(
  `MERGE (x:${spec.label} {${spec.key}: $id})
   WITH x WHERE ${SEQ_NEWER}
   SET x += $props, x.syncSeq = $seq`,
  { id, seq, props });

const deleteNode = (tx, spec, id, seq) => tx.run(
  `MATCH (x:${spec.label} {${spec.key}: $id}) WHERE ${SEQ_NEWER} DETACH DELETE x`,
  { id, seq });

// Çift anahtarlı ilişki (SHAREHOLDER_OF, MEMBER_OF, LEADS): (from)-[type]->(to) tekil
const upsertPairRel = (tx, type, from, to, seq, props) => tx.run(
  `MERGE (a:${from.label} {${from.key}: $from})
   MERGE (b:${to.label} {${to.key}: $to})
   MERGE (a)-[x:${type}]->(b)
   WITH x WHERE ${SEQ_NEWER}
   SET x += $props, x.syncSeq = $seq`,
  { from: from.id, to: to.id, seq, props });

const deletePairRel = (tx, type, from, to, seq) => tx.run(
  `MATCH (:${from.label} {${from.key}: $from})-[x:${type}]->(:${to.label} {${to.key}: $to})
   WHERE ${SEQ_NEWER} DELETE x`,
  { from: from.id, to: to.id, seq });

// id anahtarlı ilişki (WORKS_AT, B2B_AGREEMENT, RATED, DISTRIBUTOR_OF)
async function upsertIdRel(tx, type, idKey, from, to, id, seq, props) {
  // 1) eski (daha düşük seq) kopyayı sil — uç noktalar değişmiş olabilir
  await tx.run(
    `MATCH ()-[x:${type} {${idKey}: $id}]->() WHERE ${SEQ_NEWER} DELETE x`, { id, seq });
  // 2) aynı id ile (eşit/yeni seq) kayıt kalmadıysa oluştur
  await tx.run(
    `MERGE (a:${from.label} {${from.key}: $from})
     MERGE (b:${to.label} {${to.key}: $to})
     WITH a, b WHERE NOT EXISTS { MATCH ()-[:${type} {${idKey}: $id}]->() }
     CREATE (a)-[x:${type} {${idKey}: $id}]->(b)
     SET x += $props, x.syncSeq = $seq`,
    { from: from.id, to: to.id, id, seq, props });
}

const deleteIdRel = (tx, type, idKey, id, seq) => tx.run(
  `MATCH ()-[x:${type} {${idKey}: $id}]->() WHERE ${SEQ_NEWER} DELETE x`, { id, seq });

const ref = (spec, id) => ({ ...spec, id });

/* ───────────────────────── Olay işleyicileri (Postgres satırı → graf) ─────────────────────────
 * ev = { op, p (payload), seq }, ctx = { pg, q (şema-nitelikli tablo), resync }
 * Kural: ilişki yalnızca "aktif" durumda vardır; aktif değilse silinir (schema.json lifecycle).
 */

const HANDLERS = {
  async users(tx, { op, p, seq }) {
    if (op === ENUM.OP_DELETE) return deleteNode(tx, NODE.User, I(p.id), seq);
    return upsertNode(tx, NODE.User, I(p.id), seq, {
      userName: p.user_name ?? null,
      isActive: p.is_active !== false,
      isPrivate: p.is_private === true,
    });
  },

  async institutions(tx, { op, p, seq }) {
    if (op === ENUM.OP_DELETE) return deleteNode(tx, NODE.Institution, I(p.id), seq);
    return upsertNode(tx, NODE.Institution, I(p.id), seq, {
      institutionName: p.institution_name ?? null,
      countryCode: I(p.country_code),
      isActive: p.is_active !== false,
      complianceStatus: I(p.compliance_status),
    });
  },

  async consortiums(tx, { op, p, seq }) {
    if (op === ENUM.OP_DELETE) return deleteNode(tx, NODE.Consortium, p.id, seq);
    await upsertNode(tx, NODE.Consortium, p.id, seq, {
      consortiumName: p.consortium_name ?? null,
      consortiumCode: p.consortium_code ?? null,
      consortiumType: I(p.consortium_type),
      isActive: p.is_active !== false,
    });
    // LEADS: lider değişince eskisi silinir, yenisi kurulur; NULL ise ilişki yok
    const lead = I(p.lead_institution_id);
    await tx.run(
      `MATCH (i:Institution)-[x:LEADS]->(:Consortium {consortiumId: $cid})
       WHERE ${SEQ_NEWER} AND ($lead IS NULL OR i.institutionId <> $lead)
       DELETE x`, { cid: p.id, lead, seq });
    if (lead !== null) {
      await upsertPairRel(tx, 'LEADS', ref(NODE.Institution, lead), ref(NODE.Consortium, p.id), seq, {});
    }
  },

  async institution_shareholders(tx, { op, p, seq }, ctx) {
    const from = ref(NODE.User, I(p.user_id));
    const to = ref(NODE.Institution, I(p.institution_id));
    if (op !== ENUM.OP_DELETE && p.is_active === true) {
      return upsertPairRel(tx, 'SHAREHOLDER_OF', from, to, seq, {
        sharePercentage: F(p.share_percentage),
        partnerType: I(p.partner_type),
        boardMember: p.board_member === true,
        createdAt: DT(p.created_at),
      });
    }
    if (ctx.resync) return null;
    // Aynı çiftte başka bir aktif satır olabilir (eski/exited satır güncellenmiş olabilir) → Postgres'e sor
    if (ctx.pg) {
      const r = await ctx.pg.query(
        `SELECT 1 FROM ${ctx.q('institution_shareholders')} WHERE user_id = $1 AND institution_id = $2 AND is_active LIMIT 1`,
        [p.user_id, p.institution_id]);
      if (r.rowCount > 0) return null;
    }
    return deletePairRel(tx, 'SHAREHOLDER_OF', from, to, seq);
  },

  async worker_institution_positions(tx, { op, p, seq }, ctx) {
    const id = I(p.id);
    if (op !== ENUM.OP_DELETE && p.is_active === true) {
      return upsertIdRel(tx, 'WORKS_AT', 'positionId',
        ref(NODE.User, I(p.user_id)), ref(NODE.Institution, I(p.institution_id)), id, seq, {
        positionType: I(p.position_type),
        branchId: p.branch_id ?? null,
        startedAt: DT(p.started_at),
      });
    }
    return ctx.resync ? null : deleteIdRel(tx, 'WORKS_AT', 'positionId', id, seq);
  },

  async consortium_members(tx, { op, p, seq }, ctx) {
    const from = ref(NODE.Institution, I(p.institution_id));
    const to = ref(NODE.Consortium, p.consortium_id);
    if (op !== ENUM.OP_DELETE && p.is_active === true) {
      return upsertPairRel(tx, 'MEMBER_OF', from, to, seq, {
        roleTitle: I(p.role_title),
        joinedAt: DT(p.joined_at),
      });
    }
    return ctx.resync ? null : deletePairRel(tx, 'MEMBER_OF', from, to, seq);
  },

  async b2b_corporate_agreements(tx, { op, p, seq }, ctx) {
    if (op !== ENUM.OP_DELETE && p.is_active === true) {
      return upsertIdRel(tx, 'B2B_AGREEMENT', 'agreementId',
        ref(NODE.Institution, I(p.buyer_institution_id)), ref(NODE.Institution, I(p.seller_institution_id)),
        p.id, seq, {
        agreementTarget: I(p.agreement_target),
        discountPercentage: F(p.discount_percentage),
        validFrom: DT(p.valid_from),
        validUntil: DT(p.valid_until),
      });
    }
    return ctx.resync ? null : deleteIdRel(tx, 'B2B_AGREEMENT', 'agreementId', p.id, seq);
  },

  async ratings(tx, { op, p, seq }, ctx) {
    // Yalnızca ACTIVE ve anonim olmayan değerlendirmeler grafta yer alır
    const active = Number(p.rating_status) === ENUM.RATING_ACTIVE && p.is_anonymous === false;
    if (op !== ENUM.OP_DELETE && active) {
      const from = p.evaluator_user_id != null
        ? ref(NODE.User, I(p.evaluator_user_id)) : ref(NODE.Institution, I(p.evaluator_institution_id));
      const to = p.target_user_id != null
        ? ref(NODE.User, I(p.target_user_id)) : ref(NODE.Institution, I(p.target_institution_id));
      return upsertIdRel(tx, 'RATED', 'ratingId', from, to, p.id, seq, {
        categoryCode: I(p.category_code),
        score: F(p.score),
        trustScore: F(p.trust_score),
        evaluatorType: I(p.evaluator_type),
        createdAt: DT(p.created_at),
      });
    }
    return ctx.resync ? null : deleteIdRel(tx, 'RATED', 'ratingId', p.id, seq);
  },

  async distributor_relationships(tx, { op, p, seq }, ctx) {
    const active = p.is_active === true && !p.ended_at;
    if (op !== ENUM.OP_DELETE && active) {
      return upsertIdRel(tx, 'DISTRIBUTOR_OF', 'relationshipId',
        ref(NODE.Institution, I(p.distributor_institution_id)), ref(NODE.Institution, I(p.manufacturer_institution_id)),
        p.id, seq, {
        b2bAgreementId: p.b2b_agreement_id ?? null,
        deliveryFrequency: I(p.delivery_frequency),
        startedAt: DT(p.started_at),
      });
    }
    return ctx.resync ? null : deleteIdRel(tx, 'DISTRIBUTOR_OF', 'relationshipId', p.id, seq);
  },

  async friendships(tx, { op, p, seq }, ctx) {
    // Sadece ACTIVE (status=0) iken graf ilişkisi
    const active = p.status === 0;
    if (op !== ENUM.OP_DELETE && active) {
      // user_a_id < user_b_id normalize; graf'ta tek yönlü temsil (User)-[:FRIENDS_WITH]->(User)
      // Cypher'da çift yönlü sorgulanır: MATCH (a)-[:FRIENDS_WITH]-(b)
      return upsertIdRel(tx, 'FRIENDS_WITH', 'friendshipId',
        ref(NODE.User, I(p.user_a_id)), ref(NODE.User, I(p.user_b_id)),
        p.id, seq, {
        status: I(p.status),
        matchedAt: DT(p.matched_at),
      });
    }
    return ctx.resync ? null : deleteIdRel(tx, 'FRIENDS_WITH', 'friendshipId', p.id, seq);
  },

  async friendship_swipes(tx, { op, p, seq }, ctx) {
    // Sadece LIKE (action=0) graf ilişkisi; PASS graf'a yazılmaz
    const isLike = p.action === 0;
    if (op !== ENUM.OP_DELETE && isLike) {
      return upsertPairRel(tx, 'LIKED',
        ref(NODE.User, I(p.user_id)), ref(NODE.User, I(p.target_user_id)),
        seq, {
        action: I(p.action),
        createdAt: DT(p.created_at),
      });
    }
    return ctx.resync ? null : deletePairRel(tx, 'LIKED',
      ref(NODE.User, I(p.user_id)), ref(NODE.User, I(p.target_user_id)), seq);
  },

  async user_follows(tx, { op, p, seq }, ctx) {
    const active = p.follow_status === 0;
    if (op !== ENUM.OP_DELETE && active) {
      return upsertPairRel(tx, 'FOLLOWS',
        ref(NODE.User, I(p.follower_id)), ref(NODE.User, I(p.following_id)),
        seq, {
        followId: I(p.id),
        followStatus: I(p.follow_status),
        createdAt: DT(p.created_at),
      });
    }
    return ctx.resync ? null : deletePairRel(tx, 'FOLLOWS',
      ref(NODE.User, I(p.follower_id)), ref(NODE.User, I(p.following_id)), seq);
  },

  async channels(tx, { op, p, seq }) {
    if (op === ENUM.OP_DELETE) return deleteNode(tx, NODE.Channel, p.id, seq);
    await upsertNode(tx, NODE.Channel, p.id, seq, {
      channelName: p.channel_name ?? null,
      channelHandle: p.channel_handle ?? null,
      isActive: p.is_active !== false,
      isPublic: p.is_public !== false,
      subscriberCount: I(p.subscriber_count),
    });
    // OWNS_CHANNEL ilişkisi
    const owner = I(p.owner_user_id);
    await tx.run(
      `MATCH (u:User)-[x:OWNS_CHANNEL]->(:Channel {channelId: $cid})
       WHERE ${SEQ_NEWER} AND u.userId <> $owner
       DELETE x`, { cid: p.id, owner, seq });
    await upsertPairRel(tx, 'OWNS_CHANNEL', ref(NODE.User, owner), ref(NODE.Channel, p.id), seq, {
      createdAt: DT(p.created_at),
    });
  },

  async channel_subscriptions(tx, { op, p, seq }) {
    const from = ref(NODE.User, I(p.subscriber_user_id));
    const to = ref(NODE.Channel, p.channel_id);
    if (op !== ENUM.OP_DELETE) {
      return upsertIdRel(tx, 'SUBSCRIBES_TO', 'subscriptionId', from, to, p.id, seq, {
        createdAt: DT(p.created_at),
      });
    }
    return deleteIdRel(tx, 'SUBSCRIBES_TO', 'subscriptionId', p.id, seq);
  },

  async channel_videos(tx, { op, p, seq }) {
    // Sadece PUBLISHED (video_status=1) iken Video node + HAS_VIDEO ilişkisi
    const isPublished = p.video_status === 1;
    if (op === ENUM.OP_DELETE || !isPublished) {
      // Video silindiyse veya yayından çıktıysa → graf'tan kaldır
      return deleteNode(tx, NODE.Video, p.id, seq);
    }
    await upsertNode(tx, NODE.Video, p.id, seq, {
      title: p.title ?? null,
      viewCount: I(p.view_count),
      publishedAt: DT(p.published_at),
      videoStatus: I(p.video_status),
    });
    // HAS_VIDEO: Channel -> Video
    return upsertPairRel(tx, 'HAS_VIDEO',
      ref(NODE.Channel, p.channel_id), ref(NODE.Video, p.id), seq, {
      publishedAt: DT(p.published_at),
      videoStatus: I(p.video_status),
    });
  },
};

/* ───────────────────────── Ana fabrika ───────────────────────── */

function createGraph(options = {}) {
  const cfg = {
    uri: options.uri || process.env.NEO4J_URI || 'neo4j://localhost:7687',
    user: options.user || process.env.NEO4J_USER || 'neo4j',
    password: options.password || process.env.NEO4J_PASSWORD || '',
    database: options.database || process.env.NEO4J_DATABASE || 'neo4j',
    pgSchema: options.pgSchema || 'nolbir_flutter',
    syncName: options.syncName || 'pg_outbox',
    batchSize: options.batchSize || 200,
    pollMs: options.pollMs || 1000,
    // Outbox satırı bu kadar ms'den gençse işlenmez (geç commit olan düşük id'li satırları kaçırmamak için)
    lagMs: options.lagMs ?? 1500,
    lockKey: options.lockKey || 7_410_001,   // pg advisory lock: tek aktif worker
    listenChannel: 'sync_outbox_channel',
  };
  if (!/^[a-z_][a-z0-9_]*$/i.test(cfg.pgSchema)) throw new Error('Geçersiz pgSchema');

  const log = options.logger || console;
  const pg = options.pgPool || null;
  const q = (table) => `"${cfg.pgSchema}"."${table}"`;

  const driver = neo4j.driver(cfg.uri, neo4j.auth.basic(cfg.user, cfg.password), {
    disableLosslessIntegers: true,
  });

  /* ── düşük seviye okuma/yazma ── */
  async function run(cypher, params = {}) {
    const session = driver.session({ database: cfg.database, defaultAccessMode: neo4j.session.READ });
    try {
      const res = await session.executeRead((tx) => tx.run(cypher, params));
      return res.records.map((r) => plain(r.toObject()));
    } finally {
      await session.close();
    }
  }
  async function writeTx(fn) {
    const session = driver.session({ database: cfg.database, defaultAccessMode: neo4j.session.WRITE });
    try {
      return await session.executeWrite(fn);
    } finally {
      await session.close();
    }
  }

  /* ───────────── OKUMA API ───────────── */
  const page = (o = {}) => ({ skip: I(clampInt(o.skip, 0, 1_000_000, 0)), limit: I(clampInt(o.limit, 1, 500, 50)) });

  const read = {
    // Generic Cypher çalıştır (öneri motoru için)
    run(cypher, params = {}) {
      return run(cypher, params);   // üstteki `run` fonksiyonunu çağır
    },

    async getUser(userId) {
      const r = await run('MATCH (u:User {userId: $id}) RETURN properties(u) AS user', { id: I(userId) });
      return r[0]?.user ?? null;
    },

    async getInstitution(institutionId) {
      const r = await run('MATCH (i:Institution {institutionId: $id}) RETURN properties(i) AS institution', { id: I(institutionId) });
      return r[0]?.institution ?? null;
    },

    async getConsortium(consortiumId) {
      const r = await run(
        `MATCH (c:Consortium {consortiumId: $id})
         OPTIONAL MATCH (l:Institution)-[:LEADS]->(c)
         OPTIONAL MATCH (m:Institution)-[:MEMBER_OF]->(c)
         RETURN properties(c) AS consortium, l.institutionId AS leadInstitutionId, count(m) AS memberCount`,
        { id: consortiumId });
      return r[0] ?? null;
    },

    // Kurumun ortakları (pay oranına göre azalan)
    getInstitutionShareholders(institutionId, o = {}) {
      return run(
        `MATCH (u:User)-[r:SHAREHOLDER_OF]->(:Institution {institutionId: $id})
         WHERE $boardOnly = false OR r.boardMember = true
         RETURN u.userId AS userId, u.userName AS userName, properties(r) AS relation
         ORDER BY r.sharePercentage DESC SKIP $skip LIMIT $limit`,
        { id: I(institutionId), boardOnly: o.boardOnly === true, ...page(o) });
    },

    // Kullanıcının ortak olduğu kurumlar
    getUserShareholdings(userId, o = {}) {
      return run(
        `MATCH (:User {userId: $id})-[r:SHAREHOLDER_OF]->(i:Institution)
         RETURN i.institutionId AS institutionId, i.institutionName AS institutionName, properties(r) AS relation
         ORDER BY r.sharePercentage DESC SKIP $skip LIMIT $limit`,
        { id: I(userId), ...page(o) });
    },

    getInstitutionWorkers(institutionId, o = {}) {
      return run(
        `MATCH (u:User)-[r:WORKS_AT]->(:Institution {institutionId: $id})
         WHERE $ptype IS NULL OR r.positionType = $ptype
         RETURN u.userId AS userId, u.userName AS userName, properties(r) AS position
         ORDER BY r.startedAt SKIP $skip LIMIT $limit`,
        { id: I(institutionId), ptype: I(o.positionType), ...page(o) });
    },

    getUserPositions(userId) {
      return run(
        `MATCH (:User {userId: $id})-[r:WORKS_AT]->(i:Institution)
         RETURN i.institutionId AS institutionId, i.institutionName AS institutionName, properties(r) AS position
         ORDER BY r.startedAt DESC`,
        { id: I(userId) });
    },

    getConsortiumMembers(consortiumId, o = {}) {
      return run(
        `MATCH (i:Institution)-[r:MEMBER_OF]->(:Consortium {consortiumId: $id})
         RETURN i.institutionId AS institutionId, i.institutionName AS institutionName, properties(r) AS membership
         ORDER BY r.joinedAt SKIP $skip LIMIT $limit`,
        { id: consortiumId, ...page(o) });
    },

    getInstitutionConsortiums(institutionId) {
      return run(
        `MATCH (:Institution {institutionId: $id})-[r:MEMBER_OF]->(c:Consortium)
         OPTIONAL MATCH (:Institution {institutionId: $id})-[l:LEADS]->(c)
         RETURN c.consortiumId AS consortiumId, c.consortiumName AS consortiumName,
                properties(r) AS membership, l IS NOT NULL AS isLead`,
        { id: I(institutionId) });
    },

    /**
     * B2B anlaşmaları. role: 'buyer' | 'seller' | 'any'. Geçerlilik (valid_from/valid_until) okuma anında kontrol edilir.
     */
    getB2BAgreements(institutionId, o = {}) {
      const role = o.role || 'any';
      const pattern = role === 'buyer' ? '(i)-[r:B2B_AGREEMENT]->(o)'
        : role === 'seller' ? '(i)<-[r:B2B_AGREEMENT]-(o)'
          : '(i)-[r:B2B_AGREEMENT]-(o)';
      return run(
        `MATCH (i:Institution {institutionId: $id}) MATCH ${pattern}
         WHERE ($target IS NULL OR r.agreementTarget = $target)
           AND ($onlyValid = false OR (r.validFrom <= $at AND r.validUntil >= $at))
         RETURN o.institutionId AS partnerId, o.institutionName AS partnerName,
                (startNode(r) = i) AS iAmBuyer, properties(r) AS agreement
         ORDER BY r.validUntil DESC SKIP $skip LIMIT $limit`,
        { id: I(institutionId), target: I(o.agreementTarget), onlyValid: o.onlyValid !== false, at: DT(o.at || new Date()), ...page(o) });
    },

    // Üreticinin distribütörleri
    getDistributors(manufacturerId, o = {}) {
      return run(
        `MATCH (d:Institution)-[r:DISTRIBUTOR_OF]->(:Institution {institutionId: $id})
         RETURN d.institutionId AS distributorId, d.institutionName AS distributorName, properties(r) AS relation
         ORDER BY r.startedAt SKIP $skip LIMIT $limit`,
        { id: I(manufacturerId), ...page(o) });
    },

    // Distribütörün üreticileri
    getManufacturers(distributorId, o = {}) {
      return run(
        `MATCH (:Institution {institutionId: $id})-[r:DISTRIBUTOR_OF]->(m:Institution)
         RETURN m.institutionId AS manufacturerId, m.institutionName AS manufacturerName, properties(r) AS relation
         ORDER BY r.startedAt SKIP $skip LIMIT $limit`,
        { id: I(distributorId), ...page(o) });
    },

    /**
     * Değerlendirmeler. entity = { type: 'User'|'Institution', id }, direction: 'received' | 'given'
     */
    getRatings(entity, o = {}) {
      const E = entityNode(entity);
      const pattern = o.direction === 'given' ? '(e)-[r:RATED]->(other)' : '(e)<-[r:RATED]-(other)';
      return run(
        `MATCH (e:${E.label} {${E.key}: $id}) MATCH ${pattern}
         WHERE $cat IS NULL OR r.categoryCode = $cat
         RETURN properties(r) AS rating, labels(other)[0] AS otherType, coalesce(other.userId, other.institutionId) AS otherId
         ORDER BY r.createdAt DESC SKIP $skip LIMIT $limit`,
        { id: I(entity.id), cat: I(o.categoryCode), ...page(o) });
    },

    async getRatingSummary(entity, o = {}) {
      const E = entityNode(entity);
      const r = await run(
        `MATCH (e:${E.label} {${E.key}: $id})<-[r:RATED]-()
         WHERE $cat IS NULL OR r.categoryCode = $cat
         RETURN count(r) AS ratingCount, avg(r.score) AS avgScore, avg(r.trustScore) AS avgTrustScore`,
        { id: I(entity.id), cat: I(o.categoryCode) });
      return r[0];
    },

    // İki kurumun ortak ortakları
    getCommonShareholders(institutionA, institutionB) {
      return run(
        `MATCH (a:Institution {institutionId: $a})<-[ra:SHAREHOLDER_OF]-(u:User)-[rb:SHAREHOLDER_OF]->(b:Institution {institutionId: $b})
         RETURN u.userId AS userId, u.userName AS userName,
                ra.sharePercentage AS shareInA, rb.sharePercentage AS shareInB`,
        { a: I(institutionA), b: I(institutionB) });
    },

    // Kurumun çevresi (derinlik ≤ 3)
    getInstitutionNeighborhood(institutionId, o = {}) {
      const depth = clampInt(o.depth, 1, 3, 2);
      return run(
        `MATCH (:Institution {institutionId: $id})-[*1..${depth}]-(n)
         RETURN DISTINCT labels(n)[0] AS type, coalesce(n.userId, n.institutionId, n.consortiumId) AS id,
                coalesce(n.userName, n.institutionName, n.consortiumName) AS name
         LIMIT $limit`,
        { id: I(institutionId), limit: I(clampInt(o.limit, 1, 500, 100)) });
    },

    // İki düğüm arasındaki en kısa yol. from/to = { type, id }
    async findShortestPath(from, to, o = {}) {
      const A = entityNode(from, true);
      const B = entityNode(to, true);
      const hops = clampInt(o.maxHops, 1, 8, 6);
      if (from.type === to.type && String(from.id) === String(to.id)) return { nodes: [{ type: from.type, id: from.id }], rels: [] };
      const r = await run(
        `MATCH (a:${A.label} {${A.key}: $from}), (b:${B.label} {${B.key}: $to})
         MATCH p = shortestPath((a)-[*..${hops}]-(b))
         RETURN [n IN nodes(p) | {type: labels(n)[0], id: coalesce(n.userId, n.institutionId, n.consortiumId)}] AS nodes,
                [x IN relationships(p) | type(x)] AS rels`,
        { from: nodeId(from), to: nodeId(to) });
      return r[0] ?? null;
    },
  };

  function entityNode(e, allowConsortium = false) {
    const ok = e && (e.type === 'User' || e.type === 'Institution' || (allowConsortium && e.type === 'Consortium'));
    if (!ok) throw new Error(`Geçersiz varlık tipi: ${e && e.type}`);
    return NODE[e.type];
  }
  function nodeId(e) { return e.type === 'Consortium' ? e.id : I(e.id); }

  /* ───────────── SYNC (Postgres outbox → Neo4j) ───────────── */

  const sync = (() => {
    let running = false;
    let isLeader = false;
    let leaderClient = null;
    let wake = null;
    let loopPromise = null;
    const ctx = { pg, q, resync: false };

    const sleep = (ms) => new Promise((resolve) => {
      const t = setTimeout(done, ms);
      wake = done;
      function done() { clearTimeout(t); wake = null; resolve(); }
    });

    async function getCursor() {
      const r = await run('MATCH (s:SyncState {name: $n}) RETURN s.lastSeq AS lastSeq', { n: cfg.syncName });
      return r[0]?.lastSeq ?? 0;
    }
    const setCursor = (tx, seq) => tx.run(
      'MERGE (s:SyncState {name: $n}) SET s.lastSeq = $seq, s.updatedAt = datetime()',
      { n: cfg.syncName, seq: I(seq) });

    async function applyEvent(tx, ev, c = ctx) {
      const handler = HANDLERS[ev.aggregate_type];
      if (!handler) return;
      await handler(tx, { op: Number(ev.operation), p: ev.payload, seq: I(ev.id) }, c);
    }

    async function fetchBatch(cursor) {
      const res = await pg.query(
        `SELECT id, aggregate_type, aggregate_id, operation, payload,
                (EXTRACT(EPOCH FROM (clock_timestamp() - created_at)) * 1000)::bigint AS age_ms
         FROM ${q('sync_outbox')}
         WHERE id > $1::bigint AND $2::smallint = ANY (target_systems) AND aggregate_type = ANY ($3::text[])
         ORDER BY id LIMIT $4`,
        [cursor, ENUM.TARGET_NEO4J, GRAPH_TABLES, cfg.batchSize]);
      const out = [];
      for (const row of res.rows) {
        if (Number(row.age_ms) < cfg.lagMs) break;   // sırayı bozma: genç satırdan sonrası bekler
        out.push(row);
      }
      return out;
    }

    // Bir turluk işlem; işlenen olay sayısını döner
    async function tick() {
      const cursor = await getCursor();
      const batch = await fetchBatch(cursor);
      if (batch.length === 0) return 0;
      try {
        await writeTx(async (tx) => {
          for (const ev of batch) await applyEvent(tx, ev);
          await setCursor(tx, batch[batch.length - 1].id);
        });
      } catch (err) {
        log.warn?.({ err: err.message }, 'neo4j batch başarısız, olay olay deneniyor');
        // Zehirli olayı bulmak için tek tek; hata veren olayda dur (Postgres doğruluk kaynağı: sessizce atlanmaz)
        for (const ev of batch) {
          try {
            await writeTx(async (tx) => { await applyEvent(tx, ev); await setCursor(tx, ev.id); });
          } catch (e) {
            log.error?.({ outboxId: ev.id, table: ev.aggregate_type, err: e.message }, 'neo4j olayı uygulanamadı');
            throw e;
          }
        }
      }
      return batch.length;
    }

    async function connectLeader() {
      if (!pg) return;
      try {
        const c = await pg.connect();
        const got = (await c.query('SELECT pg_try_advisory_lock($1) AS ok', [cfg.lockKey])).rows[0].ok;
        if (!got) { c.release(); return; }               // başka örnek lider
        c.on('notification', () => wake && wake());
        c.on('error', () => dropLeader(c, true));
        c.on('end', () => dropLeader(c, false));
        await c.query(`LISTEN ${cfg.listenChannel}`);
        leaderClient = c;
        isLeader = true;
        log.info?.('neo4j sync lideri olundu');
      } catch (e) {
        log.error?.({ err: e.message }, 'neo4j sync lider bağlantısı kurulamadı');
      }
    }
    function dropLeader(c, destroy) {
      if (leaderClient !== c) return;
      isLeader = false; leaderClient = null;
      try { c.release(destroy); } catch (_) { /* yoksay */ }
    }

    async function loop() {
      let backoff = 1000;
      while (running) {
        try {
          if (!isLeader) { await connectLeader(); if (!isLeader) { await sleep(5000); continue; } }
          const n = await tick();
          backoff = 1000;
          if (n < cfg.batchSize) await sleep(cfg.pollMs);
        } catch (e) {
          log.error?.({ err: e.message }, 'neo4j sync döngüsü hata verdi');
          await sleep(backoff);
          backoff = Math.min(backoff * 2, 30_000);
        }
      }
    }

    return {
      start() {
        if (!pg) throw new Error('sync için pgPool gerekli');
        if (running) return;
        running = true;
        loopPromise = loop();
      },
      async stop() {
        running = false;
        wake && wake();
        await loopPromise;
        if (leaderClient) {
          try { await leaderClient.query('SELECT pg_advisory_unlock($1)', [cfg.lockKey]); } catch (_) { /* yoksay */ }
          dropLeader(leaderClient, false);
        }
      },
      tick,
      applyEvent: (ev) => writeTx((tx) => applyEvent(tx, ev)),

      async status() {
        const cursor = await getCursor();
        const r = await pg.query(`SELECT COALESCE(max(id), 0)::bigint AS max_id FROM ${q('sync_outbox')}`);
        const pgMaxId = Number(r.rows[0].max_id);
        return { cursor, pgMaxId, lag: Math.max(0, pgMaxId - cursor), isLeader, running };
      },

      /**
       * Postgres'ten grafı baştan kurar/onarır (tek doğruluk kaynağı = Postgres).
       * REPEATABLE READ anlık görüntüsü alınır; seq = o andaki max(outbox.id). Anlık görüntüde olmayan
       * (grafta kalmış) düğüm/ilişkiler silinir. Düşük trafikte çalıştırılması önerilir.
       */
      async resync() {
        if (!pg) throw new Error('resync için pgPool gerekli');
        const wasRunning = running;
        if (wasRunning) await this.stop();
        const c = await pg.connect();
        try {
          await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
          const snap = Number((await c.query(`SELECT COALESCE(max(id), 0)::bigint AS m FROM ${q('sync_outbox')}`)).rows[0].m);
          const rctx = { pg: null, q, resync: true };
          const counts = {};
          for (const table of GRAPH_TABLES) {
            await c.query(`DECLARE rs_cur NO SCROLL CURSOR FOR SELECT to_jsonb(t) AS p FROM ${q(table)} t ORDER BY id`);
            counts[table] = 0;
            for (; ;) {
              const { rows } = await c.query('FETCH 1000 FROM rs_cur');
              if (rows.length === 0) break;
              await writeTx(async (tx) => {
                for (const row of rows) {
                  await HANDLERS[table](tx, { op: ENUM.OP_INSERT, p: row.p, seq: I(snap) }, rctx);
                }
              });
              counts[table] += rows.length;
            }
            await c.query('CLOSE rs_cur');
          }
          await c.query('COMMIT');

          // Temizlik: anlık görüntüden eski kalan ilişki/düğümler Postgres'te artık yok demektir
          await writeTx(async (tx) => {
            for (const t of ['SHAREHOLDER_OF', 'WORKS_AT', 'MEMBER_OF', 'LEADS', 'B2B_AGREEMENT', 'RATED', 'DISTRIBUTOR_OF']) {
              await tx.run(`MATCH ()-[x:${t}]->() WHERE x.syncSeq IS NULL OR x.syncSeq < $snap DELETE x`, { snap: I(snap) });
            }
            for (const l of ['User', 'Institution', 'Consortium']) {
              await tx.run(`MATCH (x:${l}) WHERE x.syncSeq IS NOT NULL AND x.syncSeq < $snap DETACH DELETE x`, { snap: I(snap) });
            }
            await tx.run('MATCH (x:User|Institution|Consortium) WHERE x.syncSeq IS NULL AND NOT (x)--() DELETE x');
            await setCursor(tx, snap);
          });
          return { snapshotSeq: snap, counts };
        } catch (e) {
          try { await c.query('ROLLBACK'); } catch (_) { /* yoksay */ }
          throw e;
        } finally {
          c.release();
          if (wasRunning) this.start();
        }
      },
    };
  })();

  /* ───────────── Yaşam döngüsü ───────────── */

  async function init() {
    await driver.verifyConnectivity();
  }

  async function health() {
    await driver.verifyConnectivity();
    return pg ? sync.status() : { ok: true };
  }

  async function close() {
    await sync.stop().catch(() => { });
    await driver.close();
  }

  return { read, sync, init, health, close, driver, ENUM };
}

/* ───────────────────────── Fastify eklentisi ───────────────────────── */

async function neo4jPlugin(fastify, opts = {}) {
  const pgPool = opts.pgPool || (fastify.pg && fastify.pg.pool) || null;
  const graph = createGraph({ ...opts, pgPool, logger: fastify.log });
  await graph.init();
  if (pgPool && opts.sync !== false) graph.sync.start();
  fastify.decorate('graph', graph);
  fastify.addHook('onClose', async () => { await graph.close(); });
}
neo4jPlugin[Symbol.for('skip-override')] = true;   // fastify-plugin olmadan decorator tüm kapsamlarda görünür

module.exports = neo4jPlugin;
module.exports.createGraph = createGraph;
module.exports.ENUM = ENUM;
