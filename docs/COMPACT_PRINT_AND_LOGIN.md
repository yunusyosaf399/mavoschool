# Compact timetable, invoice branding and login preferences

The timetable PDF uses landscape A4, narrow margins, smaller cells and up to
12 time columns per band. Daily schedules print the repeating template once;
an asterisk marks periods not held on Friday. Weekly schedules retain one
grid per weekday. Very large or irregular schedules continue on additional
pages rather than dropping records. Teacher names replace redundant employee
numbers when the staff directory is available.

The school contact identity is shared by timetable and fee invoice printing.
Both student and office invoice copies display the school name, address,
telephone numbers and email. Existing two-up invoice layout and accounting
values remain unchanged.

Login uses the bundled app_icon.png, not the decorative logo baked into the
previous background. Its illustration is reused with real title, form and
logo widgets. Remember me defaults to existing Firebase persistence behavior.
If selected, Firebase retains its normal session and the app remembers the
email. If not selected, the app signs out during the next cold startup,
before opening any authenticated screen. Explicit sign-out still works.
No password or custom token is stored in SharedPreferences. Operating-system
password managers are separate. No database or backend deployment is needed.
