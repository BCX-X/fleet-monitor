-- SILVER STEP 1: clean aircraft positions
-- Reads bronze.opensky_states, never changes it.

-- 1. Create the table
DROP TABLE IF EXISTS silver.aircraft_positions CASCADE;
CREATE TABLE silver.aircraft_positions (
    icao24            TEXT,          -- which plane
    observed_at       TIMESTAMPTZ,   -- when it was last heard
    callsign          TEXT,          -- which flight
    origin_country    TEXT,
    latitude          NUMERIC(9,6),
    longitude         NUMERIC(9,6),
    altitude_ft       INTEGER,
    speed_kmh         INTEGER,
    vertical_rate_fpm INTEGER,       -- feet per minute: + up, - down
    heading_deg       INTEGER,
    on_ground         BOOLEAN,
    flight_phase      TEXT,
    squawk            TEXT,
    emergency_type    TEXT,          -- empty = no emergency code
    dwh_create_date   TIMESTAMPTZ DEFAULT now(),
    PRIMARY KEY (icao24, observed_at)
);

-- 2. Create the procedure that fills it
CREATE OR REPLACE PROCEDURE silver.load_aircraft_positions()
LANGUAGE plpgsql AS $$
BEGIN
    TRUNCATE TABLE silver.aircraft_positions;

    INSERT INTO silver.aircraft_positions (
        icao24, observed_at, callsign, origin_country, latitude, longitude,
        altitude_ft, speed_kmh, vertical_rate_fpm, heading_deg,
        on_ground, flight_phase, squawk, emergency_type)

    -- Remove repeats: one row per plane per moment
    WITH no_repeats AS (
        SELECT DISTINCT ON (icao24, last_contact)
               *, NULLIF(TRIM(callsign), '') AS clean_callsign
        FROM bronze.opensky_states
        WHERE icao24 IS NOT NULL AND last_contact IS NOT NULL
        ORDER BY icao24, last_contact, ingestion_time
    )
    SELECT
        n.icao24,
        to_timestamp(n.last_contact),
        -- No callsign (often after landing)? Use this plane's last one from the past 24 hours
        COALESCE(n.clean_callsign, (
            SELECT p.clean_callsign
            FROM no_repeats p
            WHERE p.icao24 = n.icao24
              AND p.clean_callsign IS NOT NULL
              AND p.last_contact BETWEEN n.last_contact - 86400 AND n.last_contact
            ORDER BY p.last_contact DESC
            LIMIT 1)),
        n.origin_country,
        n.latitude,
        n.longitude,
        ROUND(n.baro_altitude * 3.28084),       -- metres to feet
        ROUND(n.velocity * 3.6),                -- m/s to km/h
        ROUND(n.vertical_rate * 196.850394),    -- m/s to feet per minute
        ROUND(n.true_track),
        n.on_ground,
        CASE
            WHEN n.on_ground             THEN 'On ground'
            WHEN n.vertical_rate >  1.5  THEN 'Climbing'
            WHEN n.vertical_rate < -1.5  THEN 'Descending'
            WHEN n.vertical_rate IS NULL THEN 'Airborne'
            ELSE 'Level flight'
        END,
        NULLIF(TRIM(n.squawk::text), ''),
        CASE TRIM(n.squawk::text)
            WHEN '7500' THEN 'Unlawful interference'
            WHEN '7600' THEN 'Radio failure'
            WHEN '7700' THEN 'General emergency'
        END
    FROM no_repeats n;
END $$;

-- 3. Fill it
CALL silver.load_aircraft_positions();

-- 4. Check it
SELECT (SELECT COUNT(*) FROM bronze.opensky_states)                    AS bronze_rows,
       (SELECT COUNT(*) FROM silver.aircraft_positions)                AS silver_rows,
       (SELECT COUNT(DISTINCT icao24) FROM silver.aircraft_positions)  AS planes,
       (SELECT MAX(observed_at) FROM silver.aircraft_positions)        AS newest_data;
