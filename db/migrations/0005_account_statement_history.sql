-- Archive superseded readings in write order. The current row remains authoritative.
-- No backfill can recover readings overwritten before this migration.
CREATE TABLE account_statement_history (
  id INTEGER CONSTRAINT account_statement_history_pkey PRIMARY KEY AUTOINCREMENT,
  account_id INTEGER NOT NULL,
  currency TEXT NOT NULL
    CONSTRAINT account_statement_history_currency__vtype CHECK (length(currency) <= 3),
  balance DECIMAL_TEXT(18,4) NOT NULL
    CONSTRAINT account_statement_history_balance__vtype CHECK (vision_numeric_ok(balance, 18, 4)),
  balance_date DATE_TEXT NOT NULL
    CONSTRAINT account_statement_history_balance_date__vtype CHECK (vision_date_ok(balance_date)),
  CONSTRAINT account_statement_history_statement_fkey FOREIGN KEY (account_id, currency)
    REFERENCES account_statement_balances(account_id, currency) ON DELETE CASCADE
);

CREATE INDEX idx_account_statement_history_partition
  ON account_statement_history (account_id, currency, id DESC);

CREATE TRIGGER archive_account_statement_reading
AFTER UPDATE OF balance, balance_date ON account_statement_balances
FOR EACH ROW WHEN NEW.balance <> OLD.balance OR NEW.balance_date <> OLD.balance_date
BEGIN
  INSERT INTO account_statement_history (account_id, currency, balance, balance_date)
  VALUES (OLD.account_id, OLD.currency, OLD.balance, OLD.balance_date);
END;
