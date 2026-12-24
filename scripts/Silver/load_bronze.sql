-- ============================================================
-- SILVER LAYER: all tables and the full load in one file
-- Safe to run again. Bronze data is never changed or deleted.
-- After the first run you only need:  CALL silver.load_silver();
-- ============================================================
CREATE SCHEMA IF NOT EXISTS silver;

-- ============================================================
-- PART 1: TABLES
-- ============================================================

CREATE TABLE IF NOT EXISTS silver.aircraft_positions (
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

CREATE TABLE IF NOT EXISTS silver.aircraft (
    icao24               TEXT PRIMARY KEY,   -- which plane
    registration_country TEXT,
    last_callsign        TEXT,
    callsigns_used       INTEGER,            -- how many different flight numbers it flew
    first_seen_at        TIMESTAMPTZ,
    last_seen_at         TIMESTAMPTZ,
    dwh_create_date      TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS silver.routes (
    callsign          TEXT PRIMARY KEY,      -- which flight
    flight_number     TEXT,
    from_airport      TEXT,
    from_airport_name TEXT,
    to_airport        TEXT,
    to_airport_name   TEXT,
    usual_model       TEXT,                  -- usual plane type, not one exact plane
    service_type      TEXT,                  -- Passenger or Cargo
    match_confidence  TEXT,
    data_source       TEXT,
    dwh_create_date   TIMESTAMPTZ DEFAULT now()
);

-- Simulated maintenance records (not real Saudia data)
CREATE TABLE IF NOT EXISTS bronze.maintenance_demo (
    maintenance_id        TEXT PRIMARY KEY,
    icao24                TEXT,
    engineer              TEXT,
    maintenance_type      TEXT,
    inspection_date       DATE,
    inspection_result     TEXT,
    issues_found          TEXT,
    maintenance_status    TEXT,
    next_maintenance_date DATE,
    ingestion_time        TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS silver.maintenance (
    maintenance_id        TEXT PRIMARY KEY,
    icao24                TEXT NOT NULL,     -- which plane
    engineer              TEXT,
    maintenance_type      TEXT,
    inspection_date       DATE,
    inspection_result     TEXT,
    issues_found          TEXT,              -- empty = no issue
    maintenance_status    TEXT,
    next_maintenance_date DATE,
    is_simulated          BOOLEAN,
    dwh_create_date       TIMESTAMPTZ DEFAULT now()
);

-- ============================================================
-- PART 2: THE FULL LOAD
-- ============================================================
CREATE OR REPLACE PROCEDURE silver.load_silver()
LANGUAGE plpgsql
AS $$
DECLARE
    v_rows INTEGER;
BEGIN
    RAISE NOTICE '========================================';
    RAISE NOTICE 'Loading Silver Layer';
    RAISE NOTICE '========================================';

    -- ---------- 1. aircraft_positions ----------
    RAISE NOTICE 'Loading aircraft_positions...';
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

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '   % rows added.', v_rows;

    -- ---------- 2. aircraft (fleet list) ----------
    RAISE NOTICE 'Loading aircraft (fleet list)...';
    TRUNCATE TABLE silver.aircraft;

    INSERT INTO silver.aircraft (
        icao24, registration_country, last_callsign,
        callsigns_used, first_seen_at, last_seen_at)
    SELECT
        icao24,
        MAX(origin_country),
        (ARRAY_AGG(callsign ORDER BY observed_at DESC)
            FILTER (WHERE callsign IS NOT NULL))[1],   -- the newest callsign
        COUNT(DISTINCT callsign),
        MIN(observed_at),
        MAX(observed_at)
    FROM silver.aircraft_positions
    GROUP BY icao24;                                   -- one row per plane

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '   % rows added.', v_rows;

    -- ---------- 3. routes ----------
    RAISE NOTICE 'Loading routes...';
    TRUNCATE TABLE silver.routes;

    INSERT INTO silver.routes (
        callsign, flight_number, from_airport, from_airport_name,
        to_airport, to_airport_name, usual_model, service_type,
        match_confidence, data_source)
    SELECT DISTINCT ON (UPPER(TRIM(callsign)))         -- remove the 3 repeated flights
        UPPER(TRIM(callsign)),
        UPPER(TRIM(flight_number)),
        UPPER(TRIM(from_airport)),
        TRIM(from_airport_name),
        UPPER(TRIM(to_airport)),
        TRIM(to_airport_name),
        CASE                                           -- fix the two unclear models
            WHEN aircraft_model ILIKE 'Cargo service%'   THEN 'Unknown'
            WHEN aircraft_model LIKE '%787-9 / 787-10%'  THEN 'Boeing 787'
            ELSE TRIM(aircraft_model)
        END,
        CASE                                           -- new column
            WHEN aircraft_model ~* 'freighter|cargo|777F|747F' THEN 'Cargo'
            ELSE 'Passenger'
        END,
        CASE                                           -- clearer word than 'None'
            WHEN TRIM(match_confidence) = 'None' THEN 'Unverified'
            ELSE TRIM(match_confidence)
        END,
        TRIM(data_source)
    FROM bronze.record
    WHERE TRIM(callsign) <> ''
    ORDER BY UPPER(TRIM(callsign)), record_id;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '   % rows added.', v_rows;

    -- ---------- 4. maintenance_demo (simulated, new planes only) ----------
    RAISE NOTICE 'Loading maintenance_demo (simulated, new planes only)...';
    INSERT INTO bronze.maintenance_demo (
        maintenance_id, icao24, engineer, maintenance_type, inspection_date,
        inspection_result, issues_found, maintenance_status, next_maintenance_date)
    WITH numbers AS (       -- a, b, c, d: "random" numbers that never change for the same plane
        SELECT a.icao24, n,
               ('x' || SUBSTR(MD5(a.icao24),              1, 7))::bit(28)::int AS a,
               ('x' || SUBSTR(MD5(a.icao24 || '-b' || n), 1, 7))::bit(28)::int AS b,
               ('x' || SUBSTR(MD5(a.icao24 || '-c' || n), 1, 7))::bit(28)::int AS c,
               ('x' || SUBSTR(MD5(a.icao24 || '-d' || n), 1, 7))::bit(28)::int AS d
        FROM silver.aircraft a
        CROSS JOIN generate_series(1, 3) AS n
        WHERE NOT EXISTS (SELECT 1 FROM bronze.maintenance_demo m WHERE m.icao24 = a.icao24)
    ), typed AS (
        SELECT x.*, t.maintenance_type, t.days_valid
        FROM numbers x
        JOIN (VALUES (0, 'Routine Inspection', 30),
                     (1, 'Avionics Check',     60),
                     (2, 'A Check',            60),
                     (3, 'Engine Inspection',  90),
                     (4, 'B Check',           180)) AS t(type_no, maintenance_type, days_valid)
          ON t.type_no = (x.a + x.n) % 5
    ), dated AS (           -- a few inspections are old enough to be overdue
        SELECT *, CURRENT_DATE - (1 + b % (days_valid * 105 / 100)) AS inspected,
               c % 10 = 0 AS has_issue
        FROM typed
    )
    SELECT
        'MT-' || icao24 || '-' || n,
        icao24,
        (ARRAY['Sami Khalil', 'Abdullah Omar', 'Ahmed Ali', 'Yousef Ibrahim',
               'Omar Hassan', 'Faisal Ahmed', 'Mohammed Saad'])[1 + d % 7],
        maintenance_type,
        inspected,
        CASE WHEN has_issue THEN 'Requires Follow-up' ELSE 'Passed' END,
        CASE WHEN has_issue
             THEN (ARRAY['Minor hydraulic leak', 'Avionics warning', 'Worn brake pads'])[1 + d % 3]
             ELSE 'None' END,
        CASE WHEN has_issue THEN 'Follow-up Required' ELSE 'Completed' END,
        inspected + days_valid
    FROM dated;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '   % rows added.', v_rows;

    -- ---------- 5. maintenance ----------
    RAISE NOTICE 'Loading maintenance...';
    TRUNCATE TABLE silver.maintenance;

    INSERT INTO silver.maintenance (
        maintenance_id, icao24, engineer, maintenance_type, inspection_date,
        inspection_result, issues_found, maintenance_status, next_maintenance_date, is_simulated)
    SELECT
        TRIM(maintenance_id),
        LOWER(TRIM(icao24)),
        TRIM(engineer),
        TRIM(maintenance_type),
        inspection_date,
        TRIM(inspection_result),
        NULLIF(TRIM(issues_found), 'None'),      -- the word 'None' becomes empty
        TRIM(maintenance_status),
        next_maintenance_date,
        TRUE
    FROM bronze.maintenance_demo
    WHERE TRIM(maintenance_id) <> ''             -- skip blank rows
      AND TRIM(icao24) <> '';

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '   % rows added.', v_rows;

    RAISE NOTICE '========================================';
    RAISE NOTICE 'Silver Layer Loaded Successfully';
    RAISE NOTICE '========================================';

EXCEPTION
    WHEN OTHERS THEN
        RAISE EXCEPTION 'Error loading Silver Layer: %', SQLERRM;
END;
$$;

-- The small procedures are no longer needed
DROP PROCEDURE IF EXISTS silver.load_aircraft_positions();
DROP PROCEDURE IF EXISTS silver.load_aircraft();
DROP PROCEDURE IF EXISTS silver.load_routes();
DROP PROCEDURE IF EXISTS bronze.load_maintenance_demo();
DROP PROCEDURE IF EXISTS silver.load_maintenance();

-- ============================================================
-- PART 3: RUN IT AND CHECK
-- ============================================================
CALL silver.load_silver();

SELECT (SELECT COUNT(*) FROM silver.aircraft_positions) AS positions,
       (SELECT COUNT(*) FROM silver.aircraft)           AS planes,
       (SELECT COUNT(*) FROM silver.routes)             AS routes,
       (SELECT COUNT(*) FROM silver.maintenance)        AS inspections;
