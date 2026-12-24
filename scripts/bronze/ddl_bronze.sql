/*
======================================================================
DDL script: create the bronze tables
======================================================================
Purpose:
    Creates the raw tables in the bronze schema.

    Safe to run again: a table that already exists is not changed,
    and no data is deleted.

Run first:
    scripts/init_database.sql
======================================================================
*/

-- ============================================
-- Live aircraft positions, filled by final.py
-- ============================================
CREATE TABLE IF NOT EXISTS bronze.opensky_states (
    callsign        VARCHAR(20),
    icao24          VARCHAR(20),
    latitude        DECIMAL(9,6),
    longitude       DECIMAL(9,6),
    origin_country  TEXT,
    last_contact    BIGINT,           -- Unix seconds
    time_position   BIGINT,           -- Unix seconds
    geo_altitude    DECIMAL(10,2),    -- metres
    position_source INTEGER,
    category        INTEGER,
    squawk          VARCHAR(10),
    spi             BOOLEAN,
    true_track      DECIMAL(6,2),     -- degrees from north
    baro_altitude   DECIMAL(10,2),    -- metres
    velocity        DECIMAL(10,2),    -- metres per second
    vertical_rate   DECIMAL(10,2),    -- metres per second
    on_ground       BOOLEAN,
    ingestion_time  TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ============================================
-- Inspections, from maintenance.csv (simulated)
-- ============================================
CREATE TABLE IF NOT EXISTS bronze.maintenance (
    maintenance_id        VARCHAR(20),
    callsign              VARCHAR(20),
    engineer              TEXT,
    maintenance_type      TEXT,
    inspection_date       DATE,
    inspection_result     TEXT,
    issues_found          TEXT,
    maintenance_status    TEXT,
    next_maintenance_date DATE,
    ingestion_time        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================
-- Flight routes, from record.csv
-- ============================================
CREATE TABLE IF NOT EXISTS bronze.record (
    record_id             INTEGER,
    type                  TEXT,
    callsign              VARCHAR(20),
    flight_number         VARCHAR(20),
    icao24                VARCHAR(20),
    registration          VARCHAR(20),
    from_airport          VARCHAR(10),
    from_airport_name     TEXT,
    to_airport            VARCHAR(10),
    to_airport_name       TEXT,
    aircraft_model        TEXT,
    aircraft_type_code    TEXT,
    iata_config_code      TEXT,
    engine                TEXT,
    engine_count          TEXT,
    seat_capacity         TEXT,
    configuration_name    TEXT,
    config_business_seats TEXT,
    config_economy_seats  TEXT,
    config_first_seats    TEXT,
    match_confidence      TEXT,
    data_source           TEXT,
    ingestion_time        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================
-- Simulated inspections for each real plane,
-- filled by silver.load_silver()
-- ============================================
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
    ingestion_time        TIMESTAMPTZ DEFAULT NOW()
);
