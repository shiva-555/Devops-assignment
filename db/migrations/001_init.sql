-- Enable UUID generation
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS hotel_bookings (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id        UUID NOT NULL,
    hotel_id      VARCHAR(100) NOT NULL,
    city          VARCHAR(100) NOT NULL,
    checkin_date  DATE NOT NULL,
    checkout_date DATE NOT NULL,
    amount        NUMERIC(12,2) NOT NULL,
    status        VARCHAR(50) NOT NULL,
    created_at    TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS booking_events (
    id          BIGSERIAL PRIMARY KEY,
    booking_id  UUID NOT NULL REFERENCES hotel_bookings(id),
    event_type  VARCHAR(100) NOT NULL,
    payload     JSONB,
    created_at  TIMESTAMP NOT NULL DEFAULT now()
);

-- ============================================================
-- Query being optimized:
--
--   SELECT org_id, status, COUNT(*), SUM(amount)
--   FROM hotel_bookings
--   WHERE city = 'delhi'
--     AND created_at >= NOW() - INTERVAL '30 days'
--   GROUP BY org_id, status;
--
-- Without an index, Postgres has to sequentially scan every row in
-- hotel_bookings just to find the small subset matching city='delhi'
-- from the last 30 days, then aggregate.
--
-- Index choice: a composite B-tree index on (city, created_at), with
-- org_id, status, and amount added as INCLUDE columns.
--   - city is first because it's an equality filter (most selective,
--     narrows the search fastest).
--   - created_at is second because it's a range filter, and range
--     filters must come after equality columns in a B-tree for the
--     index to be used efficiently for both conditions.
--   - org_id, status, amount are added via INCLUDE (not part of the
--     search key) so Postgres can satisfy the whole SELECT list from
--     the index alone (an index-only scan), without touching the
--     heap/table at all.
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_hotel_bookings_city_created_at
    ON hotel_bookings (city, created_at)
    INCLUDE (org_id, status, amount);

-- Booking events are always looked up by booking_id, so index the FK.
CREATE INDEX IF NOT EXISTS idx_booking_events_booking_id
    ON booking_events (booking_id);
