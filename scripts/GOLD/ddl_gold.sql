-- GOLD: views for Power BI. They hold no data, so there is nothing to load.
CREATE SCHEMA IF NOT EXISTS gold;

DROP VIEW IF EXISTS gold.aircraft_status;
DROP VIEW IF EXISTS gold.daily_summary;
DROP VIEW IF EXISTS gold.maintenance_due;
DROP VIEW IF EXISTS gold.flights;

-- ============================================
-- VIEW 1: gold.flights  (one row per flight)
-- A new flight starts when the callsign changes, or after 4 hours without data.
-- ============================================
CREATE VIEW gold.flights AS
WITH marked AS (
    SELECT *,
        CASE WHEN callsign IS NOT DISTINCT FROM LAG(callsign) OVER w
              AND observed_at - LAG(observed_at) OVER w <= INTERVAL '4 hours'
             THEN 0 ELSE 1 END AS is_new_flight
    FROM silver.aircraft_positions
    WINDOW w AS (PARTITION BY icao24 ORDER BY observed_at)
), numbered AS (
    SELECT *, SUM(is_new_flight) OVER (PARTITION BY icao24 ORDER BY observed_at) AS flight_no
    FROM marked
), with_air_time AS (
    SELECT *, MAX(observed_at) FILTER (WHERE NOT on_ground)
                  OVER (PARTITION BY icao24, flight_no) AS last_in_air_at
    FROM numbered
)
SELECT
    f.icao24,
    f.flight_no,                                    -- 1 = first flight we saw for this plane
    f.callsign,
    COALESCE(r.from_airport, 'Unknown') AS from_airport,
    COALESCE(r.to_airport,   'Unknown') AS to_airport,
    COALESCE(r.service_type, 'Unknown') AS service_type,
    MIN(f.observed_at)    AS first_seen_at,
    MAX(f.observed_at)    AS last_seen_at,
    MAX(f.last_in_air_at) AS last_in_air_at,
    MIN(f.observed_at) FILTER (WHERE f.on_ground AND f.observed_at > f.last_in_air_at) AS landed_at,
    MAX(f.altitude_ft)    AS max_altitude_ft,
    MAX(f.speed_kmh)      AS max_speed_kmh,
    MAX(f.emergency_type) AS emergency_type
FROM with_air_time f
LEFT JOIN silver.routes r ON r.callsign = f.callsign
GROUP BY f.icao24, f.flight_no, f.callsign, r.from_airport, r.to_airport, r.service_type;

-- ============================================
-- VIEW 2: gold.maintenance_due  (one row per inspection)
-- ============================================
CREATE VIEW gold.maintenance_due AS
SELECT
    maintenance_id, icao24, maintenance_type, engineer, inspection_date,
    inspection_result, issues_found, next_maintenance_date,
    next_maintenance_date - CURRENT_DATE AS days_left,       -- negative = overdue
    CASE
        WHEN next_maintenance_date < CURRENT_DATE       THEN 'Overdue'
        WHEN maintenance_status = 'Follow-up Required'  THEN 'Follow-up required'
        WHEN next_maintenance_date <= CURRENT_DATE + 7  THEN 'Due within 7 days'
        ELSE 'OK'
    END AS maintenance_alert,
    is_simulated
FROM silver.maintenance;

-- ============================================
-- VIEW 3: gold.aircraft_status  (one row per plane: the main dashboard view)
-- ============================================
CREATE VIEW gold.aircraft_status AS
WITH flights AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY icao24 ORDER BY flight_no DESC) AS newest
    FROM gold.flights
), latest_position AS (
    SELECT DISTINCT ON (icao24) *
    FROM silver.aircraft_positions
    ORDER BY icao24, observed_at DESC
), maintenance AS (
    SELECT icao24,
           COUNT(*) FILTER (WHERE maintenance_alert = 'Overdue')            AS overdue,
           COUNT(*) FILTER (WHERE maintenance_alert = 'Follow-up required') AS follow_up,
           COUNT(*) FILTER (WHERE maintenance_alert = 'Due within 7 days')  AS due_soon,
           MIN(next_maintenance_date) AS next_maintenance_date
    FROM gold.maintenance_due
    GROUP BY icao24
)
SELECT
    p.icao24,
    a.registration_country,

    -- What is it doing now?
    CASE
        WHEN p.on_ground AND cur.last_in_air_at IS NOT NULL       THEN 'Landed'
        WHEN p.on_ground                                          THEN 'On ground'
        WHEN now() - p.observed_at <= INTERVAL '30 minutes'       THEN 'In air'
        WHEN p.flight_phase = 'Descending' AND p.altitude_ft < 10000 THEN 'Probably landed'
        ELSE 'Signal lost'
    END AS status,
    p.observed_at AS last_seen_at,
    p.flight_phase, p.latitude, p.longitude, p.altitude_ft, p.speed_kmh, p.heading_deg,
    p.emergency_type,

    -- Current (or latest) flight
    cur.callsign      AS current_flight,
    cur.from_airport,
    cur.to_airport,
    cur.landed_at,

    -- Flight before that
    prev.callsign     AS previous_flight,
    prev.from_airport AS previous_from,
    prev.to_airport   AS previous_to,
    prev.last_seen_at AS previous_last_seen_at,

    -- Maintenance (simulated)
    CASE
        WHEN m.overdue   > 0 THEN 'Overdue'
        WHEN m.follow_up > 0 THEN 'Follow-up required'
        WHEN m.due_soon  > 0 THEN 'Due within 7 days'
        WHEN m.icao24 IS NULL THEN 'No records'
        ELSE 'OK'
    END AS maintenance_alert,
    m.next_maintenance_date
FROM latest_position p
JOIN silver.aircraft a  ON a.icao24 = p.icao24
JOIN flights cur        ON cur.icao24 = p.icao24 AND cur.newest = 1
LEFT JOIN flights prev  ON prev.icao24 = p.icao24 AND prev.newest = 2
LEFT JOIN maintenance m ON m.icao24 = p.icao24;

-- ============================================
-- VIEW 4: gold.daily_summary  (one row per day, Riyadh time)
-- ============================================
CREATE VIEW gold.daily_summary AS
SELECT
    (first_seen_at AT TIME ZONE 'Asia/Riyadh')::date  AS flight_date,
    COUNT(*)                                          AS flights,
    COUNT(DISTINCT icao24)                            AS planes,
    COUNT(landed_at)                                  AS landings_seen,
    COUNT(emergency_type)                             AS flights_with_emergency
FROM gold.flights
GROUP BY 1;

-- Check: how many planes have each status?
SELECT status, COUNT(*) AS planes,
       COUNT(previous_flight) AS with_previous_flight,
       COUNT(*) FILTER (WHERE maintenance_alert = 'Overdue') AS maintenance_overdue
FROM gold.aircraft_status
GROUP BY status
ORDER BY planes DESC;
