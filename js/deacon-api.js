/* The deacon's page talks to Supabase through the same publishable key and SDK the public app
   already uses. Everything it can reach is token-scoped on the database side: the three functions
   below are the whole surface, and each one checks the token before it touches a row.

   The link token IS the credential. It never goes in a URL we log, it is not stored, and it is
   only ever sent in the request body. */
window.CreekDeacon = (function () {
  "use strict";
  var SDK = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.112.4/dist/umd/supabase.min.js';
  var clientPromise = null;

  function loadSdk() {
    if (window.supabase && typeof window.supabase.createClient === 'function') {
      return Promise.resolve(window.supabase.createClient);
    }
    return new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = SDK;
      s.onload = function () {
        var sdk = window.supabase;
        if (sdk && typeof sdk.createClient === 'function') resolve(sdk.createClient);
        else reject(new Error('sdk'));
      };
      s.onerror = function () { reject(new Error('sdk')); };
      document.head.appendChild(s);
    });
  }

  function client() {
    if (clientPromise) return clientPromise;
    var cfg = window.CREEK_CONNECTION_CONFIG || {};
    if (!cfg.enabled || !cfg.supabaseUrl || !cfg.publishableKey) {
      clientPromise = Promise.reject(new Error('not configured'));
      return clientPromise;
    }
    clientPromise = loadSdk().then(function (create) {
      // No session is kept. A deacon is identified by his link, not by a stored login.
      return create(cfg.supabaseUrl, cfg.publishableKey, {
        auth: { persistSession: false, autoRefreshToken: false }
      });
    });
    return clientPromise;
  }

  function call(fn, args) {
    return client()
      .then(function (c) { return c.rpc(fn, args); })
      .then(function (res) { if (res.error) throw res.error; return res.data; });
  }

  return {
    board: function (token) {
      return call('deacon_board', { p_token: token });
    },
    record: function (token, taskId, kind, on) {
      return call('record_deacon_contact', {
        p_token: token, p_task_id: taskId, p_kind: kind, p_visited_on: on, p_note: null
      });
    },
    note: function (token, contactId, note) {
      return call('note_deacon_contact', {
        p_token: token, p_contact_id: contactId, p_note: note
      });
    },
    // The deacon is the one standing on their porch, so he is the one who corrects the record.
    // The database refuses any task that is not his; nothing here is trusted to be in range.
    saveContact: function (token, taskId, f) {
      return call('deacon_save_contact', {
        p_token: token, p_task_id: taskId,
        p_first: f.first, p_last: f.last, p_phone: f.phone, p_email: f.email,
        p_address: f.address, p_city: f.city, p_state: f.state, p_postal: f.postal
      });
    }
  };
})();
