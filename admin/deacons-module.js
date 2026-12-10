/* Deacon care, as a view inside Creek Office.
   It runs on the Office's own signed-in client, so there is no second session to lose. The board
   also exists as a standalone page, but that page only ever had the session when you reached it
   from the Office in the same tab -- sessionStorage is per tab. Inside the Office there is no such
   gap, so this is the one that is linked from the sidebar.

   Reads deacon_overview(); writes through deacon_assign() and deacon_set_rotation(). All three
   refuse a caller who is not admin or editor, so this module adds no access of its own. */
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.CreekDeacons = factory();
}(typeof self !== "undefined" ? self : this, function () {
  "use strict";
  var STALE = 21;                 // three weeks without contact is the line where it goes red
  var WORD = { call: "Called", text: "Texted", visit: "Visited" };

  function days(d) { return Math.floor((Date.now() - new Date(d + "T12:00:00").getTime()) / 864e5); }
  function pretty(d) {
    return new Date(d + "T12:00:00").toLocaleDateString("en-US", { month: "short", day: "numeric" });
  }
  function el(t, c, x) {
    var n = document.createElement(t); if (c) n.className = c;
    if (x != null) n.textContent = x; return n;
  }

  function create(options) {
    var db = options.db, host = options.root, context = options.getContext;
    var men = null, loading = false, busy = false, request = 0, mounted = false;

    function allowed() { var c = context(); return c && c.canEdit; }

    function shell() {
      if (mounted) return;
      host.textContent = "";
      host.appendChild(el("p", "lede", "Loading…"));
      host.appendChild(el("p", "d-status"));
      host.appendChild(el("div", "summary"));
      host.appendChild(el("div", "board"));
      mounted = true;
    }
    function part(sel) { return host.querySelector(sel); }
    function status(msg, bad) {
      var n = part(".d-status"); if (!n) return;
      n.textContent = msg || "";
      n.className = "d-status" + (msg ? (bad ? " bad" : " on") : "");
    }
    function lock(on) {
      busy = on;
      var nodes = host.querySelectorAll("select.move, button.rot");
      for (var i = 0; i < nodes.length; i++) nodes[i].disabled = on;
    }

    async function call(name, args) {
      var res = await db.rpc(name, args || {});
      if (res.error) throw res.error;
      return res.data;
    }

    async function load(epoch) {
      if (!allowed()) { clear(); return false; }
      if (options.isCurrent && !options.isCurrent(epoch)) return false;
      var token = ++request; loading = true;
      try {
        var data = await call("deacon_overview", {});
        if (token !== request) return false;
        men = data || []; loading = false; render();
        return true;
      } catch (e) {
        if (token !== request) return false;
        loading = false; men = null; render();
        shell();
        part(".lede").textContent = "Could not load the deacon board.";
        status(reason(e), true);
        return false;
      }
    }

    function reason(e) {
      var why = (e && (e.message || e.code)) || "";
      if (/STAFF_REQUIRED/.test(why)) return "This account does not have Office access to the deacon roster.";
      return "The office refused that request" + (why ? " (" + why + ")" : "") + ". Try again.";
    }

    // Every write re-reads from the server rather than patching what is on screen, so the board
    // always shows what the database actually holds.
    function save(run, saying) {
      if (busy) return;
      lock(true); status(saying);
      run().then(function () { return load(context().epoch); })
           .then(function () { status(saying.replace(/…$/, "") + " — saved."); })
           .catch(function (e) {
             status("Not saved: " + reason(e) + " Nothing was changed.", true);
             lock(false);
           });
    }

    function clear() { men = null; mounted = false; host.textContent = ""; }

    function render() {
      if (!allowed()) { clear(); return; }
      if (men === null) {
        if (loading) { shell(); part(".lede").textContent = "Loading…"; }
        return;
      }
      shell();
      var board = part(".board"), sum = part(".summary");
      var roster = men.map(function (m) {
        return { id: m.id, name: m.name, in_rotation: m.in_rotation };
      });

      var inRot = men.filter(function (m) { return m.in_rotation; });
      var families = 0, stale = 0, untouched = 0;
      men.forEach(function (m) {
        (m.families || []).forEach(function (f) {
          families++;
          if (!f.last_visit) untouched++;
          else if (days(f.last_visit) > STALE) stale++;
        });
      });

      part(".lede").textContent =
        inRot.length + (inRot.length === 1 ? " man" : " men") + " in rotation, " +
        families + (families === 1 ? " family" : " families") + " between them.";

      sum.textContent = "";
      function pill(text, warn) {
        var p = el("span", "pill" + (warn ? " warn" : ""));
        p.innerHTML = text; sum.appendChild(p);
      }
      pill("<b>" + families + "</b> assigned");
      if (untouched) pill("<b>" + untouched + "</b> never contacted", true);
      if (stale) pill("<b>" + stale + "</b> not heard from in " + STALE + "+ days", true);
      if (!untouched && !stale && families) pill("Everyone has been reached");

      board.textContent = "";
      men.forEach(function (m) {
        var card = el("div", "man"), head = el("header");
        head.appendChild(el("h2", null, m.name));
        head.appendChild(el("span", "tag" + (m.in_rotation ? "" : " out"),
                            m.in_rotation ? "In rotation" : "Shadowing"));
        if (m.next_up) head.appendChild(el("span", "tag next", "Next up"));

        var rot = el("button", "rot", m.in_rotation ? "Take out of rotation" : "Put in rotation");
        rot.type = "button";
        rot.addEventListener("click", function () {
          save(function () {
            return call("deacon_set_rotation", { p_deacon_id: m.id, p_in_rotation: !m.in_rotation });
          }, (m.in_rotation ? "Taking " : "Putting ") + m.name +
             (m.in_rotation ? " out of the rotation…" : " in the rotation…"));
        });
        head.appendChild(rot);

        var fams = m.families || [];
        head.appendChild(el("span", "count", fams.length === 1 ? "1 family" : fams.length + " families"));
        card.appendChild(head);

        if (!fams.length) {
          card.appendChild(el("p", "none", m.in_rotation
            ? "Nobody assigned yet." : "Not taking assignments yet."));
        } else {
          var t = el("table"), cg = document.createElement("colgroup");
          ["c1", "c2", "c3", "c4", "c5"].forEach(function (c) {
            var col = document.createElement("col"); col.className = c; cg.appendChild(col);
          });
          t.appendChild(cg);
          var hr = document.createElement("tr");
          ["Family", "Given", "Last contact", "Latest note", "Assigned to"].forEach(function (h) {
            hr.appendChild(el("th", null, h));
          });
          t.appendChild(hr);

          fams.slice().sort(function (a, b) {
            var av = a.last_visit ? days(a.last_visit) : 9e9;
            var bv = b.last_visit ? days(b.last_visit) : 9e9;
            return bv - av;                      // the ones gone longest sit at the top
          }).forEach(function (f) {
            var tr = document.createElement("tr");
            tr.appendChild(el("td", "fam", f.name));
            tr.appendChild(el("td", "when", pretty(f.assigned_on)));

            var last = f.last_visit, ago = last ? days(last) : null;
            var cell = el("td", "when");
            cell.appendChild(el("span", (!last || ago > STALE) ? "late" : "ok",
              !last ? "Never" : (WORD[(f.visits && f.visits[0] || {}).kind] || "Contacted") +
                      " " + (ago === 0 ? "today" : ago + "d ago")));
            tr.appendChild(cell);

            var n = (f.visits || []).filter(function (v) { return v.note; })[0];
            tr.appendChild(el("td", "note", n ? n.note : "—"));

            var pickCell = el("td"), pick = el("select", "move");
            pick.setAttribute("aria-label", "Assigned to, for " + f.name);
            var none = document.createElement("option");
            none.value = ""; none.textContent = "Unassigned — back to the Office";
            pick.appendChild(none);
            roster.forEach(function (man) {
              var o = document.createElement("option");
              o.value = man.id;
              o.textContent = man.name + (man.in_rotation ? "" : " (shadowing)");
              pick.appendChild(o);
            });
            pick.value = m.id;
            pick.addEventListener("change", function () {
              var to = pick.value;
              var label = to ? (roster.filter(function (x) { return x.id === to; })[0] || {}).name
                             : "the Office";
              save(function () {
                return call("deacon_assign", { p_task_id: f.task_id, p_deacon_id: to || null });
              }, "Moving " + f.name + " to " + label + "…");
            });
            pickCell.appendChild(pick);
            tr.appendChild(pickCell);
            t.appendChild(tr);
          });
          card.appendChild(t);
        }
        board.appendChild(card);
      });
      lock(false);
    }

    return { load: load, render: render, clear: clear };
  }

  return { create: create };
}));
