#!lua name=nolbir

-- ===== yardımcılar =====
local function now_ms()
  local t = redis.call('TIME')
  return tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
end

-- keys.json'dan üretilir (codegen). tpl içindeki {kolon} payload'dan doldurulur.
local ROUTES = {
  supported_currencies        = { 'ref:currencies' },
  tax_rates_and_rules         = { 'ref:tax:{country_code}' },
  users                       = { 'cache:user:{id}' },
  institutions                = { 'cache:institution:{id}' },
  institution_licenses        = { 'cache:licenses:{institution_id}' },
  jurisdiction_rules          = { 'ref:jurisdiction:{country_code}' },
  verification_requirements   = { 'ref:verification:requirements' },
  user_verification_levels    = { 'cache:verification:{user_id}' },
  institution_privilege_grants= { 'cache:privileges:{institution_id}' },
  system_commissions          = { 'ref:commissions' },
  system_feature_flags        = { 'ref:feature_flags' },
  currency_exchange_rates     = { 'ref:fx:{base_currency}:{target_currency}' },
  commission_rules            = { 'ref:commission_rules' },
  user_domain_reputations     = { 'cache:reputation:user:{user_id}' },
  worker_domain_reputations   = { 'cache:reputation:worker:{user_id}' },
  institution_domain_reputations = { 'cache:reputation:institution:{institution_id}' },
  category_country_rules      = { 'ref:category_rules:{category_code}' },
  betting_market_details      = { 'cache:betting:market:{listing_id}' },
  digital_contracts           = { 'ref:contracts:{contract_type}' },
  content_view_licenses       = { 'cache:content_access:{user_id}:{listing_id}' },
  saas_subscription_seats     = { 'cache:saas:seats:{user_id}' },
}

local function render(tpl, row)
  local missing = false
  local key = tpl:gsub('{([%w_]+)}', function(col)
    local v = row[col]
    if v == nil or v == cjson.null then missing = true; return '' end
    return tostring(v)
  end)
  if missing then return nil end
  return key
end

-- ===== apply_event: outbox olayını Redis'e uygular (idempotent) =====
-- ARGV: aggregate_type, outbox_id, payload_json
redis.register_function('apply_event', function(keys, args)
  local agg, outbox_id, row = args[1], tonumber(args[2]), cjson.decode(args[3])
  local tpls = ROUTES[agg]
  if not tpls then return { 0, 'no_route' } end

  local deleted = 0
  for _, tpl in ipairs(tpls) do
    local key = render(tpl, row)
    if not key then return { 0, 'payload_missing_column' } end
    deleted = deleted + redis.call('DEL', key)
    -- yarış koruması: reader eski snapshot ile geri yazmasın
    redis.call('SET', 'inv:' .. key, outbox_id, 'EX', 120)
  end

  -- kullanıcı pasife alındıysa tüm oturumları kapat
  if agg == 'users' and row.is_active == false then
    local zkey = 'user:sessions:' .. tostring(row.id)
    for _, sid in ipairs(redis.call('ZRANGE', zkey, 0, -1)) do
      redis.call('DEL', 'sess:' .. sid)
    end
    redis.call('DEL', zkey)
  end
  return { deleted, 'ok' }
end)

-- ===== cache_put: eski snapshot'la yazmayı reddeder =====
-- KEYS[1]=anahtar; ARGV: json, ttl_sn, okuyucunun_snapshot_outbox_id
redis.register_function('cache_put', function(keys, args)
  local key, ttl, snap = keys[1], tonumber(args[2]), tonumber(args[3])
  if ttl == nil or ttl <= 0 then return redis.error_reply('TTLsiz anahtar yasak') end
  local inv = tonumber(redis.call('GET', 'inv:' .. key))
  if inv and snap < inv then return 0 end      -- araya invalidation girmiş
  redis.call('SET', key, args[1], 'EX', ttl)
  return 1
end)

-- ===== oturum: oluştur (cihaz limiti dahil) =====
-- ARGV: sid, userId, jti, device, ip, issuedAtMs, expiresAtMs, maxDevices
redis.register_function('sess_create', function(keys, args)
  local sid, uid, jti, dev, ip = args[1], args[2], args[3], args[4], args[5]
  local issued, expires, maxd = tonumber(args[6]), tonumber(args[7]), tonumber(args[8])
  local ttl = math.floor((expires - now_ms()) / 1000)
  if ttl <= 0 then return redis.error_reply('oturum suresi gecmis') end

  local skey, zkey = 'sess:' .. sid, 'user:sessions:' .. uid
  redis.call('HSET', skey, 'userId', uid, 'tokenJti', jti, 'deviceInfo', dev, 'ipAddress', ip,
             'issuedAt', issued, 'expiresAt', expires, 'lastSeenAt', issued, 'isActive', 'true')
  redis.call('EXPIRE', skey, ttl)
  redis.call('ZADD', zkey, issued, sid)
  if redis.call('TTL', zkey) < ttl then redis.call('EXPIRE', zkey, ttl) end

  local evicted = {}
  while redis.call('ZCARD', zkey) > maxd do
    local old = redis.call('ZPOPMIN', zkey)[1]
    redis.call('DEL', 'sess:' .. old)
    evicted[#evicted + 1] = old   -- wrapper bunları Postgres'te fn_revoke_session ile kapatır
  end
  return evicted
end)

-- ===== oturum: doğrula (salt okunur) =====
-- ARGV: sid, jti
redis.register_function{
  function_name = 'sess_check',
  flags = { 'no-writes' },
  callback = function(keys, args)
    local h = redis.call('HMGET', 'sess:' .. args[1], 'tokenJti', 'isActive', 'expiresAt', 'userId')
    if not h[1] then return { 0, 'unknown' } end        -- Redis'te yok: wrapper PG'ye bakar
    if h[1] ~= args[2] then return { 0, 'jti_mismatch' } end
    if h[2] ~= 'true' then return { 0, 'revoked' } end
    if tonumber(h[3]) <= now_ms() then return { 0, 'expired' } end
    return { 1, h[4] }
  end
}

-- ===== oturum: iptal =====
-- ARGV: sid, userId
redis.register_function('sess_revoke', function(keys, args)
  redis.call('DEL', 'sess:' .. args[1])
  redis.call('ZREM', 'user:sessions:' .. args[2], args[1])
  return 1
end)

-- ===== kur: en güncel çift (salt okunur, max_rate_age okuma anında) =====
-- KEYS[1]=ref:fx:{base}:{target}; ARGV: max_age_sn
redis.register_function{
  function_name = 'fx_get',
  flags = { 'no-writes' },
  callback = function(keys, args)
    local h = redis.call('HMGET', keys[1], 'sourceId', 'buyRate', 'sellRate', 'fetchedAt')
    if not h[1] then return false end
    if now_ms() - tonumber(h[4]) > tonumber(args[1]) * 1000 then return false end
    return h
  end
}