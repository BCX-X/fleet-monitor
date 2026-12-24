# Data catalog for the gold layer

## Overview
The gold layer holds the business-ready data for tracking Saudia aircraft. It has 4 **views**, which always read the newest silver data, so nothing needs to be loaded.

`aircraft_status` is in the middle. It joins to `flights` and `maintenance_due` by `icao24`, one to many. `daily_summary` stands alone.

---

### 1. **gold.aircraft_status**
- **Purpose:** Shows what each plane is doing now, its previous flight and its maintenance alert. This is the main view.
- **One row is:** One plane. Unique by `icao24`.
- **Columns:**

| Column name             | Data type    | Description |
|-------------------------|--------------|-------------|
| icao24                  | TEXT         | Code that identifies one plane (e.g., '7114c6'). Links to `flights` and `maintenance_due`. |
| registration_country    | TEXT         | Country where the plane is registered (e.g., 'Saudi Arabia', 'Malta'). |
| status                  | TEXT         | What the plane is doing now (e.g., 'In air', 'Landed'). See the status values below. |
| last_seen_at            | TIMESTAMPTZ  | Date and time when OpenSky last heard from the plane. |
| flight_phase            | TEXT         | Movement at the last contact: 'Climbing', 'Descending', 'Level flight', 'Airborne' or 'On ground'. |
| latitude                | NUMERIC(9,6) | Last known latitude, in degrees. Empty when no position was received. |
| longitude               | NUMERIC(9,6) | Last known longitude, in degrees. Empty when no position was received. |
| altitude_ft             | INTEGER      | Barometric altitude at the last contact, in feet (e.g., 34000). Often empty on the ground. |
| speed_kmh               | INTEGER      | Ground speed at the last contact, in km/h (e.g., 890). |
| heading_deg             | INTEGER      | Direction of travel in degrees, clockwise from north (e.g., 90 is east). |
| emergency_type          | TEXT         | Meaning of the emergency code sent: 'Unlawful interference' (7500), 'Radio failure' (7600) or 'General emergency' (7700). Empty when there is none. |
| current_flight          | TEXT         | Callsign of the current or latest flight (e.g., 'SVA275'). |
| from_airport            | TEXT         | Departure airport code of that flight (e.g., 'JED'), or 'Unknown'. |
| to_airport              | TEXT         | Arrival airport code of that flight (e.g., 'IST'), or 'Unknown'. |
| landed_at               | TIMESTAMPTZ  | When the plane was first seen on the ground after flying. Empty if no landing was seen. |
| previous_flight         | TEXT         | Callsign of the flight before the current one. Empty if none was seen. |
| previous_from           | TEXT         | Departure airport code of the previous flight, or 'Unknown'. |
| previous_to             | TEXT         | Arrival airport code of the previous flight, or 'Unknown'. |
| previous_last_seen_at   | TIMESTAMPTZ  | Date and time when the previous flight was last seen. |
| maintenance_alert       | TEXT         | Most urgent maintenance alert for the plane, or 'No records'. See the alert values below. Based on simulated data. |
| next_maintenance_date   | DATE         | Earliest next maintenance date for the plane (YYYY-MM-DD). Simulated. |

---

### 2. **gold.flights**
- **Purpose:** Lists every flight seen for each plane, with its route and landing time.
- **One row is:** One flight. Unique by `icao24` and `flight_no` together.
- **Columns:**

| Column name       | Data type    | Description |
|-------------------|--------------|-------------|
| icao24            | TEXT         | Code of the plane that made the flight. Links to `aircraft_status`. |
| flight_no         | BIGINT       | Order of the flight for that plane: 1 is the first one we saw. This is not the airline's flight number. |
| callsign          | TEXT         | Callsign used on the flight (e.g., 'SVA275'). |
| from_airport      | TEXT         | Departure airport code (e.g., 'JED'), or 'Unknown'. |
| to_airport        | TEXT         | Arrival airport code (e.g., 'IST'), or 'Unknown'. |
| service_type      | TEXT         | Type of service: 'Passenger', 'Cargo' or 'Unknown'. |
| first_seen_at     | TIMESTAMPTZ  | When the flight was first seen. This is not the exact departure time. |
| last_seen_at      | TIMESTAMPTZ  | When the flight was last seen. |
| last_in_air_at    | TIMESTAMPTZ  | When the plane was last seen in the air on this flight. |
| landed_at         | TIMESTAMPTZ  | When the plane was first seen on the ground after flying. Empty if no landing was seen. |
| max_altitude_ft   | INTEGER      | Highest altitude seen on the flight, in feet. |
| max_speed_kmh     | INTEGER      | Highest ground speed seen on the flight, in km/h. |
| emergency_type    | TEXT         | Emergency code meaning seen during the flight. Empty when there was none. |

---

### 3. **gold.maintenance_due**
- **Purpose:** Lists each inspection and shows whether the next one is overdue or due soon. **All records are simulated.**
- **One row is:** One inspection. Unique by `maintenance_id`.
- **Columns:**

| Column name             | Data type    | Description |
|-------------------------|--------------|-------------|
| maintenance_id          | TEXT         | Code that identifies the inspection (e.g., 'MT-7114c6-1'). |
| icao24                  | TEXT         | Code of the plane that was inspected. Links to `aircraft_status`. |
| maintenance_type        | TEXT         | Type of inspection: 'Routine Inspection', 'Avionics Check', 'A Check', 'B Check' or 'Engine Inspection'. |
| engineer                | TEXT         | Name of the engineer (invented). |
| inspection_date         | DATE         | Date of the inspection (YYYY-MM-DD). |
| inspection_result       | TEXT         | Result: 'Passed' or 'Requires Follow-up'. |
| issues_found            | TEXT         | Problem found (e.g., 'Worn brake pads'). Empty when there was none. |
| next_maintenance_date   | DATE         | Date when the next inspection is due (YYYY-MM-DD). |
| days_left               | INTEGER      | Days until the next inspection. A negative number means overdue (e.g., -3). |
| maintenance_alert       | TEXT         | How urgent it is. See the alert values below. |
| is_simulated            | BOOLEAN      | TRUE when the record is simulated. Currently TRUE for every row. |

---

### 4. **gold.daily_summary**
- **Purpose:** Counts flights, planes and landings for each day.
- **One row is:** One day, in Riyadh time. Unique by `flight_date`.
- **Columns:**

| Column name              | Data type    | Description |
|--------------------------|--------------|-------------|
| flight_date              | DATE         | Day when the flights were first seen (YYYY-MM-DD). |
| flights                  | BIGINT       | Number of flights first seen that day. |
| planes                   | BIGINT       | Number of different planes with a flight that day. |
| landings_seen            | BIGINT       | Number of those flights with a landing seen. |
| flights_with_emergency   | BIGINT       | Number of those flights that sent an emergency code. |

---

## Value lists

### `status`

| Value | Meaning |
|-------|---------|
| In air | Seen flying in the last 30 minutes |
| Landed | Seen flying, then seen on the ground |
| On ground | On the ground, with no flying seen before it on this flight |
| Probably landed | Last seen descending below 10,000 ft, then not heard for over 30 minutes |
| Signal lost | Last seen flying and not heard for over 30 minutes. This does not mean a problem. |

### `maintenance_alert`

From most to least urgent:

| Value | Meaning |
|-------|---------|
| Overdue | The next maintenance date has passed |
| Follow-up required | The last inspection found an issue |
| Due within 7 days | The next maintenance is today or in the next 7 days |
| OK | Nothing to do now |

## Good to know
- **Flights are estimated.** A new flight starts when the callsign changes or after 4 hours without data.
- **Routes are known for only 14 flight numbers.** The others show 'Unknown'.
- **Times include a time zone** and appear in the time zone of your PostgreSQL session.
