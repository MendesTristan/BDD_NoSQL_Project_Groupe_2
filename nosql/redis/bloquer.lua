-- L7 · Redis : bloquer des places pendant le paiement, au pic des départs en vacances.
-- Exécuté en une seule fois par Redis (atomique) : deux clients ne peuvent pas prendre la même dernière place.
-- KEYS[1] covoit:libres:<trajet>    places libres connues d'Oracle au chargement du cache
-- KEYS[2] covoit:blocages:<trajet>  ensemble trié : membre "<passager>:<places>", score = fin du blocage (ms)
-- ARGV[1] id_passager   ARGV[2] nombre de places   ARGV[3] durée du blocage (ms)
-- Renvoie les places encore libres après le blocage, -1 si complet, -2 si le trajet n'est pas en cache.
local t = redis.call('TIME')
local maintenant = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
redis.call('ZREMRANGEBYSCORE', KEYS[2], '-inf', maintenant)   -- les blocages échus rendent leurs places
local libres = tonumber(redis.call('GET', KEYS[1]) or '-2')
if libres < 0 then return -2 end
local pris = 0
for _, m in ipairs(redis.call('ZRANGE', KEYS[2], 0, -1)) do
  pris = pris + tonumber(string.match(m, ':(%d+)$'))
end
local nb = tonumber(ARGV[2])
if pris + nb > libres then return -1 end
redis.call('ZADD', KEYS[2], maintenant + tonumber(ARGV[3]), ARGV[1] .. ':' .. nb)
-- La clé vit jusqu'à la fin du blocage qui finit le plus tard (pas du dernier posé : un blocage court
-- poserait sinon une échéance trop proche et effacerait les blocages plus longs du même trajet).
local fin = tonumber(redis.call('ZRANGE', KEYS[2], -1, -1, 'WITHSCORES')[2])
redis.call('PEXPIRE', KEYS[2], fin - maintenant)
return libres - pris - nb
