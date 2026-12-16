/* An eye on every password box in the office.
   Staff type these on phones and on an office desktop, and a password you cannot see is the
   single most common reason somebody gives up at the sign-in screen. Any input[type=password]
   on the page gets the toggle; nothing has to be wired up per form. */
(function () {
  "use strict";

  var EYE = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" ' +
    'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
    '<path d="M1.5 12S5 5.5 12 5.5 22.5 12 22.5 12 19 18.5 12 18.5 1.5 12 1.5 12Z"/>' +
    '<circle cx="12" cy="12" r="3.2"/></svg>';

  var EYE_OFF = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" ' +
    'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
    '<path d="M9.9 5.7A9.8 9.8 0 0 1 12 5.5c7 0 10.5 6.5 10.5 6.5a18 18 0 0 1-3.6 4.3"/>' +
    '<path d="M6.3 7.8A17.6 17.6 0 0 0 1.5 12S5 18.5 12 18.5a9.9 9.9 0 0 0 4-.8"/>' +
    '<path d="M9.8 9.9a3.2 3.2 0 0 0 4.4 4.4"/><path d="M3 3l18 18"/></svg>';

  function add(input) {
    if (input.getAttribute("data-peek")) return;
    input.setAttribute("data-peek", "1");

    var box = document.createElement("span");
    box.className = "pw";
    input.parentNode.insertBefore(box, input);
    box.appendChild(input);

    var b = document.createElement("button");
    b.type = "button";                 // never submits the form it sits in
    b.className = "peek";
    b.innerHTML = EYE;
    b.setAttribute("aria-label", "Show password");
    b.setAttribute("aria-pressed", "false");
    b.setAttribute("title", "Show password");

    b.addEventListener("click", function () {
      var wasShowing = input.type === "text";
      input.type = wasShowing ? "password" : "text";
      b.innerHTML = wasShowing ? EYE : EYE_OFF;
      var label = wasShowing ? "Show password" : "Hide password";
      b.setAttribute("aria-label", label);
      b.setAttribute("title", label);
      b.setAttribute("aria-pressed", wasShowing ? "false" : "true");
      input.focus();
      // put the cursor back at the end rather than at the start after the type swap
      var v = input.value; input.value = ""; input.value = v;
    });

    box.appendChild(b);
  }

  function scan() {
    var list = document.querySelectorAll('input[type="password"]');
    for (var i = 0; i < list.length; i++) add(list[i]);
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", scan);
  else scan();
})();
