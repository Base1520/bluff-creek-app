/* The Office board reads private.deacon_overview() through the signed-in staff session.
   The function refuses anyone who is not staff, so this adds no access of its own. */
window.CreekOffice = (function () {
  "use strict";
  function call() {
    var c = window.CreekOfficeSession && window.CreekOfficeSession.client;
    if (!c) return Promise.reject(new Error('no office session'));
    return c.rpc('deacon_overview', {}).then(function (res) {
      if (res.error) throw res.error;
      return res.data || [];
    });
  }
  return { deacons: call };
})();
