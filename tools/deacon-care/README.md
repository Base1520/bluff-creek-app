# Deacon care

A named deacon roster, round-robin assignment of each new guest registration, and a record of every
call, text and visit.

Cole, 2026-11-28: *"assign sign ups to the deacons and then every new signup goes to the next deacon
in line… we need to be able to see who has who, who visited who and when, any notes… but i really
even wnat it as easy as possible."* And: **no logins.**

## What is here

| | |
|---|---|
| `migrations/20261128150000_deacon_care.sql` | roster, contacts, rotation, and the four callable functions |
| `migrations/20261128150500_deacon_intake_hook.sql` | hands each new guest registration to the next man |
| `tests/` | a throwaway Postgres harness and the suite |
| `../../deacon.html`, `../../js/deacon-api.js` | the deacon's own page |
| `../../admin/deacons.html`, `../../admin/deacons-api.js` | the board for the pastor and the chair |

## How it works

**The roster is a list, not five fixed slots.** `private.app_deacons` carries a name, an optional
email, a sort order, an `in_rotation` flag and a private link token. A man who is shadowing sits in
the table with `in_rotation = false` and is skipped entirely; switching him on puts him at the back
of the line, not the front, because `last_assigned_at` defaults to now.

**Whose turn it is lives on the roster row.** An earlier draft kept it in a single pointer row; a
cascade wiped that row and the rotation silently collapsed onto the first man with no error at all.
There is no longer a row that can go missing.

**`next_deacon()` uses `for update skip locked`.** Plain `for update` makes a simultaneous signup
queue behind the same man and skews the spread. Measured over a 20-at-once burst: spread 3 before,
2 after, nothing dropped either way.

**A contact is a call, a text or a visit**, recorded in one tap. The note is optional and is added
afterwards through a second call, so writing down that contact happened is never blocked on typing.

## Security

Tables live in `private` and are unreachable by `anon` and `authenticated`. The entire callable
surface is four `public` functions, each of which authorises itself:

- `deacon_board(token)`, `record_deacon_contact(...)`, `note_deacon_contact(...)` — reachable by
  `anon` **on purpose**; the link token is the credential. Each one resolves the token to one deacon
  and refuses anything outside his own families.
- `deacon_overview()` — granted to `authenticated` only, and checks the staff role inside.

⚠️ **The token is a bearer credential in a link.** Anyone holding the link is that deacon. It is 32+
random characters, unique, and revocable by issuing a new one. That is the cost of "no logins" and it
was a deliberate choice. Links should go by text or email to the man himself, never posted anywhere.

⚠️ **There is no rate limiting on token guessing.** The search space makes guessing impractical, but
if this ever matters, add it at the edge rather than in the function.

## Verified against the church's real schema, not just a stub

`tests/replay-real-schema.sh` replays all twelve of the church's own migrations (read from
`codex/care-reminder-foundation`) into a throwaway Postgres, shimming only what Supabase provides
as platform — `storage`, the extra `auth.users` columns, and `pg_cron`/`pg_net`, which are not
installable locally and which nothing here touches. Then this migration goes on top and
`tests/against-real-schema.sql` drives the real flow.

**That replay found three things a stub never would:**

1. **`app_connections` has no `full_name`.** It stores `first_name` and `last_name`. The board was
   reading a column that does not exist. It applied clean — plpgsql bodies are not checked until
   they run — so this would have failed on the first real call, not at deploy.
2. **Task status is `new` / `in_progress` / `completed`, not `open`.** The filter here is
   `<> 'completed'`, which is right either way, but the stub was wrong and would have hidden a
   mistake had the filter been written the other way round.
3. **A removed guest's task is also marked completed** (`guest_removed_task_state`), so it already
   leaves a deacon's board. The explicit `guest_removed_at is null` filter is belt and braces.

Run it:

    cd tools/deacon-care/tests
    ./replay-real-schema.sh
    psql -p 55433 -h /tmp -d creekreal -f ../migrations/20261128150000_deacon_care.sql
    psql -p 55433 -h /tmp -d creekreal -f against-real-schema.sql

## Running the tests

    cd tools/deacon-care/tests
    ./apply.sh        # throwaway cluster on port 55433, applies stub + migration
    psql -p 55433 -h /tmp -d creek -f deacon-care.test.sql

15 checks. They cover the rotation and its wrap, the shadow man being skipped and entering at the
back, a family's name reaching the board, one deacon being unable to read or write another's
families, a bad token, a contact kind that is not call/text/visit, a visit dated in the future, and
the office board refusing a non-staff caller.

## The hook

`create_intake_task` is the real entry point: the app calls it when a guest registers. The second
migration replaces it with the **same body** plus three things — it asks `next_deacon()` whose turn
it is, stores that on the task, and leaves the prayer-care path, the staff routing, the due date and
the notices exactly as they were.

Staff routing and deacon assignment are deliberately independent. `assigned_staff_user_id` and
`routing` still decide who in the Office owns the follow-up; `deacon_id` is who is going to call,
text or go and see them.

`tests/hook-against-real-schema.sql` drives it through that real entry point, 7 checks:
both guests assigned, alternating down the line, the shadow man skipped, **staff routing untouched**,
the guest appearing on his deacon's board, **a prayer request taking no deacon turn**, and — with
nobody in rotation at all — the guest still recorded and sitting in the Office rather than dropped.

## Office edits (`migrations/20261210143000_deacon_office_edit.sql`)

Cole, 2026-12-10, on finding the board live but unreachable: *"lets get it a page in the office so
me and allen can see it"*, *"and edit it and manually assign"*, *"make it in sidebar too"*.

- **`deacon_assign(task_id, deacon_id)`** moves one family to another man; a null deacon hands the
  family back to the Office unassigned.
- **`deacon_set_rotation(deacon_id, in_rotation)`** switches a man in or out of the line. Switching
  him **on** sets `last_assigned_at`, so he enters at the back — otherwise turning someone on would
  hand him the next several signups in a row.
- Both authorise on staff role exactly as `deacon_overview` does. The three token functions are
  untouched: **a deacon's link still cannot reassign anybody, including his own families.**
- A manual assignment **deliberately does not advance the rotation.** Whose turn is next is a
  separate question from who covers this family, and moving one name should not skip a man's turn.
- Both writes land a row in `public.audit_log`, so a family moving between men is traceable.
- `admin/deacons.html` is reachable from the Office sidebar ("Deacon care", under Guests & care)
  and carries a link back. The sidebar entry is `data-private-module`, so a viewer never sees it.
  The entry deliberately has **no `data-view`**: the Office router only toggles `active` by
  `dataset.view`, so a plain link navigates to the page instead of being swallowed as a tab.

**Two things this fixed that were already broken.** `deacon_overview()` returned neither a deacon
`id` nor `next_up`, yet the board rendered a "Next up" badge from `m.next_up` — so that badge could
never appear, and nothing on the page could name a deacon to assign to. Both fields are now emitted.

**And one grant.** This file described `deacon_overview` as "granted to `authenticated` only", but
`anon` held EXECUTE on it in the live project: Supabase's default privileges grant `anon` on
function creation, and `revoke all … from public` does not remove a grant held directly by `anon`.
The role check inside the function still refused those callers, so nothing was ever exposed, but the
outer layer was not what this file claimed. `anon` is now explicitly revoked on all three staff
functions. **Granting to `authenticated` is not enough on its own here — revoke `anon` too.**

**The board is now a view inside Creek Office** (`admin/deacons-module.js` + `admin/deacons.css`,
wired in `app.js` beside `care`), not a separate page. It runs on the Office's own signed-in
client, so there is no second session to lose. `admin/deacons.html` stays only to redirect the
links already sitting in people's email to `./#deacons`.

**Why it had to move.** The board could never load, for anybody. It expected `window.CreekOfficeSession.client` to be
handed to it by the signed-in Office — but nothing in the Office ever created that object. Grep the
whole `admin/` folder: the only mentions were in this page reading it. Every visit, signed in or
not, fell straight to "Could not load the board." Giving the page its own client fixed only half of it: the Office keeps its
sign-in in **`sessionStorage`, which is per tab**, so reaching the board from a bookmark or an old
email still landed on a page with no session and an invitation to sign in again. **A standalone
page cannot reliably share the Office's sign-in.** That is why the board became a view instead.

Failures now name themselves rather than sharing one message: not signed in, SDK or config did not
load, the account has no Office access, or the office refused the read. Each one offers the way
back to sign in.

The service worker is deliberately **not** bumped for Office work: `sw.js` returns early for
`/admin` and everything under it, so those files are always fetched from the network. Bumping the
cache would make every public visitor re-download the shell for a change they cannot see.

## Not done

- No new tokens have been generated and no links re-sent.
- Adding, renaming or removing a man on the roster is still a database job; the Office page edits
  assignments and rotation only.
- The guest-registration path still has to call `private.next_deacon()` when a task is created —
  that hook lives in `create_intake_task`, which this migration does not modify.

## Applied

Both `20261128*` migrations and `20261210143000_deacon_office_edit.sql` are **live** on the church
project. None of them is recorded in `supabase_migrations.schema_migrations`, so `max(version)`
there understates the real schema — read the functions, not the migration table.

## Roster editing (20261210153000)

Cole, 2026-12-10: "give him the ability to fully edit everything that he wants". Everywhere else in
the Office an admin could already edit; the deacon ROSTER was the last thing that needed a database
session. Five functions close it, all staff-gated exactly as `deacon_overview` is:

- `deacon_add(name, email)` — new man at the BACK of the line, returns his link once.
- `deacon_rename(id, name, email)` — listing only; families, turn and link untouched.
- `deacon_reissue_link(id)` — fresh token, old link dead immediately.
- `deacon_make_next(id)` — he gets the next new signup. Refuses a shadowing man.
- `deacon_remove(id, reassign_to)` — families move first, then delete or retire.

**Removal never destroys history.** `app_deacon_contacts.deacon_id` is ON DELETE RESTRICT, so a hard
delete of anyone who has ever logged a contact would fail in the chair's face. A man with history is
*retired*: `retired_at` set, out of rotation, token rotated so his link dies, and filtered out of
`deacon_overview`. A man with no history at all is deleted outright. `next_deacon()` needed no change
— retiring sets `in_rotation = false`, which it already honours.

**There is no "re-send his existing link".** The token IS the credential, so the safe response to a
lost phone or a forwarded link is a new one that kills the old. `deacon_overview` does not return
tokens; a link is shown once, to the staff member who issued it, and never read back.

**"Give him the next one" is not a reorder.** `sort_order` is only a tie-breaker in `next_deacon()`;
`last_assigned_at` decides. A move-up/move-down control would look like it changed the order and
usually change nothing, so the turn itself is what the chair sets.

Verified against the live schema under a real staff identity, in a transaction rolled back at the
end: 10 groups — token shape, new man does not jump the queue, email normalised, duplicate names
refused on add and rename, reissue kills the old token, make_next works and refuses a shadow, remove
deletes when clean and retires when there is history (board hides him, history survives, families
moved), remove-to-self refused, and all five refused for a non-staff caller. Roster afterwards:
untouched, every row still v1. Grants re-checked: all five `authenticated` only, anon explicitly
revoked (Supabase grants anon at creation and `revoke ... from public` does not remove it).
