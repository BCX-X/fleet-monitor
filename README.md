# Fleet monitor

A Python and PostgreSQL data warehouse that tracks Saudia aircraft with live OpenSky data: which planes are in the air, which have landed, what they flew before, and which maintenance is due.

![Data architecture](docs/architecture.png)

> This is an independent project. It is not made or approved by Saudia. **All maintenance records are simulated.**

## How it works

1. `final.py` asks OpenSky for live positions and saves the Saudia planes in **bronze**.
2. `silver.load_silver()` removes repeated rows, converts units and fills missing callsigns.
3. **Gold** views work out each plane's status, flights and maintenance alerts.

## Built with

Python and PostgreSQL

## Set up

You need Python 3.10 or newer, Git and PostgreSQL.

1. In PostgreSQL, create a database named `Aircraft dashboard`.
2. Run `sql/01_bronze.sql`.
3. Put the CSV files in a folder PostgreSQL can read, then run `CALL bronze.load_bronze('C:/airline_data');` with your folder.
4. Run `sql/02_silver.sql`, then `sql/03_gold.sql`.
5. Install the libraries:

   ```
   python -m venv .venv
   .venv\Scripts\activate
   pip install -r requirements.txt
   ```

6. Copy `.env.example`, name the copy `.env`, and add your database password.
7. Optional: save `credentials.json` from your OpenSky account in this folder. The collector then checks every 90 seconds instead of every 15 minutes.

## Run

```
python final.py
```

It keeps running and refreshes silver after every check. Press Ctrl+C to stop.

See the newest planes:

```sql
SELECT current_flight, status, from_airport, to_airport, landed_at, previous_flight, last_seen_at
FROM gold.aircraft_status
ORDER BY last_seen_at DESC
LIMIT 20;
```

## Files

| File | What it does |
|---|---|
| `final.py` | Collects live positions from OpenSky |
| `sql/01_bronze.sql` | Raw tables and the CSV load |
| `sql/02_silver.sql` | Clean tables and the full silver load |
| `sql/03_gold.sql` | Views with status, flights and maintenance |
| `data/` | The two CSV files |

## Gold views

| View | One row is |
|---|---|
| `gold.aircraft_status` | One plane: status, current and previous flight, maintenance alert |
| `gold.flights` | One flight |
| `gold.maintenance_due` | One inspection |
| `gold.daily_summary` | One day |

`aircraft_status` joins to `flights` and `maintenance_due` by `icao24` (one to many).

## Limits

- A flight is estimated: it ends when the callsign changes or after 4 hours without data.
- "Signal lost" means no receiver heard the plane. It does not mean a problem.
- Routes are known for only 14 flight numbers.
- Do not use this for safety or real maintenance decisions.

## Data source

Live positions come from [The OpenSky Network](https://opensky-network.org), for research and non-commercial use.
