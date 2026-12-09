-- Rollback of 0004_recipient_pattern_reviews: drops the review table.
-- The review flags are lost; patterns keep their text and match as before.

DROP TABLE recipient_pattern_reviews;
