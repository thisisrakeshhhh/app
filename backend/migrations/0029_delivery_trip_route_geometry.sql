-- 0029_delivery_trip_route_geometry.sql
-- Phase 1: Polyline precision metadata and delivery-trip route geometry.
-- Adds explicit polyline_precision tracking so clients never guess encoding precision.
-- Adds route_geometry/routing_provider/polyline_precision to delivery_trips for road polyline support.

-- 1. Add explicit polyline_precision to planned_routes (NULL = unknown legacy precision, never guessed)
ALTER TABLE planned_routes ADD COLUMN polyline_precision INTEGER;

-- 2. Add route geometry columns to delivery_trips
ALTER TABLE delivery_trips ADD COLUMN route_geometry TEXT;
ALTER TABLE delivery_trips ADD COLUMN routing_provider TEXT DEFAULT 'OSRM';
ALTER TABLE delivery_trips ADD COLUMN polyline_precision INTEGER;

-- 3. Index for querying routes with known/unknown precision
CREATE INDEX IF NOT EXISTS idx_planned_routes_polyline_precision ON planned_routes(polyline_precision);
CREATE INDEX IF NOT EXISTS idx_delivery_trips_route_geometry ON delivery_trips(route_geometry);