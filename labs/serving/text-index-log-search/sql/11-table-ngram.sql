CREATE TABLE ti_lab.logs_ngram
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String,
    INDEX idx_message message TYPE text(tokenizer = ngrams(3))
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts)
