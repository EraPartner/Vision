-- 0004_recipient_pattern_reviews: which stored recipient match patterns may match
-- differently since the native app moved from JavaScriptCore's RegExp to Swift Regex
-- (ADR-277 phase 6).
--
-- A pattern without a row has not been checked by the Swift engine. At database start
-- the native backend re-compiles each unchecked pattern and matches it against the raw
-- names it assigned in past imports (import_staging_rows.recipient_raw), then records
-- needs_review = 1 when it fails to compile or misses one of those names, else 0.
-- Editing the pattern's text, kind or case flag records 0. Pattern text is never
-- rewritten. The flag lives in its own table so that recording it does not fire the
-- patterns' updated_at trigger. A new table rewrites no rows.

CREATE TABLE recipient_pattern_reviews (
  pattern_id INTEGER CONSTRAINT recipient_pattern_reviews_pkey PRIMARY KEY,
  needs_review BOOLEAN NOT NULL
    CONSTRAINT recipient_pattern_reviews_needs_review__vtype CHECK (needs_review IN (0, 1)),
  checked_at TIMESTAMPTZ_TEXT NOT NULL DEFAULT (now())
    CONSTRAINT recipient_pattern_reviews_checked_at__vtype CHECK (vision_ts_ok(checked_at)),
  CONSTRAINT recipient_pattern_reviews_pattern_id_fkey FOREIGN KEY (pattern_id)
    REFERENCES recipient_match_patterns(id) ON DELETE CASCADE
);
