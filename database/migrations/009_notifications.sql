-- 009: Notification preferences, announcements, referral reminders (Module 11)

-- E-mail copies of in-app notifications are opt-in. Only notifications created after opting in are e-mailed.
CREATE TABLE user_notification_settings (
  user_id           uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  email_enabled     boolean NOT NULL DEFAULT false,
  email_enabled_at  timestamptz,
  updated_at        timestamptz NOT NULL DEFAULT now()
);

-- One e-mail attempt per notification and channel.
CREATE UNIQUE INDEX notification_deliveries_once_uq ON notification_deliveries (notification_id, channel);

-- Announcements from PESO, delivered as in-app notifications to the chosen audience at the time of sending.
CREATE TABLE announcements (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title            varchar(200) NOT NULL,
  body             text NOT NULL,
  link             varchar(255),
  audience         varchar(20) NOT NULL CHECK (audience IN ('all', 'residents', 'employers', 'training_providers', 'staff')),
  barangay_id      int REFERENCES barangays(id),
  recipient_count  integer NOT NULL DEFAULT 0,
  created_by       uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  CHECK (barangay_id IS NULL OR audience = 'residents')
);
CREATE INDEX announcements_created_idx ON announcements (created_at DESC);

-- A referral left open for a while gets one reminder.
ALTER TABLE referrals ADD COLUMN reminder_sent_at timestamptz;
