-- Source MergeTree table: 3 KST days (2026-12-14 .. 2026-12-16 KST), one row every 2 s,
-- messages carry a fake resident number (rrn=) and phone number to be removed on export.
CREATE DATABASE IF NOT EXISTS src;
CREATE TABLE src.app_log
(
  ts      DateTime64(3, 'UTC'),
  service LowCardinality(String),
  level   LowCardinality(String),
  message String
)
ENGINE = MergeTree PARTITION BY toDate(ts, 'Asia/Seoul') ORDER BY (service, ts);

INSERT INTO src.app_log
SELECT toDateTime64('2026-12-13 15:00:00', 3, 'UTC') + number * 2,
       ['batch-a', 'core', 'gateway'][number % 3 + 1],
       ['INFO', 'WARN', 'ERROR'][(number % 10 = 0) + (number % 97 = 0) + 1],
       concat('req=', toString(number), ' user=', toString(number % 5000),
              ' rrn=', leftPad(toString(number % 1000000), 6, '0'), '-', leftPad(toString(number % 9999999), 7, '0'),
              ' phone=010-', leftPad(toString(number % 10000), 4, '0'), '-', leftPad(toString(number % 7777), 4, '0'),
              ' 처리 완료')
FROM numbers(129600);
