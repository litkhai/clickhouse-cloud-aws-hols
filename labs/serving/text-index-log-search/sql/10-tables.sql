CREATE DATABASE IF NOT EXISTS ti_lab;

CREATE TABLE ti_lab.logs_plain
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts);

CREATE TABLE ti_lab.logs_text
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String,
    INDEX idx_message message TYPE text(tokenizer = splitByNonAlpha)
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts);
