// Plays the terminal demo on the home page. The HTML holds the whole session, so
// the page reads the same without this file. Every frame is a function of one
// clock, `time`: pausing, replaying and jumping to a step only change the clock.
document.addEventListener("DOMContentLoaded", function () {
  "use strict";

  var TYPE = 28; // ms per typed character
  var LINE = 70; // ms between two lines of output
  var REST = 200; // ms between the last typed character and Enter

  var log = document.getElementById("log");
  var playback = document.getElementById("playback");
  var copy = document.getElementById("copy");
  var reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
  var clock = 0;

  // On a typed line, data-wait is the pause at the prompt before the typing; on
  // an output line it is the time the command takes to answer.
  var lines = Array.from(log.querySelectorAll(".line"), function (node) {
    var typed = node.querySelector(".typed");
    var wait = Number(node.dataset.wait) || 0;
    var line = { node: node, typed: typed, text: "", shown: null };
    if (typed) {
      line.text = typed.textContent;
      line.start = clock + LINE;
      line.typeAt = line.start + wait;
      clock = line.typeAt + line.text.length * TYPE + REST;
    } else {
      line.start = clock + Math.max(wait, LINE);
      clock = line.start;
    }
    return line;
  });
  var duration = clock;

  var chapters = Array.from(document.querySelectorAll("#chapters a"), function (link) {
    var first = document.getElementById(link.hash.slice(1));
    var line = lines.find(function (candidate) { return candidate.node === first; });
    return { link: link, start: line.typeAt, end: duration };
  });
  chapters.forEach(function (chapter, i) {
    if (i > 0) { chapters[i - 1].end = chapter.start; }
  });

  var time = 0;
  var playing = false;
  var last = null;

  function render() {
    var live = null;
    var changed = false;
    lines.forEach(function (line) {
      var visible = time >= line.start;
      if (line.node.hidden === visible) {
        line.node.hidden = !visible;
        changed = true;
      }
      if (visible) { live = line; }
      if (line.typed) {
        var count = Math.max(0, Math.min(line.text.length, Math.floor((time - line.typeAt) / TYPE)));
        if (count !== line.shown) {
          line.typed.textContent = line.text.slice(0, count);
          line.shown = count;
          changed = true;
        }
      }
    });
    lines.forEach(function (line) {
      line.node.classList.toggle("live", line === live);
    });
    chapters.forEach(function (chapter, i) {
      var progress = (time - chapter.start) / (chapter.end - chapter.start);
      progress = Math.max(0, Math.min(1, progress));
      // The first step is current from the start, while its prompt still waits.
      var current = time < chapter.end && (i === 0 || time >= chapter.start);
      if (time >= duration) { current = i === chapters.length - 1; }
      chapter.link.style.setProperty("--progress", progress);
      if (current) {
        chapter.link.setAttribute("aria-current", "step");
      } else {
        chapter.link.removeAttribute("aria-current");
      }
    });
    if (changed) { log.scrollTop = log.scrollHeight; }
    playback.textContent = playing ? "Pause" : time >= duration ? "Replay" : "Play";
  }

  function frame(now) {
    if (!playing) { return; }
    // A background tab gets no frames; the cap keeps it from skipping ahead.
    if (last !== null) { time = Math.min(duration, time + Math.min(now - last, 100)); }
    last = now;
    if (time >= duration) { playing = false; }
    render();
    if (playing) { requestAnimationFrame(frame); }
  }

  function play() {
    if (playing) { return; }
    playing = true;
    last = null;
    requestAnimationFrame(frame);
  }

  playback.addEventListener("click", function () {
    if (playing) {
      playing = false;
    } else {
      if (time >= duration) { time = 0; }
      play();
    }
    render();
  });

  chapters.forEach(function (chapter) {
    chapter.link.addEventListener("click", function (event) {
      event.preventDefault();
      if (reduced.matches) {
        // No motion: show the step finished. One ms later is the next step.
        playing = false;
        time = chapter.end - (chapter.end < duration ? 1 : 0);
      } else {
        time = chapter.start;
        play();
      }
      render();
      // On a phone the steps sit below the terminal.
      log.closest(".terminal").scrollIntoView({ block: "nearest" });
    });
  });

  var copyTimer;
  copy.addEventListener("click", function () {
    var source = document.getElementById("install-command");
    function report(label) {
      copy.textContent = label;
      clearTimeout(copyTimer);
      copyTimer = setTimeout(function () { copy.textContent = "Copy"; }, 2000);
    }
    function select() {
      window.getSelection().selectAllChildren(source);
      report("Selected");
    }
    if (!navigator.clipboard) { select(); return; }
    navigator.clipboard.writeText(source.textContent).then(function () { report("Copied"); }, select);
  });

  playback.hidden = false;
  copy.hidden = false;
  if (reduced.matches) { time = duration; } else { play(); }
  render();
});
