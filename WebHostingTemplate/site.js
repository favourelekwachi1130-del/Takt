(function () {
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
  var islandName = document.getElementById("islandName");
  var plan = document.getElementById("demoPlan");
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
    var label = remaining <= 0 ? "Talk complete" : current.segment.title;
    clock.textContent = format(current.left);
    if (islandTime) islandTime.textContent = format(current.left);
    if (islandName) islandName.textContent = remaining <= 0 ? "Done" : current.segment.title;
    name.textContent = label;
    note.textContent = remaining <= 0 ? "Save the recap. The Island clears." : current.segment.note;
    status.textContent = remaining <= 0 ? "Finished" : running ? "Live" : remaining === total ? "Ready" : "Paused";
    start.textContent = remaining <= 0 ? "Run it again" : running ? "Pause" : remaining === total ? "Start" : "Resume";
    if (plan) {
      var rows = plan.querySelectorAll("li");
      for (var i = 0; i < rows.length; i += 1) {
        rows[i].classList.toggle("current", remaining > 0 && i === current.index);
      }
    }
    if (ring) {
      var left = remaining <= 0 ? 0 : current.left;
      var duration = current.segment.seconds || 1;
      ring.style.strokeDashoffset = String(circumference * (1 - left / duration));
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
