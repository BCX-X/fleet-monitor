CREATE OR REPLACE PROCEDURE bronze.load_bronze()
LANGUAGE plpgsql
AS $$
BEGIN

    RAISE NOTICE '========================================';
    RAISE NOTICE 'Loading Bronze Layer';
    RAISE NOTICE '========================================';

    
    RAISE NOTICE 'Loading maintenance...';
    TRUNCATE TABLE bronze.maintenance;

    COPY bronze.maintenance
    (maintenance_id ,callsign,engineer ,maintenance_type ,inspection_date ,inspection_result ,
	issues_found ,maintenance_status ,next_maintenance_date )
    FROM 'C:\Users\elbas\OneDrive\Documents\Desktop\AIRLINE MONITER\Dataset\maintenance.csv'
    WITH (
        FORMAT csv,
        HEADER,
        DELIMITER ','
    );

    RAISE NOTICE 'maintenance loaded.';


   
    RAISE NOTICE 'Loading record...';
    TRUNCATE TABLE bronze.record;

    COPY bronze.record
    (record_id,
Type,
callsign,
flight_number,
icao24,
registration,
from_airport,
from_airport_name,
to_airport,
to_airport_name,
aircraft_model,
aircraft_type_code,
iata_config_code,
engine,
engine_count,
seat_capacity,
configuration_name,
config_business_seats,
config_economy_seats,
config_first_seats,
match_confidence,
data_source)
    FROM 'C:\Users\elbas\OneDrive\Documents\Desktop\AIRLINE MONITER\Dataset\record.csv'
    WITH (
        FORMAT csv,
        HEADER,
        DELIMITER ','
    );

    RAISE NOTICE 'record loaded.';


   
    RAISE NOTICE '========================================';
    RAISE NOTICE 'Bronze Layer Loaded Successfully';
    RAISE NOTICE '========================================';

EXCEPTION
    WHEN OTHERS THEN
        RAISE EXCEPTION 'Error loading Bronze Layer: %', SQLERRM;
END;
$$;

call bronze.load_bronze()
