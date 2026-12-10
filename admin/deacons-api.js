/* The Office board reads private.deacon_overview() through the signed-in staff session.
   deacon_assign and deacon_set_rotation are the two staff-only writes. Every one of the three
   refuses a caller who is not admin or editor, so this file adds no access of its own. */
window.CreekOffice = (function () {
  "use strict";
  function client() {
    var c = window.CreekOfficeSession && window.CreekOfficeSession.client;
    if (!c) throw new Error('no office session');
    return c;
  }
  function rpc(name, args) {
    try {
      return client().rpc(name, args || {}).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    } catch (e) { return Promise.reject(e); }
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
