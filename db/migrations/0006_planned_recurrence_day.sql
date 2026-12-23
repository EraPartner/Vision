-- 0006_planned_recurrence_day: the day of the month a recurring planned payment
-- belongs on, kept while a shorter month has moved its date (ADR-284).
--
-- NULL means the day of planned_date itself. Only days 29 to 31 can be shortened, so
-- no other value is stored. A nullable column without a default rewrites no rows.

ALTER TABLE planned_transactions
  ADD COLUMN recurrence_day INTEGER
    CONSTRAINT planned_transactions_recurrence_day__vtype CHECK (recurrence_day BETWEEN 29 AND 31);
