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

  var IDLE_TTL_MS = 300000;
  var RAPID_WINDOW_MS = 8000;
  var RAPID_LIMIT = 3;
  var FAIL_LIMIT = 3;
  var turnstileToken = "";
  var widgetId = null;
  var grantExpiresAt = 0;
  var idleTtlMs = IDLE_TTL_MS;
  var lastActivityAt = Date.now();
  var turnstileReady = false;
  var turnstileFailed = false;
  var failedStarts = 0;
  var recentStarts = [];
  var idleWatch = null;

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

  function noteActivity() {
    lastActivityAt = Date.now();
  }

  function idleExpired() {
    return Date.now() - lastActivityAt > idleTtlMs;
  }

  function grantIsFresh() {
    return grantExpiresAt > Date.now() && !idleExpired();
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

  function rearmCheck(message) {
    grantExpiresAt = 0;
    turnstileToken = "";
    resetTurnstile();
    if (message) setTurnstileMessage(message);
  }

  function rapidRetry() {
    var now = Date.now();
    recentStarts = recentStarts.filter(function (stamp) { return now - stamp < RAPID_WINDOW_MS; });
    recentStarts.push(now);
    return recentStarts.length >= RAPID_LIMIT;
  }

  function tick() {
    remaining = Math.max(0, remaining - 1);
    noteActivity();
    if (remaining === 0) {
      running = false;
      clearInterval(timer);
      timer = null;
    }
    render();
  }

  function beginClock() {
    if (remaining <= 0) remaining = total;
    running = true;
    noteActivity();
    if (!timer) timer = setInterval(tick, 1000);
    starting = false;
    setTurnstileMessage("");
    render();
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
        rearmCheck("The check expired. Start again.");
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
      .then(function (response) { return response.json().then(function (body) { return { ok: response.ok, status: response.status, body: body }; }); })
      .then(function (result) {
        if (result.status === 429) {
          throw new Error("rate-limited");
        }
        if (!result.ok || !result.body || !result.body.sitekey) {
          throw new Error("config");
        }
        if (result.body.idleTtlSeconds) {
          idleTtlMs = Number(result.body.idleTtlSeconds) * 1000;
        }
        return loadTurnstileScript().then(function () {
          renderWidget(result.body.sitekey);
          turnstileReady = true;
        });
      })
      .catch(function (error) {
        turnstileReady = false;
        if (error && error.message === "rate-limited") {
          setTurnstileMessage("Too many checks. Wait a minute, then start again.");
          return;
        }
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

  function noteFailedStart(message) {
    failedStarts += 1;
    resetTurnstile();
    if (failedStarts >= FAIL_LIMIT) {
      rearmCheck("Several checks failed. Complete a new check, then start.");
    } else {
      setTurnstileMessage(message);
    }
    starting = false;
    render();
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
            return { ok: response.ok, status: response.status, body: body };
          });
        });
      })
      .then(function (result) {
        resetTurnstile();
        if (result.status === 429) {
          noteFailedStart("Too many starts. Wait a minute, then try again.");
          return;
        }
        if (!result.ok || !result.body || !result.body.ok) {
          var reason = result.body && result.body.error;
          if (reason === "expired" || reason === "expired-or-duplicate") {
            noteFailedStart("The check expired. Start again.");
          } else if (reason === "missing-token") {
            noteFailedStart("Complete the check, then start.");
          } else {
            noteFailedStart("The check did not pass. Try again.");
          }
          return;
        }
        failedStarts = 0;
        recentStarts = [];
        if (result.body.idleTtlSeconds) {
          idleTtlMs = Number(result.body.idleTtlSeconds) * 1000;
        }
        grantExpiresAt = Number(result.body.expiresAt) || (Date.now() + idleTtlMs);
        if (!grantIsFresh()) {
          noteFailedStart("The check expired. Start again.");
          return;
        }
        beginClock();
      })
      .catch(function () {
        noteFailedStart("The check did not pass. Try again.");
      });
  }

  function watchIdle() {
    if (running || starting) return;
    if (grantExpiresAt && idleExpired()) {
      rearmCheck("This visit went idle. Start again.");
      render();
    }
  }

  window.taktTurnstile = {
    syncTheme: function () {
      if (!turnstileReady) return;
      prepareTurnstile();
    }
  };

  start.addEventListener("click", function () {
    if (starting) return;
    noteActivity();
    if (running) {
      running = false;
      if (timer) {
        clearInterval(timer);
        timer = null;
      }
      render();
      return;
    }
    if (remaining > 0 && remaining < total) {
      if (grantIsFresh()) {
        running = true;
        if (!timer) timer = setInterval(tick, 1000);
        render();
        return;
      }
      rearmCheck("This visit went idle. Start again.");
      verifyAndStart();
      return;
    }
    if (grantIsFresh() && !rapidRetry()) {
      beginClock();
      return;
    }
    if (rapidRetry()) {
      rearmCheck("Too many starts. Complete the check again.");
    }
    verifyAndStart();
  });

  document.addEventListener("pointerdown", noteActivity, { passive: true });
  document.addEventListener("keydown", noteActivity);
  document.addEventListener("visibilitychange", function () {
    if (document.visibilityState === "visible") watchIdle();
  });
  idleWatch = window.setInterval(watchIdle, 15000);

  (function alignMagSafe() {
    var stage = document.getElementById("magsafeStage");
    if (!stage) return;
    var phone = stage.querySelector(".magsafe-phone");
    var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
    var played = false;

    function rest() {
      stage.classList.remove("is-away", "is-snapping");
      stage.classList.add("is-seated");
    }

    function play() {
      if (reduce.matches) {
        rest();
        return;
      }
      stage.classList.remove("is-seated", "is-snapping");
      stage.classList.add("is-away");
      void stage.offsetWidth;
      stage.classList.remove("is-away");
      stage.classList.add("is-snapping");
    }

    if (phone) {
      phone.addEventListener("animationend", function (event) {
        if (event.animationName !== "magsafe-snap") return;
        rest();
      });
    }

    stage.addEventListener("click", function () {
      play();
    });

    if (reduce.addEventListener) {
      reduce.addEventListener("change", function () {
        if (reduce.matches) rest();
      });
    }

    if ("IntersectionObserver" in window) {
      var watcher = new IntersectionObserver(
        function (entries) {
          if (played || !entries[0] || !entries[0].isIntersecting) return;
          played = true;
          play();
          watcher.disconnect();
        },
        { threshold: 0.45 }
      );
      watcher.observe(stage);
    } else if (!reduce.matches) {
      played = true;
      play();
    } else {
      rest();
    }
  })();

  render();
})();
