-- labs/postgres/decrypt-api-initial-load — a ClickPipes-shaped CDC table holding ciphertext, and the serving table.
-- raw.users stands in for what ClickPipes writes after a Postgres snapshot: 1,000,000 users, 40 properties each.
-- The "ciphertext" is 'v1:' + the plaintext JSON (the mock API strips the prefix); size per row is what matters here.
CREATE DATABASE IF NOT EXISTS raw;
CREATE DATABASE IF NOT EXISTS app;

CREATE TABLE IF NOT EXISTS raw.users
(
    user_id String, tenant_id String, encrypted_user_properties String,
    _peerdb_synced_at DateTime64(9), _peerdb_version UInt64, _peerdb_is_deleted UInt8 DEFAULT 0
)
ENGINE = ReplacingMergeTree(_peerdb_version) ORDER BY user_id;

CREATE TABLE IF NOT EXISTS app.users
(
    user_id String, tenant_id String, user_properties JSON,
    _peerdb_synced_at DateTime64(9), _peerdb_version UInt64, _peerdb_is_deleted UInt8,
    decrypted_at DateTime64(3) DEFAULT now64(3)
)
ENGINE = ReplacingMergeTree(_peerdb_version) ORDER BY user_id;

INSERT INTO raw.users (user_id, tenant_id, encrypted_user_properties, _peerdb_synced_at, _peerdb_version)
SELECT concat('u', toString(number)), concat('t', toString(number % 50)),
       concat('v1:', toJSONString(mapFromArrays(
           arrayMap(i -> concat('prop_', toString(i)), range(1, 41)),
           arrayMap(i -> concat(hex(sipHash64(number, i)), hex(sipHash64(number, i + 100))), range(1, 41))))),
       now64(9), 1
FROM numbers(1000000);
