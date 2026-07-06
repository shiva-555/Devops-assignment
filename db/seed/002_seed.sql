-- Seed data: 5 organizations, several cities, multiple statuses,
-- 150 bookings, and events for roughly half of them.

DO $$
DECLARE
    orgs   UUID[] := ARRAY[
        gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
        gen_random_uuid(), gen_random_uuid()
    ];
    cities TEXT[]   := ARRAY['delhi', 'mumbai', 'bengaluru', 'pune', 'kolhapur', 'hyderabad'];
    statuses TEXT[] := ARRAY['confirmed', 'cancelled', 'completed', 'pending'];
    booking_id UUID;
    i INT;
    days_back INT;
BEGIN
    FOR i IN 1..150 LOOP
        booking_id := gen_random_uuid();
        days_back  := (random() * 90)::INT; -- spread across the last ~90 days

        INSERT INTO hotel_bookings (
            id, org_id, hotel_id, city, checkin_date, checkout_date,
            amount, status, created_at
        ) VALUES (
            booking_id,
            orgs[1 + (random() * (array_length(orgs, 1) - 1))::INT],
            'HTL-' || lpad((random() * 999)::INT::TEXT, 3, '0'),
            cities[1 + (random() * (array_length(cities, 1) - 1))::INT],
            (CURRENT_DATE - days_back),
            (CURRENT_DATE - days_back + (1 + (random() * 4)::INT)),
            round((1500 + random() * 18000)::NUMERIC, 2),
            statuses[1 + (random() * (array_length(statuses, 1) - 1))::INT],
            now() - (days_back || ' days')::INTERVAL
        );

        -- Give roughly half the bookings a couple of lifecycle events
        IF random() < 0.5 THEN
            INSERT INTO booking_events (booking_id, event_type, payload, created_at)
            VALUES (
                booking_id,
                'booking_created',
                jsonb_build_object('source', 'seed_script'),
                now() - (days_back || ' days')::INTERVAL
            );

            IF random() < 0.5 THEN
                INSERT INTO booking_events (booking_id, event_type, payload, created_at)
                VALUES (
                    booking_id,
                    'payment_confirmed',
                    jsonb_build_object('method', 'card'),
                    now() - (days_back || ' days')::INTERVAL + INTERVAL '1 hour'
                );
            END IF;
        END IF;
    END LOOP;
END $$;

-- Refresh planner statistics for the new data so EXPLAIN reflects reality.
ANALYZE hotel_bookings;
ANALYZE booking_events;
