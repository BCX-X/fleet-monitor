-- SILVER STEP 2: the fleet list and the flight routes
-- Run silver_aircraft_positions.sql before this one.

-- ============================================
-- TABLE 1: silver.aircraft  (one row per plane)
-- ============================================
DROP TABLE IF EXISTS silver.aircraft CASCADE;
CREATE TABLE silver.aircraft (
    icao24               TEXT PRIMARY KEY,   -- which plane
    registration_country TEXT,
    last_callsign        TEXT,
    callsigns_used       INTEGER,            -- how many different flight numbers it flew
    first_seen_at        TIMESTAMPTZ,
    last_seen_at         TIMESTAMPTZ,
    dwh_create_date      TIMESTAMPTZ DEFAULT now()
);

CREATE OR REPLACE PROCEDURE silver.load_aircraft()
LANGUAGE plpgsql AS $$
BEGIN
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
END $$;

-- ============================================
-- TABLE 2: silver.routes  (one row per flight number)
-- ============================================
DROP TABLE IF EXISTS silver.routes CASCADE;
CREATE TABLE silver.routes (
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

CREATE OR REPLACE PROCEDURE silver.load_routes()
LANGUAGE plpgsql AS $$
BEGIN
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
END $$;

-- ============================================
-- Fill both tables and check them
-- ============================================
CALL silver.load_aircraft();
CALL silver.load_routes();

SELECT (SELECT COUNT(*) FROM silver.aircraft)                             AS planes,
       (SELECT COUNT(*) FROM silver.aircraft WHERE callsigns_used > 1)    AS planes_with_many_flights,
       (SELECT COUNT(*) FROM silver.routes)                               AS routes,
       (SELECT COUNT(*) FROM silver.routes WHERE service_type = 'Cargo')  AS cargo_routes,
       (SELECT COUNT(*) FROM silver.aircraft a
         JOIN silver.routes r ON r.callsign = a.last_callsign)            AS planes_with_a_route;
