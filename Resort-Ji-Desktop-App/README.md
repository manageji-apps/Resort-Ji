# Resort-Ji - Resort Management System (Windows (Flutter))

Offline-first app generated from the Ji kit (the Church-Ji / Ministry-Ji code base): every device keeps its own SQLite database; the
organisation's central copy is a Google Sheet reached through an Apps Script web app. No other server.

## Login (same as Church-Ji)
1. Admin installs the app, chooses **I am the admin**, enters mobile number, name, organisation name and the Google Sheet web-app URL
   (in-app setup guide; `assets/*_apps_script.txt` is the script to paste) -> organisation created, **invite code** shown under Users.
2. A team member chooses **I am a user**, enters mobile number, name and the invite code -> **Request access**.
3. The admin opens **Users**, approves the device and gives roles. One-time: afterwards the app opens straight in.
4. The admin can disable a person, log every device out, and recover the organisation on a new device with the admin key.

## Modules
* Villas and cottages with status, season tariff and housekeeping
* Bookings, check-in and check-out with clash and capacity checks
* Folio charges, payments and receipts, automatic bill and balance
* Arrival, departure and unpaid-bill alerts
* Activity bookings with places per slot
* Dashboard, reports with Excel / PDF / CSV export
* Users and roles, sync with conflict detection, encrypted backup, audit log

Roles: Organisation Admin, General Manager, Reservations, Front Office, Activities Coordinator, Housekeeping, Accountant. The matrix lives in `lib/core/perms.dart` and is enforced again by `google-apps-script/Code.gs`.

## Develop
```
flutter pub get
flutter test                       # screens, forms, reports, alerts
node google-apps-script/test.js    # backend: roles, scope, approvals, conflicts
```
Changing `google-apps-script/Code.gs`? Copy it to `assets/*_apps_script.txt` too.
