# Web Admin Deep Audit (`D:\app\web\src\components\views`)

Note: Parent `web/src/app/dashboard/page.tsx` DOES pass real server handlers (`serverAdjustInventory`, `serverCreateOrder`, `serverCreateRetailer`, `serverUpdateRetailerLocation`, `serverApproveOrder`, `serverPickAndPackOrder`, `serverDispatchAndDeliver`) as props. However, all 4 view files contain **27 browser `alert(...)` placeholders**:

## `OwnerAdminView.tsx` (8 alerts)
- L133: `alert('Please enter scheme title')` (validation)
- L148: `alert('Scheme "..." created and published!')`
- L156: `alert('Route ... successfully reassigned to ...!')` — **MOCK (local state only)**
- L167: `alert('Order ... approved for warehouse picking!')`
- L174: `alert('Order ... rejected.')`
- L181: `alert('Handover ... accepted and settled into cash ledger!')`
- L391: `alert('Selected Retailer: ...')` — **Placeholder**
- L429: `alert('Optimized sequence for ...')` — **MOCK (no API call)**

## `SalesView.tsx` (10 alerts)
- L285: Geofence punch-in confirmation alert
- L404: Payment validation alert
- L529: GPS lat/lng validation alert
- L542/L544: GPS pin update success/error alert
- L561: GPS permission fallback alert
- L636: Empty order validation alert
- L718/L748: Shop add validation/success alert
- L1358: Browser GPS position alert

## `WarehouseView.tsx` (6 alerts)
- L122/L146: SKU validation & creation alert
- L153: Box count validation alert
- L203/L211: Transfer validation & insufficient stock alert
- L271: Order packed & assigned alert

## `DeliveryView.tsx` (3 alerts)
- L103: `Invalid OTP! ... (Demo OTP: 1234)` — **CRITICAL: exposes Demo OTP fallback in UI**
- L144/L159: Handover validation & confirmation alert
