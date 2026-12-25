(function () {
  var q = new URLSearchParams(window.location.search);
  var p = q.get("p");
  var openLink = document.getElementById("openLink");
  var payloadHint = document.getElementById("payloadHint");
  if (openLink) {
    openLink.href = window.location.href;
  }
  if (payloadHint) {
    payloadHint.textContent = p
      ? "present (" + p.slice(0, 24) + (p.length > 24 ? "…" : "") + ")"
      : "none — use a shared Takt link";
  }
  var store = document.getElementById("storeLink");
  if (store && store.href.indexOf("APPSTORE_NUMERIC_ID") === -1) {
    store.hidden = false;
    var copy = document.getElementById("storeCopy");
    if (copy) {
      copy.textContent = "Install Takt from the App Store, then open this link again.";
    }
  }
})();
