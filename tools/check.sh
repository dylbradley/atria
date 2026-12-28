#!/usr/bin/env bash
# Everything that has to pass before a change is done: check, lint, tests, the examples, and the
# handlers that must not compile. Uses tools/blood-cc when there is no Clang.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v clang >/dev/null || export BLOOD_CC=${BLOOD_CC:-$PWD/tools/blood-cc}

blood check
lint=$(blood lint 2>&1)
if grep -q 'lint\[' <<<"$lint"; then echo "$lint"; exit 1; fi
blood test
python3 tools/handlers.py
[ "$(blood run --release bank.main 2>&1)" = "two pints of O-, coming up" ] || { echo "FAIL: the bank"; exit 1; }
# The vault, for real: each line is a program of its own, so only the files remember.
blood build vault.main --release -o "${vault:=$(mktemp -d)/vault}" >/dev/null
said=$(cd "$(dirname "$vault")" && for args in "give O- 3" "take O- 2" "take O- 2" "give O- 4"; do "$vault" $args; done 2>&1)
[ "$said" = "thank you, that makes 3 of O-
2 of O-, coming up
we don't have 2 of O-
thank you, that makes 5 of O-" ] || { echo "FAIL: the vault said: $said"; exit 1; }
[ "$(blood run --release door.main 2>&1)" = "the O- door: Door.Open" ] || { echo "FAIL: the door"; exit 1; }
# The copies that an install gets have to be the same as the programs.
for file in programs/*/*.blood examples/*/*.blood; do
  name=${file#*/}
  [ "${name#*/}" = package.blood ] && [ "${file%%/*}" = programs ] && continue
  cmp -s "programs/$name" "examples/$name" || { echo "FAIL: $name isn't the same in programs/ and examples/: edit the one in programs/ and run tools/examples.sh"; exit 1; }
done
# What the README and the guide show has to be the real thing.
python3 - <<'PY'
import glob, re, sys
flat = lambda text: "\n".join(line.strip() for line in text.strip().splitlines())
real = "\n".join(flat(open(name).read()) for name in sorted(glob.glob("programs/*/*.blood")))
for page in ["README.md", "AGENTS.md"]:
    for block in re.findall(r"```blood\n(.*?)```", open(page).read(), re.S):
        if flat(block) not in real: sys.exit(f"FAIL: a block in {page} isn't in the examples:\n" + block)
PY
# An install, for real, with these files and a package cache of its own: everything the pages link to has to
# arrive, and the first example has to work from there.
(
  new=$(mktemp -d)
  mkdir "$new/atria"
  git ls-files -co --exclude-standard | while read -r file; do [ -f "$file" ] && echo "$file"; done | tar -cf - -T - | tar -xf - -C "$new/atria"
  cd "$new/atria"
  git init -q
  git add -A
  git -c user.name=check -c user.email=check@localhost -c commit.gpgsign=false commit -qm check
  cd "$new"
  export BLOOD_PKG_CACHE=$new/cache
  { blood new door && cd door && blood pkg add "file://$new/atria" --name atria --rev "$(git -C "$new/atria" rev-parse HEAD)" --caps Clock --caps Scheduler; } >"$new/log" 2>&1 || { cat "$new/log"; echo "FAIL: atria can't be installed"; exit 1; }
  at=$(blood pkg info atria | sed -n 's/^ *cached: //p')
  python3 - "$at" <<'PY'
import os, re, sys
for page in ["README.md", "AGENTS.md", "examples/README.md"]:
    text = open(os.path.join(sys.argv[1], page)).read()
    for link in re.findall(r"\]\(([^)#]+)[^)]*\)|(?:href|src)=\"([^\"]+)\"", text):
        link = link[0] or link[1]
        if "://" in link: continue
        to = os.path.join(sys.argv[1], os.path.dirname(page), link)
        if not (os.path.isfile(to) or os.path.isdir(to) and os.listdir(to)): sys.exit(f"FAIL: installed without {link}, which {page} links to")
PY
  rm -f main.blood
  for file in "$at"/examples/door/*.blood; do cat "$file" >"$(basename "$file")"; done
  blood test >"$new/log" 2>&1 || { cat "$new/log"; echo "FAIL: the door example doesn't work with an installed atria"; exit 1; }
)
echo "installed: the examples and the guide arrive, and the first example passes its tests there"
blood run --release chat.main
# The web example, for real: somebody opens a page, talks, reads the room back and is told the news.
blood build web.main --release -o "${web:=$(mktemp -d)/web}" >/dev/null
python3 - "$web" <<'PY'
import json, signal, socket, subprocess, sys, time, urllib.request
probe = socket.socket(); probe.bind(("127.0.0.1", 0)); port = probe.getsockname()[1]; probe.close()
server = subprocess.Popen([sys.argv[1], str(port)], stderr=subprocess.PIPE, text=True)
try:
    server.stderr.readline()
    room = f"http://127.0.0.1:{port}/rooms/lobby"
    page = urllib.request.urlopen(room + "/live?name=Ana", timeout=5)
    try: urllib.request.urlopen(urllib.request.Request(room + "/live?name=Ghost", method="HEAD"), timeout=5); sys.exit("FAIL: web: HEAD opened a page")
    except urllib.error.HTTPError as e:
        if e.code != 405: sys.exit(f"FAIL: web: HEAD got {e.code}")
    said = json.dumps({"name": "Ana", "text": "anyone O-?"}).encode()
    urllib.request.urlopen(urllib.request.Request(room, said, {"content-type": "application/json"}), timeout=5)
    # Two senders carry the lines out, so they can overtake each other.
    news = [json.loads(line[6:])["line"] for line in (page.readline() for _ in range(4)) if line.startswith(b"data: ")]
    heard = [line["text"] for line in sorted(news, key=lambda line: line["number"])]
    read = json.load(urllib.request.urlopen(room, timeout=5))
    if heard != ["Ana came in", "anyone O-?"]: sys.exit(f"FAIL: web: the page heard {heard}")
    if read["people"] != ["Ana"] or len(read["lines"]) != 2: sys.exit(f"FAIL: web: the room says {read}")
    server.send_signal(signal.SIGTERM)
    if server.wait(10) != 0: sys.exit("FAIL: web: it didn't stop cleanly")
finally:
    server.kill()
print("web: a page opened, talked, read the room and heard it all live")
PY
blood run --release art.main | cmp - docs/heart.svg || { echo "FAIL: docs/heart.svg is out of date"; exit 1; }

# refuses NAME CODE HANDLER: a room whose handler is HANDLER must be refused with CODE. An empty CODE means
# it must compile, and "waits" that it compiles but tools/handlers.py finds it.
refuses() {
  local dir out
  dir=$(mktemp -d)
  mkdir "$dir/atria" "$dir/app"
  cp $(ls *.blood | grep -v -e _tests.blood -e workspace.blood) "$dir/atria/"
  echo 'Workspace { members: ["atria", "app"] }' >"$dir/workspace.blood"
  echo 'Package { name: "app", deps: [Dep { name: "atria" }] }' >"$dir/app/package.blood"
  cat >"$dir/app/app.blood" <<BLOOD
namespace app
pub linear enum Msg { Count { reply: atria.Reply<u64> } }
impl atria.Message for Msg { fn refuse(move m: Msg) { let .Count { reply } = move m; reply.refuse() } }
pub struct Room { n: u64 }
impl atria.Actor<u64, Msg, atria.NoWork> for Room {
    fn create(key: u64, first: Msg) -> Option<Room> { .Some(Room { n: 0 }) }
    fn handle(mut me: Room, mut ctx: atria.Context<u64, Msg, atria.NoWork>, move msg: Msg) {
        let .Count { reply } = move msg
        $3
    }
    fn close(move me: Room) {}
}
fn one() -> u64 { two() + 1 }
fn two() -> u64 { three() + 1 }
fn three() -> u64 {
    let ch: std.sync.Channel<u64> = std.sync.Channel.new(1)
    let got = try ch.recv()
    std.sync.Channel.release(move ch)
    got.ok() ?? 0
}
BLOOD
  if [ "$2" = waits ]; then
    out=$(cd "$dir" && blood check 2>&1 && python3 "$OLDPWD/tools/handlers.py" 2>&1) && { echo "FAIL: nobody noticed $1"; exit 1; }
  else
    out=$(cd "$dir" && blood check 2>&1) || true
  fi
  rm -rf "$dir"
  if [ "$2" = waits ]; then
    grep -q 'app.blood:.*can wait in std.sync.Channel.recv,' <<<"$out" || { echo "FAIL: $1 should be found"; echo "$out"; exit 1; }
    echo "found, as it should be: $1"
  elif [ -z "$2" ]; then
    grep -q '^ok' <<<"$out" || { echo "FAIL: $1 should compile"; echo "$out"; exit 1; }
    echo "compiles: $1"
  else
    grep -q "rejected $2" <<<"$out" || { echo "FAIL: $1 should be refused with $2"; echo "$out"; exit 1; }
    echo "refused, as it should be: $1"
  fi
}
refuses "a handler that answers" "" 'let _ = reply.send(me.n)'
refuses "a handler that forgets to answer" linear_not_consumed 'me.n += 1'
refuses "a handler that sleeps" service_wiring 'std.sys.Clock.sleep(std.time.millis(1)); let _ = reply.send(me.n)'
refuses "a handler that reads the clock" service_wiring 'let _ = reply.send(std.sys.Clock.now())'
refuses "a handler that waits on a raw channel, three calls down" waits 'let _ = reply.send(one())'
echo "all good"
