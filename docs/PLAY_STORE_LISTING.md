# Routidrow — Google Play Store Listing & Privacy Policy Draft

> Fill in the bracketed placeholders (`[YOUR_EMAIL]`, `[YOUR_COMPANY_NAME]`, `[YOUR_DOMAIN]`) before submitting to Google Play Console.

---

## 1. Store Listing Copy

- **App Name (max 30 chars):** `Routidrow`
- **Short Description (max 80 chars):** `Wholesale FMCG shops, routes, GPS tracking & field dispatch for distributors.`
- **Category:** `Business`
- **Contact Email:** `[YOUR_EMAIL]`
- **Package ID:** `com.routidrow.distributor`

### Full Description
```text
Routidrow helps wholesale FMCG distributors manage their retail shops, daily beat routes, and field teams in one simple mobile app.

Built for Indian distributors with Hindi and English support, Routidrow keeps every team member focused on their exact role:

• Owner & Admin: View all shops and saved routes on a live map, manage staff beats, monitor field visits, and keep every outlet's GPS location accurate.
• Route Manager: Create, edit, reorder, assign, and publish daily routes with missing-location alerts.
• Field Sales: View assigned shops and beat maps, capture shop GPS pins, and log visits in the field.
• Inventory & Delivery: Dedicated role-based views ready for phased rollout.

Key features:
- Multi-tenant company isolation (each distributor's data stays private)
- Offline-friendly local storage with automatic sync
- Live Google Maps view for shops and saved routes
- One-time, transparent GPS location prompt
- Role-based access control to protect business data
- Hindi and English interface
```

---

## 2. Google Play Data Safety Form Guide

| Data Type | Collected? | Shared? | Purpose | Required or Optional? |
| --- | --- | --- | --- | --- |
| **Precise / Approximate Location** | Yes | No (company's own account only) | App functionality (shop GPS pins, route map, live shift tracking for field staff) | Optional (user can decline) |
| **Name / Username / Phone Number** | Yes | No | Account management & app functionality (staff login, shop contact records) | Required |
| **App Activity (visits, routes, orders)** | Yes | No | App functionality | Required |
| **Crash / Diagnostics** | No third-party SDK | No | — | — |
| **Payments / Financial info** | Not collected in-app (no Play billing) | No | — | — |

- **Data encrypted in transit:** **Yes** (HTTPS only; `usesCleartextTraffic="false"`)
- **Users can request account/data deletion:** Yes — contact `[YOUR_EMAIL]` or company administrator.

---

## 3. Privacy Policy Draft (Host on `[YOUR_DOMAIN]/privacy`)

```markdown
# Privacy Policy for Routidrow

Effective Date: [DATE]

[YOUR_COMPANY_NAME] ("we", "us", "our") operates the Routidrow mobile application ("App") for wholesale distribution and field route management.

## 1. Information We Collect
- **Account Information:** Staff username, display name, assigned role, and organization ID provided by your distributor administrator.
- **Business / Shop Data:** Retail shop names, owner names, phone numbers, addresses, and GPS coordinates entered by authorized staff.
- **Location Data (Optional):** When granted by field staff (Sales, Delivery, Warehouse), the App accesses device location while using the App to set shop GPS pins and display active route progress to your organization's Owner/Admin. Location Services are never forced; users are prompted at most once per session.

## 2. How We Use Information
- To authenticate staff accounts and enforce role-based permissions.
- To organize shops, routes, maps, and visits strictly within your organization.
- We do **not** sell, rent, or share your data with advertisers or unrelated third parties.

## 3. Multi-Tenant Isolation & Security
- Each distributor organization's data is strictly separated on our servers.
- All communication uses encrypted HTTPS connections.
- Local backups are disabled (`allowBackup="false"`).

## 4. Data Retention & Deletion
- Business records are retained for as long as your distributor organization maintains an active account.
- To request deactivation or deletion of your account/data, contact your distributor administrator or email [YOUR_EMAIL].

## 5. Third-Party Services
- Google Maps SDK for Android (used to display maps and shop pins).

## 6. Contact Us
Email: [YOUR_EMAIL]
Company: [YOUR_COMPANY_NAME]
```
