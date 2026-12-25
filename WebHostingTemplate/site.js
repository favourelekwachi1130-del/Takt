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
    }
    render();
  }

  start.addEventListener("click", function () {
    if (remaining <= 0) {
      remaining = total;
      running = true;
    } else {
      running = !running;
    }
    if (running && !timer) timer = setInterval(tick, 1000);
    if (!running && timer) {
      clearInterval(timer);
      timer = null;
    }
    render();
  });

  render();
})();
