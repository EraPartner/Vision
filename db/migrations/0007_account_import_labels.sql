-- 0007_account_import_labels: what imports call an account besides its own name (ADR-288).
--
-- A bank file names its account by a label and a broker file is matched through
-- accounts.import_identity. Merging accounts deletes the source with both, so the next
-- import created the merged account again. The merge and a rename now store them here.
-- Names and identities lost before this migration cannot be recovered.
CREATE TABLE account_import_labels (
  id INTEGER CONSTRAINT account_import_labels_pkey PRIMARY KEY AUTOINCREMENT,
  account_id INTEGER NOT NULL,
  kind TEXT NOT NULL
    CONSTRAINT account_import_labels_kind__vtype CHECK (kind IN ('bank_label', 'import_identity')),
  label TEXT NOT NULL,
  created_at TIMESTAMPTZ_TEXT NOT NULL DEFAULT (now())
    CONSTRAINT account_import_labels_created_at__vtype CHECK (vision_ts_ok(created_at)),
  CONSTRAINT account_import_labels_account_id_fkey FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

-- One account per label, compared as accounts.name is (uq_accounts_name_norm).
CREATE UNIQUE INDEX uq_account_import_labels_label
  ON account_import_labels (kind, lower(btrim(label)));
CREATE INDEX idx_account_import_labels_account_id ON account_import_labels (account_id);

-- Closing an account used to overwrite in_net_worth with 0, which removed its past from the
-- net worth history. The flag now keeps the user's choice and is_active says that the account
-- is closed, so the accounts closed so far get the default back.
UPDATE accounts SET in_net_worth = 1
 WHERE is_active = 0 AND closed_at IS NOT NULL AND in_net_worth = 0;
