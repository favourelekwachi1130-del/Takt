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

  (function alignMagSafe() {
    var stage = document.getElementById("magsafeStage");
    if (!stage) return;
    var phone = stage.querySelector(".magsafe-phone");
    var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
    var waveTimer = null;
    var snapTimer = null;

    function clearWaveTimer() {
      if (waveTimer) {
        window.clearTimeout(waveTimer);
        waveTimer = null;
      }
    }

    function clearSnapTimer() {
      if (snapTimer) {
        window.clearTimeout(snapTimer);
        snapTimer = null;
      }
    }

    function rest() {
      clearWaveTimer();
      stage.classList.remove("is-away", "is-snapping");
      stage.classList.add("is-seated", "is-linked");
      if (reduce.matches) {
        stage.classList.add("is-live");
        return;
      }
      waveTimer = window.setTimeout(function () {
        stage.classList.add("is-live");
        waveTimer = null;
      }, 920);
    }

    function play() {
      if (visitLocked()) {
        hold();
        return;
      }
      if (reduce.matches) {
        rest();
        return;
      }
      clearWaveTimer();
      clearSnapTimer();
      stage.classList.remove("is-seated", "is-snapping", "is-linked", "is-live");
      stage.classList.add("is-away");
      void stage.offsetWidth;
      stage.classList.remove("is-away");
      stage.classList.add("is-snapping");
    }

    function visitLocked() {
      return document.body.classList.contains("visit-locked");
    }

    function hold() {
      clearWaveTimer();
      clearSnapTimer();
      stage.classList.remove("is-seated", "is-snapping", "is-linked", "is-live");
      stage.classList.add("is-away");
    }

    function playOnLoad() {
      if (visitLocked()) {
        hold();
        return;
      }
      if (reduce.matches) {
        rest();
        return;
      }
      hold();
      snapTimer = window.setTimeout(function () {
        snapTimer = null;
        play();
      }, 420);
    }

    if (phone) {
      phone.addEventListener("animationend", function (event) {
        if (event.animationName !== "magsafe-snap") return;
        rest();
      });
    }

    stage.addEventListener("click", function () {
      if (visitLocked()) return;
      play();
    });

    if (reduce.addEventListener) {
      reduce.addEventListener("change", function () {
        if (reduce.matches) rest();
      });
    }

    window.taktMagSafe = {
      playWhenVisible: playOnLoad,
      hold: hold
    };

    if (document.readyState === "complete") {
      playOnLoad();
    } else {
      window.addEventListener("load", playOnLoad);
    }
  })();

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
  var verifying = false;
  var visitVerified = false;
  var productionHost = location.hostname === "takt-it.com" || location.hostname === "www.takt-it.com";

  function ensureVisitGate() {
    var gate = document.getElementById("visitGate");
    if (gate) return gate;
    gate = document.createElement("div");
    gate.className = "visit-gate";
    gate.id = "visitGate";
    gate.setAttribute("role", "dialog");
    gate.setAttribute("aria-modal", "true");
    gate.setAttribute("aria-labelledby", "visitGateTitle");
    var card = document.createElement("div");
    card.className = "visit-gate-card";
    var title = document.createElement("p");
    title.id = "visitGateTitle";
    title.textContent = "Confirm this visit";
    var slot = document.createElement("div");
    slot.id = "turnstileWidget";
    slot.className = "turnstile-slot";
    var status = document.createElement("p");
    status.className = "turnstile-status";
    status.id = "turnstileStatus";
    status.textContent = "Checking this visit.";
    card.appendChild(title);
    card.appendChild(slot);
    card.appendChild(status);
    gate.appendChild(card);
    document.body.appendChild(gate);
    return gate;
  }

  var magSafePublic = !!document.getElementById("magsafeStage");
  var privacyPublic = document.body && document.body.getAttribute("data-privacy-public") === "true";
  var visitGate = magSafePublic || privacyPublic ? null : ensureVisitGate();
  var turnstileSlot = document.getElementById("turnstileWidget");
  var turnstileStatus = document.getElementById("turnstileStatus");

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

  function lockVisit() {
    visitVerified = false;
    grantExpiresAt = 0;
    if (visitGate) visitGate.hidden = false;
    document.body.classList.add("visit-locked");
    if (window.taktMagSafe && typeof window.taktMagSafe.hold === "function") {
      window.taktMagSafe.hold();
    }
    if (window.taktDuoPairs && typeof window.taktDuoPairs.hold === "function") {
      window.taktDuoPairs.hold();
    }
  }

  function unlockVisit() {
    visitVerified = true;
    if (visitGate) visitGate.hidden = true;
    document.body.classList.remove("visit-locked");
    setTurnstileMessage("");
    if (window.taktMagSafe && typeof window.taktMagSafe.playWhenVisible === "function") {
      window.taktMagSafe.playWhenVisible();
    }
    if (window.taktDuoPairs && typeof window.taktDuoPairs.playWhenVisible === "function") {
      window.taktDuoPairs.playWhenVisible();
    }
    if (typeof window.taktDuoViewerBoot === "function") {
      window.taktDuoViewerBoot();
    }
  }

  function noteActivity() {
    lastActivityAt = Date.now();
  }

  function idleExpired() {
    return Date.now() - lastActivityAt > idleTtlMs;
  }

  function grantIsFresh() {
    return visitVerified && grantExpiresAt > Date.now() && !idleExpired();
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
    lockVisit();
    turnstileToken = "";
    resetTurnstile();
    if (message) setTurnstileMessage(message);
    prepareTurnstile();
  }

  function rapidRetry() {
    var now = Date.now();
    recentStarts = recentStarts.filter(function (stamp) { return now - stamp < RAPID_WINDOW_MS; });
    recentStarts.push(now);
    return recentStarts.length >= RAPID_LIMIT;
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
      appearance: "always",
      retry: "auto",
      "refresh-expired": "auto",
      callback: function (token) {
        turnstileToken = token || "";
        turnstileFailed = false;
        setTurnstileMessage("Checking this visit.");
        verifyVisit();
      },
      "expired-callback": function () {
        rearmCheck("The check expired. Confirm this visit again.");
      },
      "error-callback": function () {
        turnstileToken = "";
        turnstileFailed = true;
        lockVisit();
        setTurnstileMessage("The check could not load. Try again.");
      },
      "timeout-callback": function () {
        turnstileToken = "";
        turnstileFailed = true;
        lockVisit();
        setTurnstileMessage("The check timed out. Try again.");
      }
    });
  }

  function prepareTurnstile() {
    lockVisit();
    if (!turnstileSlot) {
      setTurnstileMessage("The check could not load. Try again.");
      return Promise.resolve();
    }
    return fetch("/api/turnstile/config", { credentials: "same-origin" })
      .then(function (response) { return response.json().then(function (body) { return { ok: response.ok, status: response.status, body: body }; }); })
      .then(function (result) {
        if (result.status === 429) {
          throw new Error("rate-limited");
        }
        if (!result.ok || !result.body || !result.body.sitekey) {
          throw new Error("config");
        }
        if (productionHost && String(result.body.sitekey).indexOf("1x0000") === 0) {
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
        lockVisit();
        if (error && error.message === "rate-limited") {
          setTurnstileMessage("Too many checks. Wait a minute, then try again.");
          return;
        }
        setTurnstileMessage("The check could not load. Try again.");
      });
  }

  function visitChallengePage() {
    return document.body && document.body.getAttribute("data-visit-challenge") === "true";
  }

  function applyGrant(body) {
    if (body && body.idleTtlSeconds) {
      idleTtlMs = Number(body.idleTtlSeconds) * 1000;
    }
    grantExpiresAt = Number(body && body.expiresAt) || (Date.now() + idleTtlMs);
    failedStarts = 0;
    if (visitChallengePage()) {
      location.reload();
      return;
    }
    unlockVisit();
    noteActivity();
  }

  function verifyVisit() {
    if (verifying || !turnstileToken) return;
    verifying = true;
    fetch("/api/turnstile/verify", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ token: turnstileToken })
    })
      .then(function (response) {
        return response.json().then(function (body) {
          return { ok: response.ok, status: response.status, body: body };
        });
      })
      .then(function (result) {
        verifying = false;
        resetTurnstile();
        if (result.status === 429) {
          lockVisit();
          setTurnstileMessage("Too many checks. Wait a minute, then try again.");
          return;
        }
        if (!result.ok || !result.body || !result.body.ok || !result.body.verified) {
          failedStarts += 1;
          lockVisit();
          if (failedStarts >= FAIL_LIMIT) {
            rearmCheck("Several checks failed. Complete a new check.");
          } else {
            setTurnstileMessage("The check did not pass. Try again.");
            prepareTurnstile();
          }
          return;
        }
        applyGrant(result.body);
      })
      .catch(function () {
        verifying = false;
        lockVisit();
        setTurnstileMessage("The check did not pass. Try again.");
      });
  }

  function checkSession() {
    return fetch("/api/turnstile/session", { credentials: "same-origin" })
      .then(function (response) { return response.json().then(function (body) { return { ok: response.ok, body: body }; }); })
      .then(function (result) {
        if (result.ok && result.body && result.body.verified) {
          applyGrant(result.body);
          return true;
        }
        return false;
      })
      .catch(function () {
        return false;
      });
  }

  function watchIdle() {
    if (running || starting || verifying) return;
    if (visitVerified && idleExpired()) {
      rearmCheck("This visit went idle. Confirm this visit again.");
    }
  }

  window.taktTurnstile = {
    syncTheme: function () {
      if (!turnstileReady || visitVerified) return;
      prepareTurnstile();
    }
  };

  document.addEventListener("pointerdown", noteActivity, { passive: true });
  document.addEventListener("keydown", noteActivity);
  document.addEventListener("visibilitychange", function () {
    if (document.visibilityState === "visible") watchIdle();
  });
  window.setInterval(watchIdle, 15000);

  if (!magSafePublic) {
    if (visitChallengePage()) {
      lockVisit();
    } else if (visitGate) {
      visitGate.hidden = true;
      document.body.classList.remove("visit-locked");
    }
    checkSession().then(function (verified) {
      if (!verified) prepareTurnstile();
    });
  }

  (function alignDuoPairs() {
    var pairs = document.querySelectorAll("[data-duo-pair]");
    if (!pairs.length) return;
    var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
    var states = [];

    function visitLocked() {
      return document.body.classList.contains("visit-locked");
    }

    function setOpen(state, open) {
      state.open = open;
      state.pair.classList.toggle("is-open", open);
      state.button.setAttribute("aria-pressed", open ? "true" : "false");
      state.button.setAttribute(
        "aria-label",
        open ? state.closeLabel : state.openLabel
      );
      if (state.caption) {
        state.caption.textContent = open ? state.openCaption : state.closedCaption;
      }
    }

    function stopBounce(state) {
      if (state.timer) {
        window.clearTimeout(state.timer);
        state.timer = null;
      }
      if (state.animation) {
        state.animation.cancel();
        state.animation = null;
      }
      state.bouncing = false;
    }

    function bounceOnce(state) {
      if (reduce.matches || state.open || visitLocked() || document.hidden) return;
      stopBounce(state);
      state.bouncing = true;
      state.animation = state.button.animate(
        [
          { transform: "translate3d(0, 0, 0) rotate(0deg)" },
          { transform: "translate3d(-18%, -6px, 0) rotate(-3deg)", offset: 0.38 },
          { transform: "translate3d(-8%, 2px, 0) rotate(-1deg)", offset: 0.62 },
          { transform: "translate3d(-16%, -3px, 0) rotate(-2.4deg)", offset: 0.8 },
          { transform: "translate3d(0, 0, 0) rotate(0deg)" }
        ],
        { duration: 920, easing: "cubic-bezier(0.22, 0.72, 0.18, 1)" }
      );
      state.animation.onfinish = function () {
        state.bouncing = false;
        state.animation = null;
        schedule(state, 2400);
      };
    }

    function schedule(state, delay) {
      if (state.timer) window.clearTimeout(state.timer);
      state.timer = window.setTimeout(function () {
        state.timer = null;
        bounceOnce(state);
      }, delay);
    }

    function catchPair(state) {
      if (visitLocked()) return;
      if (state.open) {
        stopBounce(state);
        setOpen(state, false);
        if (!reduce.matches) schedule(state, 1600);
        return;
      }
      stopBounce(state);
      setOpen(state, true);
    }

    for (var i = 0; i < pairs.length; i += 1) {
      (function (pair) {
        var button = pair.querySelector(".duo-pair-front");
        var caption = pair.querySelector("[data-duo-caption]");
        if (!button) return;
        var state = {
          pair: pair,
          button: button,
          caption: caption,
          open: false,
          bouncing: false,
          caught: false,
          timer: null,
          animation: null,
          openLabel: button.getAttribute("aria-label") || "Show Takt on iPhone Duo",
          closeLabel: "Show the previous Takt screen",
          closedCaption: caption ? caption.getAttribute("data-closed") || caption.textContent : "",
          openCaption: caption ? caption.getAttribute("data-open") || caption.textContent : ""
        };
        button.addEventListener("pointerdown", function () {
          if (!state.bouncing) return;
          state.caught = true;
          catchPair(state);
        });
        button.addEventListener("click", function () {
          if (state.caught) {
            state.caught = false;
            return;
          }
          catchPair(state);
        });
        states.push(state);
      })(pairs[i]);
    }

    function playWhenVisible() {
      if (visitLocked() || reduce.matches) return;
      for (var s = 0; s < states.length; s += 1) {
        if (!states[s].open) schedule(states[s], 700 + s * 380);
      }
    }

    function hold() {
      for (var s = 0; s < states.length; s += 1) stopBounce(states[s]);
    }

    if (reduce.addEventListener) {
      reduce.addEventListener("change", function () {
        if (reduce.matches) hold();
        else playWhenVisible();
      });
    }
    document.addEventListener("visibilitychange", function () {
      if (document.hidden) hold();
      else playWhenVisible();
    });

    window.taktDuoPairs = {
      playWhenVisible: playWhenVisible,
      hold: hold
    };

    if (!visitLocked()) playWhenVisible();
  })();

  (function alignDuoStage() {
    var stage = document.querySelector("[data-duo-stage]");
    if (!stage) return;
    var tabs = stage.querySelectorAll("[data-duo-mode]");
    var caption = stage.querySelector("[data-duo-stage-caption]");
    var copy = document.getElementById("duo-mode-copy");
    if (!tabs.length) return;

    function selectMode(next, focusTab) {
      var mode = next.getAttribute("data-duo-mode");
      stage.setAttribute("data-mode", mode);
      for (var i = 0; i < tabs.length; i += 1) {
        var selected = tabs[i] === next;
        tabs[i].setAttribute("aria-selected", selected ? "true" : "false");
        tabs[i].tabIndex = selected ? 0 : -1;
      }
      if (caption) caption.textContent = next.getAttribute("data-caption") || next.textContent;
      if (copy) {
        copy.textContent = next.getAttribute("data-copy") || "";
        copy.setAttribute("aria-labelledby", next.id);
      }
      if (window.taktDuoViewer && typeof window.taktDuoViewer.setMode === "function") {
        window.taktDuoViewer.setMode(mode);
      }
      var hint = stage.querySelector("[data-duo-hint]");
      if (hint) hint.classList.add("interacted");
      if (focusTab) next.focus();
    }

    stage.addEventListener("takt-duo-mode", function (event) {
      var mode = event.detail && event.detail.mode;
      var next = stage.querySelector('[data-duo-mode="' + mode + '"]');
      if (next) selectMode(next, false);
    });

    for (var t = 0; t < tabs.length; t += 1) {
      tabs[t].addEventListener("pointerdown", function (event) {
        selectMode(event.currentTarget, false);
      });
      tabs[t].addEventListener("click", function (event) {
        selectMode(event.currentTarget, false);
      });
      tabs[t].addEventListener("keydown", function (event) {
        var index = Array.prototype.indexOf.call(tabs, event.currentTarget);
        var nextIndex = index;
        if (event.key === "ArrowRight" || event.key === "ArrowDown") nextIndex = (index + 1) % tabs.length;
        else if (event.key === "ArrowLeft" || event.key === "ArrowUp") nextIndex = (index - 1 + tabs.length) % tabs.length;
        else if (event.key === "Home") nextIndex = 0;
        else if (event.key === "End") nextIndex = tabs.length - 1;
        else return;
        event.preventDefault();
        selectMode(tabs[nextIndex], true);
      });
    }
  })();

  var clock = document.getElementById("demoClock");
  var name = document.getElementById("demoSegment");
  var note = document.getElementById("demoNote");
  var status = document.getElementById("demoStatus");
  var ring = document.getElementById("demoRing");
  var start = document.getElementById("demoStart");
  var islandTime = document.getElementById("islandTime");
  if (!clock || !start) return;

  var circumference = 2 * Math.PI * 52;
  if (ring) {
    ring.style.strokeDasharray = String(circumference);
    ring.style.strokeDashoffset = "0";
  }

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
    render();
  }

  function noteFailedStart(message) {
    failedStarts += 1;
    if (failedStarts >= FAIL_LIMIT) {
      rearmCheck("Several checks failed. Complete a new check, then start.");
    } else {
      rearmCheck(message);
    }
    starting = false;
    render();
  }

  function startWithGrant() {
    starting = true;
    status.textContent = "Checking";
    start.disabled = true;
    fetch("/api/demo/start", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({})
    })
      .then(function (response) {
        return response.json().then(function (body) {
          return { ok: response.ok, status: response.status, body: body };
        });
      })
      .then(function (result) {
        if (result.status === 429) {
          noteFailedStart("Too many starts. Wait a minute, then try again.");
          return;
        }
        if (!result.ok || !result.body || !result.body.ok) {
          noteFailedStart("The check did not pass. Try again.");
          return;
        }
        applyGrant(result.body);
        beginClock();
      })
      .catch(function () {
        noteFailedStart("The check did not pass. Try again.");
      });
  }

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
    if (!grantIsFresh()) {
      rearmCheck("Confirm this visit, then start.");
      return;
    }
    if (remaining > 0 && remaining < total) {
      running = true;
      if (!timer) timer = setInterval(tick, 1000);
      render();
      return;
    }
    if (rapidRetry()) {
      rearmCheck("Too many starts. Complete the check again.");
      return;
    }
    startWithGrant();
  });

  render();
})();
