-- 0008_exact_prices_and_choices (ADR-301).
--
-- 1. Prices may have 12 decimals: a coin at EUR 0.0000035 was stored as 0.000004. Only a price
--    below 1 that 6 decimals cannot hold gets them (vision_price), so every stored price is
--    copied as it is; the next refresh brings the exact quotes. The three tables are rebuilt
--    with their columns in the same order, so the way back gives the same schema. A trade keeps
--    its 6-decimal price_per_unit, because its amount and units are exact and the import
--    journals compare that text.
-- 2. transactions.category_is_none: "no category" as a choice, also for a payee with a default.
-- 3. planned_transactions.loan_installments_before: installments that count as paid without a
--    linked payment, because the user moved the loan's date past them.
-- 4. portfolio_transactions.closes_position: a sale of savings, a bond or property that ends the
--    holding, also at a loss.
-- 5. portfolio_performance_snapshots.net_income: income less costs since the start, which the
--    yearly and monthly returns count (ADR-300).
-- 6. investments.created_by_import_batch_id: the broker import whose review made the holding, so
--    that undoing the import also removes it when nothing else uses it.

-- The rebuilt tables keep their next id, so the id of a deleted row is never given out again.
CREATE TABLE last_ids_copy AS SELECT name, seq FROM sqlite_sequence WHERE name IN ('asset_price_history', 'investments', 'watchlist');

CREATE TABLE asset_price_history_copy AS SELECT * FROM asset_price_history;
-- destructive-ok: asset_price_history is rebuilt below with every row of the copy
DROP TABLE asset_price_history;
CREATE TABLE asset_price_history (
  id INTEGER CONSTRAINT asset_price_history_pkey PRIMARY KEY AUTOINCREMENT,
  investment_id INTEGER NOT NULL,
  price_date DATE_TEXT NOT NULL
    CONSTRAINT asset_price_history_price_date__vtype CHECK (vision_date_ok(price_date)),
  close_price DECIMAL_TEXT(24,12) NOT NULL
    CONSTRAINT asset_price_history_close_price__vtype CHECK (vision_numeric_ok(close_price, 18, 6) OR vision_numeric_ok(close_price, 24, 12)),
  source TEXT NOT NULL DEFAULT 'provider'
    CONSTRAINT asset_price_history_source__vtype CHECK (length(source) <= 50),
  fetched_at TIMESTAMPTZ_TEXT NOT NULL DEFAULT (now())
    CONSTRAINT asset_price_history_fetched_at__vtype CHECK (vision_ts_ok(fetched_at)),
  updated_at TIMESTAMPTZ_TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (now())
    CONSTRAINT asset_price_history_updated_at__vtype CHECK (vision_ts_ok(updated_at)),
  CONSTRAINT fk_aph_investment FOREIGN KEY (investment_id) REFERENCES investments(id) ON DELETE CASCADE
);
INSERT INTO asset_price_history (
  id,
  investment_id,
  price_date,
  close_price,
  source,
  fetched_at,
  updated_at
) SELECT
  id,
  investment_id,
  price_date,
  close_price,
  source,
  fetched_at,
  updated_at
FROM asset_price_history_copy ORDER BY id;
-- destructive-ok: every row is back in asset_price_history
DROP TABLE asset_price_history_copy;
CREATE UNIQUE INDEX uq_asset_price_history_investment_date ON asset_price_history (investment_id, price_date);
CREATE INDEX idx_asset_price_history_date ON asset_price_history (price_date);
CREATE TRIGGER update_asset_price_history_updated_at__insert_not_null
BEFORE INSERT ON asset_price_history FOR EACH ROW
WHEN NEW.updated_at IS NULL
BEGIN
  SELECT RAISE(ABORT, 'vision:23502::null value in column "updated_at" of relation "asset_price_history" violates not-null constraint');
END;
CREATE TRIGGER update_asset_price_history_updated_at
AFTER UPDATE ON asset_price_history FOR EACH ROW
WHEN NEW.updated_at IS NOT now()
BEGIN
  UPDATE asset_price_history SET updated_at = now() WHERE rowid = NEW.rowid;
END;

CREATE TABLE investments_copy AS SELECT * FROM investments;
-- destructive-ok: investments is rebuilt below with every row of the copy
DROP TABLE investments;
CREATE TABLE investments (
  id INTEGER CONSTRAINT investments_pkey PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL
    CONSTRAINT investments_name__vtype CHECK (length(name) <= 200),
  symbol TEXT
    CONSTRAINT investments_symbol__vtype CHECK (length(symbol) <= 20),
  asset_class TEXT NOT NULL
    CONSTRAINT investments_asset_class__vtype CHECK (asset_class IN ('stock', 'etf', 'crypto', 'metals', 'real_estate', 'savings', 'bond')),
  currency TEXT NOT NULL DEFAULT 'EUR'
    CONSTRAINT investments_currency__vtype CHECK (length(currency) <= 10),
  current_price DECIMAL_TEXT(24,12)
    CONSTRAINT investments_current_price__vtype CHECK (vision_numeric_ok(current_price, 18, 6) OR vision_numeric_ok(current_price, 24, 12)),
  interest_rate DECIMAL_TEXT(8,4)
    CONSTRAINT investments_interest_rate__vtype CHECK (vision_numeric_ok(interest_rate, 8, 4)),
  maturity_date DATE_TEXT
    CONSTRAINT investments_maturity_date__vtype CHECK (vision_date_ok(maturity_date)),
  location TEXT
    CONSTRAINT investments_location__vtype CHECK (length(location) <= 300),
  municipality TEXT
    CONSTRAINT investments_municipality__vtype CHECK (length(municipality) <= 200),
  cadastral_income DECIMAL_TEXT(12,2)
    CONSTRAINT investments_cadastral_income__vtype CHECK (vision_numeric_ok(cadastral_income, 12, 2)),
  municipality_tax_rate DECIMAL_TEXT(8,4)
    CONSTRAINT investments_municipality_tax_rate__vtype CHECK (vision_numeric_ok(municipality_tax_rate, 8, 4)),
  notes TEXT,
  is_active BOOLEAN NOT NULL DEFAULT 1
    CONSTRAINT investments_is_active__vtype CHECK (is_active IN (0, 1)),
  price_provider TEXT NOT NULL DEFAULT 'manual'
    CONSTRAINT investments_price_provider__vtype CHECK (price_provider IN ('manual', 'binance', 'yahoo', 'custom', 'kinesis')),
  price_provider_id TEXT
    CONSTRAINT investments_price_provider_id__vtype CHECK (length(price_provider_id) <= 200),
  price_provider_url TEXT
    CONSTRAINT investments_price_provider_url__vtype CHECK (length(price_provider_url) <= 500),
  price_provider_latest_url TEXT
    CONSTRAINT investments_price_provider_latest_url__vtype CHECK (length(price_provider_latest_url) <= 500),
  price_provider_latest_path TEXT
    CONSTRAINT investments_price_provider_latest_path__vtype CHECK (length(price_provider_latest_path) <= 300),
  price_provider_history_url TEXT
    CONSTRAINT investments_price_provider_history_url__vtype CHECK (length(price_provider_history_url) <= 500),
  price_provider_history_path TEXT
    CONSTRAINT investments_price_provider_history_path__vtype CHECK (length(price_provider_history_path) <= 300),
  price_provider_history_ts_path TEXT
    CONSTRAINT investments_price_provider_history_ts_path__vtype CHECK (length(price_provider_history_ts_path) <= 300),
  price_provider_history_price_path TEXT
    CONSTRAINT investments_price_provider_history_price_path__vtype CHECK (length(price_provider_history_price_path) <= 300),
  price_updated_at TIMESTAMPTZ_TEXT
    CONSTRAINT investments_price_updated_at__vtype CHECK (vision_ts_ok(price_updated_at)),
  created_at TIMESTAMPTZ_TEXT NOT NULL DEFAULT (now())
    CONSTRAINT investments_created_at__vtype CHECK (vision_ts_ok(created_at)),
  updated_at TIMESTAMPTZ_TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (now())
    CONSTRAINT investments_updated_at__vtype CHECK (vision_ts_ok(updated_at))
);
INSERT INTO investments (
  id,
  name,
  symbol,
  asset_class,
  currency,
  current_price,
  interest_rate,
  maturity_date,
  location,
  municipality,
  cadastral_income,
  municipality_tax_rate,
  notes,
  is_active,
  price_provider,
  price_provider_id,
  price_provider_url,
  price_provider_latest_url,
  price_provider_latest_path,
  price_provider_history_url,
  price_provider_history_path,
  price_provider_history_ts_path,
  price_provider_history_price_path,
  price_updated_at,
  created_at,
  updated_at
) SELECT
  id,
  name,
  symbol,
  asset_class,
  currency,
  current_price,
  interest_rate,
  maturity_date,
  location,
  municipality,
  cadastral_income,
  municipality_tax_rate,
  notes,
  is_active,
  price_provider,
  price_provider_id,
  price_provider_url,
  price_provider_latest_url,
  price_provider_latest_path,
  price_provider_history_url,
  price_provider_history_path,
  price_provider_history_ts_path,
  price_provider_history_price_path,
  price_updated_at,
  created_at,
  updated_at
FROM investments_copy ORDER BY id;
-- destructive-ok: every row is back in investments
DROP TABLE investments_copy;
CREATE INDEX idx_investments_asset_class ON investments (asset_class);
CREATE INDEX idx_investments_is_active ON investments (is_active);
CREATE TRIGGER update_investments_updated_at__insert_not_null
BEFORE INSERT ON investments FOR EACH ROW
WHEN NEW.updated_at IS NULL
BEGIN
  SELECT RAISE(ABORT, 'vision:23502::null value in column "updated_at" of relation "investments" violates not-null constraint');
END;
CREATE TRIGGER update_investments_updated_at
AFTER UPDATE ON investments FOR EACH ROW
WHEN NEW.updated_at IS NOT now()
BEGIN
  UPDATE investments SET updated_at = now() WHERE rowid = NEW.rowid;
END;

CREATE TABLE watchlist_copy AS SELECT * FROM watchlist;
-- destructive-ok: watchlist is rebuilt below with every row of the copy
DROP TABLE watchlist;
CREATE TABLE watchlist (
  id INTEGER CONSTRAINT watchlist_pkey PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL
    CONSTRAINT watchlist_name__vtype CHECK (length(name) <= 200),
  symbol TEXT
    CONSTRAINT watchlist_symbol__vtype CHECK (length(symbol) <= 20),
  asset_class TEXT NOT NULL
    CONSTRAINT watchlist_asset_class__vtype CHECK (asset_class IN ('stock', 'etf', 'crypto', 'metals', 'real_estate', 'savings', 'bond')),
  target_price DECIMAL_TEXT(24,12) NOT NULL
    CONSTRAINT watchlist_target_price__vtype CHECK (vision_numeric_ok(target_price, 18, 6) OR vision_numeric_ok(target_price, 24, 12)),
  currency TEXT NOT NULL DEFAULT 'EUR'
    CONSTRAINT watchlist_currency__vtype CHECK (length(currency) <= 10),
  notes TEXT,
  price_provider_id TEXT
    CONSTRAINT watchlist_price_provider_id__vtype CHECK (length(price_provider_id) <= 200),
  created_at TIMESTAMPTZ_TEXT NOT NULL DEFAULT (now())
    CONSTRAINT watchlist_created_at__vtype CHECK (vision_ts_ok(created_at)),
  updated_at TIMESTAMPTZ_TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (now())
    CONSTRAINT watchlist_updated_at__vtype CHECK (vision_ts_ok(updated_at)),
  added_price DECIMAL_TEXT(24,12)
    CONSTRAINT watchlist_added_price__vtype CHECK (vision_numeric_ok(added_price, 18, 6) OR vision_numeric_ok(added_price, 24, 12))
);
INSERT INTO watchlist (
  id,
  name,
  symbol,
  asset_class,
  target_price,
  currency,
  notes,
  price_provider_id,
  created_at,
  updated_at,
  added_price
) SELECT
  id,
  name,
  symbol,
  asset_class,
  target_price,
  currency,
  notes,
  price_provider_id,
  created_at,
  updated_at,
  added_price
FROM watchlist_copy ORDER BY id;
-- destructive-ok: every row is back in watchlist
DROP TABLE watchlist_copy;
CREATE INDEX idx_watchlist_asset_class ON watchlist (asset_class);
CREATE TRIGGER update_watchlist_updated_at__insert_not_null
BEFORE INSERT ON watchlist FOR EACH ROW
WHEN NEW.updated_at IS NULL
BEGIN
  SELECT RAISE(ABORT, 'vision:23502::null value in column "updated_at" of relation "watchlist" violates not-null constraint');
END;
CREATE TRIGGER update_watchlist_updated_at
AFTER UPDATE ON watchlist FOR EACH ROW
WHEN NEW.updated_at IS NOT now()
BEGIN
  UPDATE watchlist SET updated_at = now() WHERE rowid = NEW.rowid;
END;

DELETE FROM sqlite_sequence WHERE name IN ('asset_price_history', 'investments', 'watchlist');
INSERT INTO sqlite_sequence (name, seq) SELECT name, seq FROM last_ids_copy;
-- destructive-ok: the last ids are back in sqlite_sequence
DROP TABLE last_ids_copy;

ALTER TABLE investments ADD COLUMN created_by_import_batch_id BIGINT
  CONSTRAINT investments_created_by_import_batch_id_fkey REFERENCES portfolio_import_batches(id) ON DELETE SET NULL;
CREATE INDEX idx_investments_created_by_import_batch_id ON investments (created_by_import_batch_id);

ALTER TABLE transactions ADD COLUMN category_is_none BOOLEAN NOT NULL DEFAULT 0
  CONSTRAINT transactions_category_is_none__vtype CHECK (category_is_none IN (0, 1));

ALTER TABLE planned_transactions ADD COLUMN loan_installments_before INTEGER NOT NULL DEFAULT 0
  CONSTRAINT planned_transactions_loan_installments_before CHECK (loan_installments_before >= 0);

ALTER TABLE portfolio_transactions ADD COLUMN closes_position BOOLEAN NOT NULL DEFAULT 0
  CONSTRAINT portfolio_transactions_closes_position__vtype CHECK (closes_position IN (0, 1));

ALTER TABLE portfolio_performance_snapshots ADD COLUMN net_income DECIMAL_TEXT(18,6) NOT NULL DEFAULT '0.000000'
  CONSTRAINT portfolio_performance_snapshots_net_income__vtype CHECK (vision_numeric_ok(net_income, 18, 6));
