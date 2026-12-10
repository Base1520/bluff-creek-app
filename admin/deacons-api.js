/* The Office board talks to three staff-only functions: deacon_overview (read), deacon_assign and
   deacon_set_rotation (write). Each one refuses a caller who is not admin or editor, so this file
   adds no access of its own.

   This page stands on its own. An earlier version expected window.CreekOfficeSession.client to be
   handed to it by the signed-in Office, but nothing in the Office ever created that object, so the
   board could never load for anybody. It now builds its own client against the SAME sessionStorage
   key the Office uses (creek-office-auth), which is why clicking through from the sidebar in the
   same tab finds the signed-in session already there. */
window.CreekOffice = (function () {
  "use strict";
  var AUTH_STORAGE_KEY = "creek-office-auth";
  var ready = null;

  function client() {
    if (ready) return ready;
    ready = new Promise(function (resolve, reject) {
      // An Office page may still hand one in; prefer it if it is ever there.
      var handed = window.CreekOfficeSession && window.CreekOfficeSession.client;
      if (handed) return resolve(handed);

      var cfg = window.CREEK_OFFICE_CONFIG;
      if (!cfg || !cfg.supabaseUrl || !cfg.publishableKey) return reject(new Error('CONFIG'));
      if (!window.supabase || !window.supabase.createClient) return reject(new Error('SDK'));

      var db = window.supabase.createClient(cfg.supabaseUrl, cfg.publishableKey, {
        auth: {
          storage: window.sessionStorage,
          storageKey: AUTH_STORAGE_KEY,
          persistSession: true,
          autoRefreshToken: true,
          detectSessionInUrl: false   // no auth callback ever lands on this page
        }
      });
      db.auth.getSession().then(function (res) {
        if (res.error || !res.data || !res.data.session) return reject(new Error('SIGNED_OUT'));
        window.CreekOfficeSession = { client: db };
        resolve(db);
      }).catch(function () { reject(new Error('SIGNED_OUT')); });
    });
    ready.catch(function () { ready = null; });   // let a later call try again
    return ready;
  }

  function rpc(name, args) {
    return client().then(function (c) {
      return c.rpc(name, args || {}).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    });
  }

  return {
    deacons: function () { return rpc('deacon_overview', {}).then(function (d) { return d || []; }); },
    // p_deacon_id null hands the family back to the Office, unassigned.
    assign: function (taskId, deaconId) {
      return rpc('deacon_assign', { p_task_id: taskId, p_deacon_id: deaconId || null });
    },
    setRotation: function (deaconId, inRotation) {
      return rpc('deacon_set_rotation', { p_deacon_id: deaconId, p_in_rotation: !!inRotation });
    }
  };
})();
