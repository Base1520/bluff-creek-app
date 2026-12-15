/* Deacon care, as a view inside Creek Office.
   It runs on the Office's own signed-in client, so there is no second session to lose. The board
   also exists as a standalone page, but that page only ever had the session when you reached it
   from the Office in the same tab -- sessionStorage is per tab. Inside the Office there is no such
   gap, so this is the one that is linked from the sidebar.

   Reads deacon_overview(); writes through deacon_assign, deacon_set_rotation, deacon_add,
   deacon_rename, deacon_reissue_link, deacon_make_next and deacon_remove. Every one of them
   refuses a caller who is not admin or editor, so this module adds no access of its own.

   A man's link is shown exactly once, right after it is issued, and never read back from the
   board: deacon_overview does not return tokens. Re-sending an existing link is deliberately not
   offered -- the safe move is a new one, which kills the old. */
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
  function btn(cls, text) { var b = el("button", cls, text); b.type = "button"; return b; }

  function create(options) {
    var db = options.db, host = options.root, context = options.getContext;
    var men = null, loading = false, busy = false, request = 0, mounted = false;
    var issued = null;            // {name, token} -- a link to show once, survives the re-read
    var open = null;              // {kind, id} -- which inline panel is showing

    function allowed() { var c = context(); return c && c.canEdit; }

    function shell() {
      if (mounted) return;
      host.textContent = "";
      host.appendChild(el("p", "lede", "Loading…"));
      host.appendChild(el("p", "d-status"));
      host.appendChild(el("div", "issued"));
      host.appendChild(el("div", "summary"));
      host.appendChild(el("div", "tools"));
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
      var nodes = host.querySelectorAll("button, select, input");
      for (var i = 0; i < nodes.length; i++) {
        if (!nodes[i].hasAttribute("data-nolock")) nodes[i].disabled = on;
      }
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
      if (/NAME_TAKEN/.test(why))     return "There is already a deacon with that name.";
      if (/NAME_REQUIRED/.test(why))  return "A name of at least two characters is needed.";
      if (/NOT_IN_ROTATION/.test(why)) return "He is shadowing, so he cannot be next up. Put him in the rotation first.";
      if (/SAME_DEACON/.test(why))    return "His families cannot be handed to himself.";
      if (/DEACON_NOT_FOUND/.test(why)) return "That deacon is no longer on the roster. Reload the page.";
      if (/ROSTER_FULL/.test(why))    return "The roster is full.";
      return "The office refused that request" + (why ? " (" + why + ")" : "") + ". Try again.";
    }

    // Every write re-reads from the server rather than patching what is on screen, so the board
    // always shows what the database actually holds.
    function save(run, saying, after) {
      if (busy) return;
      lock(true); status(saying);
      run().then(function (res) {
        if (after) after(res);
        return load(context().epoch);
      }).then(function () {
             status(saying.replace(/…$/, "") + " — saved.");
           })
           .catch(function (e) {
             status("Not saved: " + reason(e) + " Nothing was changed.", true);
             lock(false);
           });
    }

    function clear() { men = null; mounted = false; issued = null; open = null; host.textContent = ""; }

    function linkFor(token) { return location.origin + "/deacon.html?k=" + token; }

    function renderIssued() {
      var box = part(".issued"); box.textContent = "";
      if (!issued) { box.className = "issued"; return; }
      box.className = "issued on";
      box.appendChild(el("h3", null, issued.name + "'s private link"));
      box.appendChild(el("p", null,
        "Send this to him by text or email, and to nobody else. Anyone who opens it is him. " +
        "It is shown here once — after you leave this page you can only issue a new one."));
      var url = linkFor(issued.token);
      var row = el("div", "linkrow");
      var field = el("input", "linkbox");
      field.type = "text"; field.readOnly = true; field.value = url;
      field.setAttribute("aria-label", issued.name + "'s private link");
      field.addEventListener("focus", function () { field.select(); });
      row.appendChild(field);
      var copy = btn("copy", "Copy");
      copy.addEventListener("click", function () {
        field.select();
        var done = function () { copy.textContent = "Copied"; };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(url).then(done, function () {
            copy.textContent = "Press Ctrl+C";
          });
        } else { try { document.execCommand("copy"); done(); } catch (e) { copy.textContent = "Press Ctrl+C"; } }
      });
      row.appendChild(copy);
      var hide = btn("hide", "Done");
      hide.setAttribute("data-nolock", "");
      hide.addEventListener("click", function () { issued = null; renderIssued(); });
      row.appendChild(hide);
      box.appendChild(row);
    }

    function panel(title) {
      var p = el("div", "panel");
      p.appendChild(el("h4", null, title));
      return p;
    }
    function field(labelText, value, type) {
      var wrap = el("label", "f");
      wrap.appendChild(el("span", null, labelText));
      var i = el("input");
      i.type = type || "text"; i.value = value || "";
      wrap.appendChild(i);
      wrap.input = i;
      return wrap;
    }
    function toggle(kind, id) {
      open = (open && open.kind === kind && open.id === id) ? null : { kind: kind, id: id };
      render();
    }

    function addPanel() {
      var p = panel("Add a deacon");
      var name = field("Name", ""), mail = field("Email (optional)", "", "email");
      p.appendChild(name); p.appendChild(mail);
      p.appendChild(el("p", "hint",
        "He joins at the back of the line, so he will not collect the next several signups. " +
        "You will get his private link to send him."));
      var go = btn("go", "Add him"), no = btn("no", "Cancel");
      go.addEventListener("click", function () {
        var n = name.input.value.trim();
        if (n.length < 2) { status("A name of at least two characters is needed.", true); return; }
        save(function () {
          return call("deacon_add", { p_full_name: n, p_email: mail.input.value.trim() || null });
        }, "Adding " + n + "…", function (res) {
          if (res && res.token) issued = { name: res.name || n, token: res.token };
          open = null;
        });
      });
      no.addEventListener("click", function () { open = null; render(); });
      var row = el("div", "row"); row.appendChild(go); row.appendChild(no);
      p.appendChild(row);
      return p;
    }

    function renamePanel(m) {
      var p = panel("Edit " + m.name);
      var name = field("Name", m.name), mail = field("Email (optional)", m.email || "", "email");
      p.appendChild(name); p.appendChild(mail);
      p.appendChild(el("p", "hint", "This changes only how he is listed. His families, his turn and his link stay as they are."));
      var go = btn("go", "Save"), no = btn("no", "Cancel");
      go.addEventListener("click", function () {
        var n = name.input.value.trim();
        if (n.length < 2) { status("A name of at least two characters is needed.", true); return; }
        save(function () {
          return call("deacon_rename", { p_deacon_id: m.id, p_full_name: n, p_email: mail.input.value.trim() || null });
        }, "Saving " + n + "…", function () { open = null; });
      });
      no.addEventListener("click", function () { open = null; render(); });
      var row = el("div", "row"); row.appendChild(go); row.appendChild(no);
      p.appendChild(row);
      return p;
    }

    function linkPanel(m) {
      var p = panel("A new link for " + m.name);
      p.appendChild(el("p", "hint",
        "This makes a fresh link and the one he has now stops working immediately. Use it if his " +
        "phone was lost, or if the link went somewhere it should not have. He will need the new one."));
      var go = btn("go danger", "Issue a new link"), no = btn("no", "Cancel");
      go.addEventListener("click", function () {
        save(function () { return call("deacon_reissue_link", { p_deacon_id: m.id }); },
          "Issuing a new link for " + m.name + "…",
          function (res) {
            if (res && res.token) issued = { name: res.name || m.name, token: res.token };
            open = null;
          });
      });
      no.addEventListener("click", function () { open = null; render(); });
      var row = el("div", "row"); row.appendChild(go); row.appendChild(no);
      p.appendChild(row);
      return p;
    }

    function removePanel(m, roster) {
      var n = (m.families || []).length;
      var p = panel("Remove " + m.name);
      var pick = el("select", "to");
      pick.setAttribute("aria-label", "Who takes his families");
      var none = document.createElement("option");
      none.value = ""; none.textContent = "The Office — leave them unassigned";
      pick.appendChild(none);
      roster.forEach(function (x) {
        if (x.id === m.id) return;
        var o = document.createElement("option");
        o.value = x.id; o.textContent = x.name + (x.in_rotation ? "" : " (shadowing)");
        pick.appendChild(o);
      });
      if (n) {
        var w = el("label", "f");
        w.appendChild(el("span", null,
          n === 1 ? "His 1 family goes to" : "His " + n + " families go to"));
        w.appendChild(pick);
        p.appendChild(w);
      }
      p.appendChild(el("p", "hint",
        (n ? "" : "He has no families. ") +
        "He comes off the board and out of the rotation, and his link stops working. " +
        "Every call, text and visit he recorded stays in the record."));
      var go = btn("go danger", "Remove him"), no = btn("no", "Cancel");
      go.addEventListener("click", function () {
        save(function () {
          return call("deacon_remove", { p_deacon_id: m.id, p_reassign_to: pick.value || null });
        }, "Removing " + m.name + "…", function () { open = null; });
      });
      no.addEventListener("click", function () { open = null; render(); });
      var row = el("div", "row"); row.appendChild(go); row.appendChild(no);
      p.appendChild(row);
      return p;
    }

    function render() {
      if (!allowed()) { clear(); return; }
      if (men === null) {
        if (loading) { shell(); part(".lede").textContent = "Loading…"; }
        return;
      }
      shell();
      var board = part(".board"), sum = part(".summary"), tools = part(".tools");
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

      renderIssued();

      sum.textContent = "";
      function pill(text, warn) {
        var p = el("span", "pill" + (warn ? " warn" : ""));
        p.innerHTML = text; sum.appendChild(p);
      }
      pill("<b>" + families + "</b> assigned");
      if (untouched) pill("<b>" + untouched + "</b> never contacted", true);
      if (stale) pill("<b>" + stale + "</b> not heard from in " + STALE + "+ days", true);
      if (!untouched && !stale && families) pill("Everyone has been reached");

      tools.textContent = "";
      var add = btn("act add", "Add a deacon");
      add.addEventListener("click", function () { toggle("add", null); });
      tools.appendChild(add);
      if (open && open.kind === "add") tools.appendChild(addPanel());

      board.textContent = "";
      men.forEach(function (m) {
        var card = el("div", "man"), head = el("header");
        head.appendChild(el("h2", null, m.name));
        head.appendChild(el("span", "tag" + (m.in_rotation ? "" : " out"),
                            m.in_rotation ? "In rotation" : "Shadowing"));
        if (m.next_up) head.appendChild(el("span", "tag next", "Next up"));

        var rot = btn("rot", m.in_rotation ? "Take out of rotation" : "Put in rotation");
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

        // roster controls: the things that used to need a database session
        var acts = el("div", "acts");
        var edit = btn("act", "Edit name");
        edit.addEventListener("click", function () { toggle("rename", m.id); });
        acts.appendChild(edit);

        if (m.in_rotation && !m.next_up) {
          var nx = btn("act", "Give him the next one");
          nx.addEventListener("click", function () {
            save(function () { return call("deacon_make_next", { p_deacon_id: m.id }); },
                 "Putting " + m.name + " next in line…");
          });
          acts.appendChild(nx);
        }

        var lk = btn("act", "New link");
        lk.addEventListener("click", function () { toggle("link", m.id); });
        acts.appendChild(lk);

        var rm = btn("act warnbtn", "Remove");
        rm.addEventListener("click", function () { toggle("remove", m.id); });
        acts.appendChild(rm);

        if (m.email) acts.appendChild(el("span", "mail", m.email));
        card.appendChild(acts);

        if (open && open.id === m.id) {
          if (open.kind === "rename") card.appendChild(renamePanel(m));
          if (open.kind === "link")   card.appendChild(linkPanel(m));
          if (open.kind === "remove") card.appendChild(removePanel(m, roster));
        }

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
            var given = el("td", "when", pretty(f.assigned_on));
            given.setAttribute("data-label", "Given");
            tr.appendChild(given);

            var last = f.last_visit, ago = last ? days(last) : null;
            var cell = el("td", "when");
            cell.setAttribute("data-label", "Last contact");
            cell.appendChild(el("span", (!last || ago > STALE) ? "late" : "ok",
              !last ? "Never" : (WORD[(f.visits && f.visits[0] || {}).kind] || "Contacted") +
                      " " + (ago === 0 ? "today" : ago + "d ago")));
            tr.appendChild(cell);

            var n = (f.visits || []).filter(function (v) { return v.note; })[0];
            var noteCell = el("td", "note", n ? n.note : "\u2014");
            noteCell.setAttribute("data-label", "Note");
            tr.appendChild(noteCell);

            var pickCell = el("td"), pick = el("select", "move");
            pick.setAttribute("aria-label", "Assigned to, for " + f.name);
            var none2 = document.createElement("option");
            none2.value = ""; none2.textContent = "Unassigned — back to the Office";
            pick.appendChild(none2);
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
