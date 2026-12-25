(function () {
  var root = document.documentElement;
  var stored = null;
  try {
    stored = localStorage.getItem("takt-appearance");
  } catch (error) {
    stored = null;
  }
  var appearance = stored === "dark" ? "dark" : "light";

  function applyAppearance(next) {
    appearance = next === "dark" ? "dark" : "light";
    root.dataset.appearance = appearance;
    var theme = document.querySelector('meta[name="theme-color"]');
    if (theme) theme.setAttribute("content", appearance === "dark" ? "#000000" : "#f5f5f7");
    var buttons = document.querySelectorAll(".appearance button");
    for (var i = 0; i < buttons.length; i += 1) {
      var pressed = buttons[i].getAttribute("data-appearance") === appearance;
      buttons[i].setAttribute("aria-pressed", pressed ? "true" : "false");
    }
    try {
      localStorage.setItem("takt-appearance", appearance);
    } catch (error) {
      /* Private mode can refuse storage. The page still switches. */
    }
    if (window.taktTurnstile && typeof window.taktTurnstile.syncTheme === "function") {
      window.taktTurnstile.syncTheme(appearance);
    }
  }

  applyAppearance(appearance);
  var appearanceButtons = document.querySelectorAll(".appearance button");
  for (var b = 0; b < appearanceButtons.length; b += 1) {
    appearanceButtons[b].addEventListener("click", function (event) {
      applyAppearance(event.currentTarget.getAttribute("data-appearance"));
    });
  }

  var talk = [
    { title: "Opening", seconds: 20, note: "Name the room. Say why you are here." },
    { title: "The point", seconds: 25, note: "One idea. Then stop talking about it." },
    { title: "Close", seconds: 15, note: "Land the line. Leave the silence." }
  ];
  var total = talk.reduce(function (sum, segment) { return sum + segment.seconds; }, 0);
  var remaining = total;
  var running = false;
  var timer = null;
  var starting = false;

  var clock = document.getElementById("demoClock");
  var name = document.getElementById("demoSegment");
  var note = document.getElementById("demoNote");
  var status = document.getElementById("demoStatus");
  var ring = document.getElementById("demoRing");
  var start = document.getElementById("demoStart");
  var islandTime = document.getElementById("islandTime");
  var turnstileSlot = document.getElementById("turnstileWidget");
  var turnstileStatus = document.getElementById("turnstileStatus");
  if (!clock || !start) return;

  var circumference = 2 * Math.PI * 52;
  if (ring) {
    ring.style.strokeDasharray = String(circumference);
    ring.style.strokeDashoffset = "0";
  }

  var turnstileToken = "";
  var widgetId = null;
  var grantExpiresAt = 0;
  var turnstileReady = false;
  var turnstileFailed = false;

  function format(seconds) {
    var whole = Math.max(0, Math.ceil(seconds));
    var m = Math.floor(whole / 60);
    var s = whole % 60;
    return m + ":" + String(s).padStart(2, "0");
  }

  function currentSegment() {
    var elapsed = total - remaining;
    var cursor = 0;
    for (var i = 0; i < talk.length; i += 1) {
      cursor += talk[i].seconds;
      if (elapsed < cursor || i === talk.length - 1) {
        return { index: i, segment: talk[i], left: Math.max(0, cursor - elapsed) };
      }
    }
    return { index: 0, segment: talk[0], left: talk[0].seconds };
  }

  function setTurnstileMessage(text) {
    if (!turnstileStatus) return;
    if (!text) {
      turnstileStatus.hidden = true;
      turnstileStatus.textContent = "";
      return;
    }
    turnstileStatus.hidden = false;
    turnstileStatus.textContent = text;
  }

  function render() {
    var current = currentSegment();
    clock.textContent = format(current.left);
    if (islandTime) islandTime.textContent = format(current.left);
    name.textContent = remaining <= 0 ? "Talk complete" : current.segment.title;
    note.textContent = remaining <= 0 ? "Save the recap. The Island clears." : current.segment.note;
    status.textContent = remaining <= 0 ? "Finished" : running ? "Live" : remaining === total ? "Ready" : "Paused";
    start.textContent = remaining <= 0 ? "Run it again" : running ? "Pause" : remaining === total ? "Start the minute" : "Resume";
    start.disabled = starting;
    if (ring) {
      var progress = 1 - current.left / current.segment.seconds;
      if (remaining <= 0) progress = 1;
      ring.style.strokeDashoffset = String(circumference * (1 - progress));
    }
  }

  function tick() {
    remaining = Math.max(0, remaining - 1);
    if (remaining === 0) {
      running = false;
      clearInterval(timer);
      timer = null;
      grantExpiresAt = 0;
    }
    render();
  }

  function beginClock() {
    if (remaining <= 0) remaining = total;
    running = true;
    if (!timer) timer = setInterval(tick, 1000);
    starting = false;
    setTurnstileMessage("");
    render();
  }

  function needsFreshCheck() {
    return remaining === total || remaining <= 0;
  }

  function grantIsFresh() {
    return grantExpiresAt > Date.now();
  }

  function resetTurnstile() {
    turnstileToken = "";
    if (window.turnstile && widgetId !== null) {
      try {
        window.turnstile.reset(widgetId);
      } catch (error) {
        /* The widget can be gone after a failed load. */
      }
    }
  }

  function loadTurnstileScript() {
    return new Promise(function (resolve, reject) {
      if (window.turnstile) {
        resolve();
        return;
      }
      var existing = document.querySelector('script[data-takt-turnstile="true"]');
      if (existing) {
        existing.addEventListener("load", function () { resolve(); });
        existing.addEventListener("error", function () { reject(new Error("turnstile-script")); });
        return;
      }
      var script = document.createElement("script");
      script.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
      script.async = true;
      script.defer = true;
      script.dataset.taktTurnstile = "true";
      script.onload = function () { resolve(); };
      script.onerror = function () { reject(new Error("turnstile-script")); };
      document.head.appendChild(script);
    });
  }

  function renderWidget(sitekey) {
    if (!turnstileSlot || !window.turnstile) return;
    if (widgetId !== null) {
      try {
        window.turnstile.remove(widgetId);
      } catch (error) {
        turnstileSlot.textContent = "";
      }
    }
    widgetId = window.turnstile.render(turnstileSlot, {
      sitekey: sitekey,
      theme: appearance === "dark" ? "dark" : "light",
      size: "flexible",
      appearance: "interaction-only",
      retry: "auto",
      "refresh-expired": "auto",
      callback: function (token) {
        turnstileToken = token || "";
        turnstileFailed = false;
        setTurnstileMessage("");
      },
      "expired-callback": function () {
        turnstileToken = "";
        grantExpiresAt = 0;
        setTurnstileMessage("The check expired. Start again.");
      },
      "error-callback": function () {
        turnstileToken = "";
        turnstileFailed = true;
        setTurnstileMessage("The check could not load. Try again.");
      },
      "timeout-callback": function () {
        turnstileToken = "";
        turnstileFailed = true;
        setTurnstileMessage("The check timed out. Try again.");
      }
    });
  }

  function prepareTurnstile() {
    if (!turnstileSlot) return Promise.resolve();
    return fetch("/api/turnstile/config", { credentials: "same-origin" })
      .then(function (response) { return response.json().then(function (body) { return { ok: response.ok, body: body }; }); })
      .then(function (result) {
        if (!result.ok || !result.body || !result.body.sitekey) {
          throw new Error("config");
        }
        return loadTurnstileScript().then(function () {
          renderWidget(result.body.sitekey);
          turnstileReady = true;
        });
      })
      .catch(function () {
        turnstileReady = false;
        setTurnstileMessage("The check could not load. Try again.");
      });
  }

  function waitForToken(timeoutMs) {
    return new Promise(function (resolve, reject) {
      var started = Date.now();
      function poll() {
        if (turnstileToken) {
          resolve(turnstileToken);
          return;
        }
        if (turnstileFailed) {
          reject(new Error("token-failed"));
          return;
        }
        if (Date.now() - started > timeoutMs) {
          reject(new Error("token-timeout"));
          return;
        }
        window.setTimeout(poll, 120);
      }
      poll();
    });
  }

  function verifyAndStart() {
    starting = true;
    turnstileFailed = false;
    status.textContent = "Checking";
    start.disabled = true;
    setTurnstileMessage("Checking this visit.");
    var ready = turnstileReady ? Promise.resolve() : prepareTurnstile();
    ready
      .then(function () { return waitForToken(20000); })
      .then(function (token) {
        return fetch("/api/demo/start", {
          method: "POST",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ token: token })
        }).then(function (response) {
          return response.json().then(function (body) {
            return { ok: response.ok, body: body };
          });
        });
      })
      .then(function (result) {
        resetTurnstile();
        if (!result.ok || !result.body || !result.body.ok) {
          var reason = result.body && result.body.error;
          if (reason === "expired" || reason === "expired-or-duplicate") {
            setTurnstileMessage("The check expired. Start again.");
          } else if (reason === "missing-token") {
            setTurnstileMessage("Complete the check, then start.");
          } else {
            setTurnstileMessage("The check did not pass. Try again.");
          }
          starting = false;
          render();
          return;
        }
        grantExpiresAt = Number(result.body.expiresAt) || (Date.now() + 120000);
        if (!grantIsFresh()) {
          setTurnstileMessage("The check expired. Start again.");
          starting = false;
          render();
          return;
        }
        beginClock();
      })
      .catch(function () {
        resetTurnstile();
        setTurnstileMessage("The check did not pass. Try again.");
        starting = false;
        render();
      });
  }

  window.taktTurnstile = {
    syncTheme: function () {
      if (!turnstileReady) return;
      prepareTurnstile();
    }
  };

  start.addEventListener("click", function () {
    if (starting) return;
    if (running) {
      running = false;
      if (timer) {
        clearInterval(timer);
        timer = null;
      }
      render();
      return;
    }
    if (!needsFreshCheck()) {
      running = true;
      if (!timer) timer = setInterval(tick, 1000);
      render();
      return;
    }
    if (grantIsFresh()) {
      beginClock();
      return;
    }
    verifyAndStart();
  });

  prepareTurnstile();
  render();
})();
