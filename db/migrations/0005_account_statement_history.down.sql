-- Rollback retains current readings but discards the superseded readings.
-- destructive-ok: remove only the history trigger introduced by 0005.
DROP TRIGGER archive_account_statement_reading;
-- destructive-ok: remove only the archive introduced by 0005.
DROP TABLE account_statement_history;
