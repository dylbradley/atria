// The matchmaking bug from explore_tests.blood, with you choosing the order.
const script = ["Ana searches", "Ana cancels", "Ana searches again"];
const $ = (id) => document.getElementById(id);
let careful = false;
let game;

function restart() {
  game = { sent: 0, searches: 0, looking: 0, matched: 0, jobs: [], story: [], broken: false };
  draw();
}

function ana() {
  const step = game.sent++;
  game.story.push(script[step]);
  if (step === 1) {
    if (careful) game.jobs = game.jobs.filter((n) => n !== game.looking);
    game.looking = 0;
    return;
  }
  if (game.looking) return;
  game.looking = ++game.searches;
  game.matched = 0;
  game.jobs.push(game.looking);
}

function finish(search) {
  game.jobs = game.jobs.filter((n) => n !== search);
  game.story.push(`search ${search} finds a match`);
  if (game.looking) game.matched = search;
}

function play(move) {
  move();
  game.broken = Boolean(game.matched && game.looking && game.matched !== game.looking);
  draw();
  const next = $("choices").querySelector("button");
  if (next) next.focus({ preventScroll: true });
}

function choice(label, move) {
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = label;
  button.addEventListener("click", move);
  return button;
}

function draw() {
  const choices = [];
  if (!game.broken) {
    if (game.sent < script.length) choices.push(choice(script[game.sent], () => play(ana)));
    for (const n of game.jobs) choices.push(choice(`search ${n} finds a match`, () => play(() => finish(n))));
  }
  const over = choices.length === 0;
  if (over) choices.push(choice("start again", () => { restart(); $("choices").querySelector("button").focus({ preventScroll: true }); }));
  $("choices").replaceChildren(...choices);

  $("story").replaceChildren(...game.story.map((line, i) => {
    const item = document.createElement("li");
    item.textContent = line;
    if (game.broken && i === game.story.length - 1) item.className = "bad";
    return item;
  }));
  const looking = game.looking ? `search ${game.looking} is the one she wants` : "she isn't looking";
  $("state").textContent = game.matched ? `${looking}, and she's in the match from search ${game.matched}` : looking;

  const verdict = $("verdict");
  verdict.className = game.broken ? "broken" : "";
  verdict.textContent = game.broken
    ? `Broken in ${game.story.length} steps. Ana is in a match she cancelled.`
    : over
      ? careful ? "It held. A cancelled search can't come back, so try as you like." : "It held this time. Try another order."
      : "";
}

for (const button of document.querySelectorAll("[data-mode]")) {
  button.addEventListener("click", () => {
    careful = button.dataset.mode === "careful";
    for (const b of document.querySelectorAll("[data-mode]")) b.setAttribute("aria-pressed", String(b === button));
    restart();
  });
}

$("hold").hidden = false;
// A page can't reach the animation inside an <img>, so show a copy of the picture without it.
$("hold").addEventListener("click", async () => {
  if ($("hold").textContent === "beat again") {
    URL.revokeObjectURL($("art").src);
    $("art").src = "heart.svg";
    $("hold").textContent = "hold still";
    return;
  }
  const svg = await (await fetch("heart.svg")).text();
  const still = svg.replace("</style>", ".heart,.pulse{animation:none}</style>");
  $("art").src = URL.createObjectURL(new Blob([still], { type: "image/svg+xml" }));
  $("hold").textContent = "beat again";
});

$("copy").addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText($("cmd").textContent);
    $("copy").textContent = "copied";
  } catch {
    getSelection().selectAllChildren($("cmd"));
    $("copy").textContent = "selected";
  }
  setTimeout(() => { $("copy").textContent = "copy"; }, 1500);
});

restart();
