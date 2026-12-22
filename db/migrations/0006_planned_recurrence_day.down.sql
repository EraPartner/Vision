-- Rollback of 0006_planned_recurrence_day: drops the remembered day.
-- A payment that stands on a shortened date keeps that day from then on, as before.

ALTER TABLE planned_transactions DROP COLUMN recurrence_day;
