-- Rollback of 0007_account_import_labels: imports know an account by its own name only again.

-- Older builds read a closed account's exclusion from in_net_worth.
UPDATE accounts SET in_net_worth = 0
 WHERE is_active = 0 AND closed_at IS NOT NULL AND in_net_worth = 1;

-- destructive-ok: remove only the table introduced by 0007.
DROP TABLE account_import_labels;
