# Gets live Saudia planes from OpenSky and saves them in PostgreSQL.

import os
import time

import psycopg2
from dotenv import load_dotenv
from opensky_api import OpenSkyApi, TokenManager


# ---------- 1. SETTINGS ----------

folder = os.path.dirname(os.path.abspath(__file__))
load_dotenv(os.path.join(folder, ".env"))              # reads your password from .env
login_file = os.path.join(folder, "credentials.json")  # your OpenSky login (optional)

if os.path.exists(login_file):
    api = OpenSkyApi(token_manager=TokenManager.from_json_file(login_file))
    wait_seconds = 90         # with an account: every 90 seconds
else:
    api = OpenSkyApi()
    wait_seconds = 900        # without an account: every 15 minutes


# ---------- 2. FUNCTIONS ----------

def connect():
    """Open a connection to the database."""
    return psycopg2.connect(
        host="localhost",
        port="5432",
        dbname="Aircraft dashboard",
        user="postgres",
        password=os.getenv("DB_PASSWORD"),
    )


def get_known_planes():
    """Return every plane we already saved, and when it was last heard."""
    conn = connect()
    cursor = conn.cursor()
    cursor.execute("SELECT icao24, MAX(last_contact) FROM bronze.opensky_states GROUP BY icao24")
    planes = dict(cursor.fetchall())       # example: {"7114c6": 1789221374}
    conn.close()
    return planes


def should_save(plane, known_planes):
    """Decide if we want to save this plane."""
    callsign = (plane.callsign or "").strip()

    # Rule 1: it must be Saudia. A plane we know can lose its callsign after landing.
    is_saudia = callsign.startswith("SVA")
    is_known_plane = callsign == "" and plane.icao24 in known_planes
    if not is_saudia and not is_known_plane:
        return False

    # Rule 2: it must be new, not something we already saved.
    last_time = known_planes.get(plane.icao24) or 0
    return plane.last_contact > last_time


def save_planes(planes):
    """Insert the planes into the bronze table."""
    conn = connect()
    cursor = conn.cursor()
    for p in planes:
        cursor.execute(
            """
            INSERT INTO bronze.opensky_states (
                callsign, icao24, latitude, longitude, origin_country,
                last_contact, time_position, geo_altitude, position_source,
                category, squawk, spi, true_track, baro_altitude,
                velocity, vertical_rate, on_ground
            )
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            """,
            (
                (p.callsign or "").strip(), p.icao24, p.latitude, p.longitude, p.origin_country,
                p.last_contact, p.time_position, p.geo_altitude, p.position_source,
                p.category, p.squawk, p.spi, p.true_track, p.baro_altitude,
                p.velocity, p.vertical_rate, p.on_ground,
            ),
        )
    conn.commit()                          # save everything
    conn.close()


def refresh_silver():
    """Clean the new rows, so the dashboard has the newest data."""
    conn = connect()
    cursor = conn.cursor()
    cursor.execute("CALL silver.load_silver()")
    conn.commit()
    conn.close()


# ---------- 3. START ----------

known_planes = get_known_planes()
print("Connected. Planes we already know:", len(known_planes))
print("Checking every", wait_seconds, "seconds. Press Ctrl+C to stop.")

while True:
    now = time.strftime("%H:%M:%S")

    try:
        result = api.get_states()          # ask OpenSky for new data

        if result is None:
            print(now, "OpenSky gave no data. Will try again.")
        else:
            new_planes = [p for p in result.states if should_save(p, known_planes)]
            save_planes(new_planes)

            for p in new_planes:           # remember what we saved
                known_planes[p.icao24] = p.last_contact

            print(now, "New rows saved:", len(new_planes))
            refresh_silver()

    except Exception as error:             # if something fails, show it and keep going
        print(now, "Error:", error)

    time.sleep(wait_seconds)
