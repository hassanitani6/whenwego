# WhenWeGo

A one-link group trip planner: find the dates that work, split costs, sort rides and gear. No accounts.

- `index.html` is the whole app.
- `supabase.sql` sets up the database. Paste it into the Supabase SQL Editor and run it once.

## Data
Trips hold first names, marked days, expenses, rides and items. Nobody can list trips; a trip opens only with the 16-character code in its link.
Spending limits are readable only with the organizer's private key, which stays in the organizer's browser. Trips untouched for 18 months are deleted.
Anyone with a trip's link can see and edit that trip, so share it only with the group.
