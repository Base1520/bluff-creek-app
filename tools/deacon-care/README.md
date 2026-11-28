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

## Not done

- **The migration has not been applied** to the live project. Activation is a separate approval.
  It has been applied cleanly to a local replay of the real schema and the flow verified there.
- No tokens have been generated and no links sent.
- `admin/deacons.html` is a standalone page; folding it in as an Office tab is still to do, and it
  expects `window.CreekOfficeSession.client` from the signed-in Office session.
- The guest-registration path still has to call `private.next_deacon()` when a task is created —
  that hook lives in `create_intake_task`, which this migration does not modify.
