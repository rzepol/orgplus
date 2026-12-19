# Time zones, holidays and Google Calendar

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Local time annotations are enabled by default. Holidays and Google
Calendar are opt-in with the default preset. For file-based exchange
see [iCalendar import and export](export.md#icalendar). For zoned events
see [travel capture](capture.md#travel-templates).

[Time zones](#time-zones) · [Holidays](#holidays) · [Google Calendar](#google-calendar)

## Time zones

An entry states its zone in a property; times are written as the clock reads
there:

```org
* Dinner
  SCHEDULED: <2027-03-05 Fri 19:00-21:00>
  :PROPERTIES:
  :TIMEZONE: Europe/Paris
  :END:
```

- **Agenda:** the entry appears at the machine's local time, on the local day.
- **Buffer:** the local time is shown beside the timestamp as virtual text
  (`→ 12:00-14:00 CST`); the file is not changed.
- **No property:** the time is the machine's local time, as in Emacs.
- **Not times:** a date without a time is a calendar day in every zone, and
  inactive timestamps and log notes stay in the machine's time.
- `orgmode = { org_use_timezone_property = false }` in the setup call ignores
  the property everywhere.

### Flights

`:TIMEZONE_END:` gives the zone of the end time (default: same as `:TIMEZONE:`).

```org
* Flight JFK-CDG
  SCHEDULED: <2027-03-05 Fri 21:50-10:15>
  :PROPERTIES:
  :TIMEZONE: America/New_York
  :TIMEZONE_END: Europe/Paris
  :END:
```

- The end is the first time after departure that the arrival clock reads 10:15.
- For journeys over 24 hours write both ends: `<2027-03-05 Fri 21:50>--<2027-03-07 Sun 06:30>`.
- An arrival on a later local day is marked `+1` and gets its own "Arrives:"
  line on that day.

## Holidays

Set `holidays = true` to show holidays at the end of each agenda day, as `org-agenda-include-diary` does in
Emacs with no diary file. Names and dates follow the Emacs defaults.

| Category | Contents |
|---|---|
| `general` | US holidays |
| `christian` | Ash Wednesday, Good Friday, Easter, Christmas |
| `hebrew` | Passover, Shavuot, Rosh HaShanah to Simchat Torah, Hanukkah |
| `islamic` | Islamic New Year, start of Ramadan |
| `bahai` | Naw-Ruz, Ridvan, the holy days |
| `chinese` | Chinese New Year |
| `solar` | Equinoxes and solstices, at the local time |
| `dst` | Clock changes of the machine's zone |

```lua
require('orgplus').setup({
  holidays = {
    categories = { 'general', 'christian', 'dst' },
    extra = { { month = 3, day = 14, title = 'Pi Day' } },
  },
})
```

`holidays = false` turns them off.

## Google Calendar

Set `gcal = true` or pass a `gcal` options table to enable commands and keys.
Setting `calendar_id` alone leaves the integration off in the default preset.

Entries use the same properties as org-gcal (`:calendar-id:`,
`:entry-id:`, `:ETag:`, `:org-gcal-managed:`), so events pushed from Emacs are
updated in place.

| Command | Effect |
|---|---|
| `:OrgplusGcalLogin` | One-time browser login; with a service account, a check of the key. |
| `:OrgplusGcalPush` | Create or update the event of the entry at the cursor. |
| `:OrgplusGcalPush dry` | Show what would be sent. |
| `:OrgplusGcalPush force` | Overwrite even if the event changed on Google. |
| `:OrgplusGcalDelete` | Delete the event and remove its ids from the entry. |
| `:OrgplusGcalFetch` | Bring events from Google into the org files (`<Leader>ogf`). |
| `:OrgplusGcalFetch dry` | Preview changes without writing entries or sync tokens. |
| `:OrgplusGcalFetch full` | Fetch the whole configured window even with a saved sync token. |

The commands work in an org buffer and on an agenda line.

Fetch and push share these properties.

| Property | Meaning |
|---|---|
| `LOCATION` | The place. |
| `TRANSPARENCY` | `transparent` shows you as free, `opaque` as busy. |
| `REMINDERS` | Up to five reminders in minutes. `10 email=60` gives a popup ten minutes before and email an hour before. Use `none` to disable or `default` to restore calendar defaults. |
| `COLOR_ID` | An event colour from `1` to `11`, or `default` to clear it. |
| `ATTENDEES` | Guest email addresses separated by spaces or commas, or `none` to clear the list. A service account needs domain-wide delegation to invite guests. |

A push rejects invalid minutes, colour numbers and email addresses. Leave
`GCAL_ATTENDEES_HASH` alone. It lets a push omit an unchanged guest list
and preserve responses. Editing `ATTENDEES` replaces the list.

### Credentials

Choose one credential type and enable the Google Calendar API for the
project. The default credentials file is `orgplus-gcal.json` in the Neovim
configuration directory. Override the path with `gcal.credentials_file`.
Keep credentials and tokens private and outside version control.

- **Service account**. Use the account’s JSON key file and install
  `openssl`. Share the calendar with the account’s email address and
  give it permission to change events if you plan to push. Run
  `:OrgplusGcalLogin` to check the key.
- **OAuth client**. Save `{"client_id": "...", "client_secret": "..."}`,
  then run `:OrgplusGcalLogin` and sign in through the browser. The default
  token file is `orgplus/gcal-token.json` in Neovim’s data directory.

Start with a test calendar. Run `:OrgplusGcalFetch dry` to contact Google
and preview local changes before importing events.

**Pushing: behaviour to know**

- Start and end are sent with their own zones, so the event is correct wherever
  the machine is.
- If the event changed on Google since the last push, nothing is sent.
- If the org file changed on disk since the buffer read it, nothing is sent.
- Entries marked `org-gcal-managed: gcal` need `force`.
- A repeating entry becomes a repeating event: `+1d`, `+2w`, `+1m`, `+1y`
  (and `++`) are sent as a daily, weekly, monthly or yearly rule. Removing the
  repeater and pushing again ends a native Org series. Org repeaters based on
  completion (`.+`), hours, the 29th to 31st of each month or February 29 each
  year are refused. An explicit `ICAL_RRULE` takes precedence, as in iCalendar.
- A moved instance needs its own Google `entry-id`. Pushing it updates only
  that instance. It cannot carry a recurrence rule of its own.

**Fetching**

Name the calendars to fetch and the file new events of each go to, relative to
`org_dir`:

```lua
require('orgplus').setup({
  gcal = {
    files = { ['you@example.com'] = 'gcal.org' },
    -- recurring = 'series',  -- default 'nested'
    -- incremental = true,    -- default false
  },
})
```

`:OrgplusGcalFetch` asks Google for the events from 30 days back to 90 days
ahead (`gcal.fetch_days_back`, `gcal.fetch_days_ahead`) and reports what it
did:

- **A new event** becomes an entry at the end of the calendar's file, in
  org-gcal's layout: properties, and the time and description in an
  `:org-gcal:` drawer. Timed events get a `:TIMEZONE:` (and `:TIMEZONE_END:`
  when the end is in another zone), so they stay right when the machine moves.
- **An event that has an entry** in any agenda file is matched by `:entry-id:`
  in the entry's own property drawer. IDs quoted in descriptions, examples
  and source blocks are ignored. When the `:ETag:` is unchanged the entry is
  left alone unless an exception changes the series. Otherwise the title,
  time and shared properties come from Google. Times use the entry's zone
  except for Google-managed series, which follow the series zone. Only
  entries with an `:org-gcal:` drawer get description updates.
- **An event deleted on Google** has its entry removed if the entry came from
  Google (`org-gcal-managed: gcal`) and has no child entries. Entries written
  in org are kept and listed. `gcal.remove_cancelled = false` keeps all.
- **Repeating events** default to `gcal.recurring = 'nested'`. A Google
  series has a heading with one child per occurrence in the window. For a
  repeating Org entry already pushed, its own repeater supplies those dates.

Set `gcal.recurring = 'series'` to fetch the master rule and exceptions.
Moved occurrences become children. Cancelled slots go in `ICAL_CANCELLED`.
A Google-managed series with local children is marked cancelled on deletion
so those children survive. Start with a calendar that has no expanded
series in the indexed Org files. A fetch skips existing expanded series
instead of converting them in place.

Set `gcal.incremental = true` to fetch only changes after the first window.
The first fetch each UTC day refreshes the window to pick up newly visible
events. Expired tokens also trigger a refresh. `:OrgplusGcalFetch full`
forces one immediately. Refreshes merge the returned events into your files.
An event missing from the window is never treated as a deletion.

Sync tokens live under `orgplus/gcal` in Neovim's state directory (override
with `gcal.sync_directory`). A dry run, a skipped event, a failed write or
unsaved calendar changes leave tokens untouched. See
[Google's sync guide](https://developers.google.com/workspace/calendar/api/guides/sync)
for details of the token exchange.

Files are written through their buffers and saved, unless a buffer had unsaved
changes, which is then left unsaved. A file that changed on disk under unsaved
changes is not touched. `u` in the buffer undoes a fetch.

When both sides changed an event since the last push or fetch, Google's title,
time and shared properties win. Run `:OrgplusGcalFetch dry` first when unsure.
