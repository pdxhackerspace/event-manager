# Equipment calendars

Each machine or room that people reserve has its own calendar under Equipment. These calendars are separate from the public event calendar. A reservation never appears on `/calendar`, its iCal feed, its RSS feed, or the e-ink display.

## Who can use a machine

An admin adds the equipment and types the directory group names that may use it, and the groups whose members are trainers. When LDAP is configured, those names are the group `cn` values. Otherwise they are the group names sent at login.

- A person in any user group can reserve the machine. Check “Require every listed group, not just one” when they must belong to every listed group. An empty user-group list means there are no regular members.
- Trainers and admins can reserve it too, and the reservation limits do not apply to them.
- Everyone else can look at a public calendar. A members-only calendar is visible only to signed-in people. Archived equipment is hidden from the list except for admins, and it cannot be booked.

## Reservations

Times are stored in UTC and shown in the site time zone. A reservation starts and ends on the machine’s slot size, that size divides a day, and two active bookings cannot overlap. Adjacent slots are allowed. The machine can also limit how long a reservation is, how far ahead it can start, and how many open reservations one person may hold.

The name on a reservation is shown to the owner and to trainers. Other people see “Reserved” unless the owner opts in, either on that reservation or on their profile. Reservation notes stay with the owner and trainers. Maintenance notes are public. Email addresses are never shown.

The owner can cancel a future reservation, or release the rest of one that is already underway. Releasing ends it at the next slot boundary.

## Events

A class linked to a machine makes that time unavailable. A machine can also treat events at its location as unavailable: none of them, only busy or exclusive events, or every event there. Saving an event is never blocked by a reservation. The form warns, and the reservation stays.

## Maintenance and out of service

A trainer can schedule maintenance. It does not have to line up with slots or obey the member limits. If it overlaps reservations, the trainer confirms that those reservations will be cancelled. The cancellations and the maintenance are saved together, and each owner is emailed. Overlapping another maintenance block is refused.

Marking a machine out of service keeps existing reservations and emails the owners of reservations in the next seven days. It does not cancel them. Bringing it back clears the note.

## Feeds and the shop floor

Each machine page links to:

- an iCal feed of the next six months, with reservation names hidden and blocking events listed as “Unavailable”
- an embeddable week view and a now-and-next screen, both anonymous even when the person loading them is signed in
- a QR code that opens the machine page
- a private feed of that signed-in member’s own upcoming reservations, including the machine name

The private feed address is a random token. It stays the same once it has been created.

## Audit

The admin activity journal records equipment being added, edited, archived, taken out of service, and brought back. It also records reservations and maintenance being created, updated, cancelled, or released, including when a trainer does that for someone else.

Once a day, future reservations are checked against the directory. A reservation is cancelled, and the owner is emailed, when that person is no longer a member or trainer for the machine. An admin’s reservation is kept. The check does nothing when LDAP is off, and it cancels nothing when a directory lookup fails. A reservation that has already started is left in place.
