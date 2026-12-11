-- 010: notification_deliveries.status was varchar(20) but its allowed value 'skipped_not_configured' has 22 characters,
-- so recording an unsent e-mail failed. Widen the column (found by the Module 11 tests).
ALTER TABLE notification_deliveries ALTER COLUMN status TYPE varchar(30);
