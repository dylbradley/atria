<p align="center">
  <a href="examples/art"><img src="docs/heart.svg" alt="A beating heart beside the word atria, both made of blood vessels"></a>
</p>

Actors for [Blood](https://github.com/anomalyco/blood).

An actor is a small thing with a name, some private state and a queue: a chat room, a player, a
fridge full of O negative. It reads its queue one message at a time. Nobody else can touch its state,
so there is nothing to lock.

You can have a hundred thousand of them. A few worker tasks look after them, and each actor stays with
the same worker.

**This is early.** Blood is pre-alpha and atria is younger than Blood. Please don't run an actual
blood bank on it.

## A blood bank

One fridge per blood type. You can put blood in, or ask for some.

```blood
pub linear enum FridgeMsg {
    Donate { pints: u64 },
    Take { pints: u64, reply: atria.Reply<bool> },
}
```

If no fridge will ever get to a message, whoever asked should still hear about it:

```blood
impl atria.Message for FridgeMsg {
    // Called when no fridge will handle the message. Whoever asked still hears back.
    fn refuse(move m: FridgeMsg) {
        match move m {
            .Take { pints: _, reply } => reply.refuse(),
            .Donate { pints: _ } => (),
        }
    }
}
```

The fridge keeps count, and says yes or no. The blood only leaves if someone is still there to take it.

```blood
pub struct Fridge { pints: u64 }

impl atria.Actor<str, FridgeMsg, atria.NoWork> for Fridge {
    fn create(key: str, first: FridgeMsg) -> Option<Fridge> { .Some(Fridge { pints: 0 }) }

    fn handle(mut me: Fridge, mut ctx: atria.Context<str, FridgeMsg, atria.NoWork>, move msg: FridgeMsg) {
        match move msg {
            .Donate { pints } => me.pints += pints,
            .Take { pints, reply } => {
                if me.pints < pints { let _ = reply.send(false) }
                // `send` says whether anyone was still there to hear it.
                else if reply.send(true) { me.pints -= pints }
            }
        }
    }

    fn close(move me: Fridge) {}
}
```

Then you talk to it by name. The O- fridge doesn't exist until the first message for it shows up.

```blood
bank.tell("O-", .Donate { pints: 3 })?
bank.ask("O-", std.time.millis(100)) { move reply => FridgeMsg.Take { pints: 2, reply } }?
```

The whole program is [examples/bank](examples/bank/bank.blood). For fridges that are still full after a
restart, see [Blood that keeps](#blood-that-keeps). For something you can open in a browser, see
[the waiting room](#put-it-on-the-web).

## Install

You need Blood 0.0.25.

```sh
blood pkg add https://github.com/dylbradley/atria --tag v0.3.0 --caps Clock --caps Scheduler
```

Blood packages have to ask for what they touch. atria wants the clock, for deadlines and timers, and the
scheduler, for its workers. That's all it gets.

Every release after v0.3.0 brings the [examples](examples) along, and [a page for AI agents](AGENTS.md) on
starting a system and testing it. `blood pkg info atria` says where they are. In v0.3.0 itself, an actor can still
hear a message while a timer of its own is overdue.

## What the compiler won't let you do

**Lose a question.** You can answer a `Reply`, refuse it, or keep it for later. You can't drop it.
Take out `reply.send(false)` above and the fridge stops compiling.

**Fall asleep on the job.** A handler can't sleep, read the system clock, open a file or `ask` another
actor. If it needs the time, `ctx.now()` has it. Slow work goes to a [helper](#slow-work), and the result comes
back as a message.

## Did it happen or not?

You sent something and got an error. Sometimes it's safe to send it again. Sometimes that does it twice.

| You get | A handler ran? | Ask again? |
| --- | --- | --- |
| `Full`, `Unavailable`, `Expired` | No, and it never will | Sure |
| `Timeout` | Maybe | Careful, it could happen twice |
| `Refused` | Yes, and it chose not to answer | Up to you |

## Slow work

A chat room wants something translated. That takes a while, and a room full of people is waiting. So it
calls `ctx.start` with the text and gets on with its day. Somebody else does the work:

```blood
fn translators(team: atria.Team<u64, RoomMsg, Translate>) needs { std.tasks.Tasks, std.sys.Clock } {
    team.work(4) { move t => translate(move t) }
}
```

That's four translations at a time. Start your actors with `atria.run_with(.{}, { team => translators(team) })`
and atria looks after the helpers. They come and go with the actors. Changed your mind? After `ctx.cancel`
the result never arrives, even if it was already on its way.

[The whole chat room](examples/chat/chat.blood) has the rest.

## Blood that keeps

Switch off the bank at the top of this page and its fridges are empty. [This one's](examples/vault/vault.blood)
aren't. It took two more functions, to turn a fridge into text and back:

```blood
fn save(me: Fridge) -> Option<str> { if me.pints == 0 { .None } else { .Some("${me.pints}") } }

fn load(key: str, saved: str) -> Option<Fridge> {
    let pints = (try std.num.parse_u64(saved)).ok() ?? return .None
    .Some(Fridge { pints })
}
```

Start it with `atria.run_saved`. A fridge is loaded when its first message arrives, and saved at the end or
whenever a handler says `ctx.save()`. Where the text goes is up to you: a `Store` is three functions,
`load`, `save` and `erase`. The example has [one that keeps files](examples/vault/files.blood), yours to copy.
If your keys aren't text or whole numbers, say what each one is called with `atria.Named`, and make sure no
two share a name.

Now for the part people get wrong. You thank a donor, the power fails, and the pints were never written
down. So save first and thank after:

```blood
.Give { pints, reply } => {
    me.pints += pints
    ctx.save_then(.Given { total: me.pints, reply })
}
.Given { total, reply } => { let _ = reply.send(total) },
```

`explore`, which you'll meet in a moment, can pull the plug at any point in a story. This is what it says
if you thank them too early:

```text
breaks after 3 steps:
  1. the donor gives 3 -> 3
  2. the program dies and starts again, with 0 of 1 saves made
  3. Ana takes 2 -> false
```

The real thing was put through it too: killed 25 times while it was busy. It had confirmed 32,509 pints by
then, and it still had every one of them.

## Putting them to bed

An actor stays in memory until it calls `ctx.stop()`. With a hundred thousand of them you may not want
that. Set `idle`, and one that has heard nothing for that long is forgotten, unless a timer or a job of its
own is still under way:

- With `run` or `run_with`, what it knew is gone. The next message makes a new one.
- With `run_saved`, it's saved first, and its next message brings it back.

These are the other settings, all in `atria.Config`:

| Setting | Out of the box | What it does |
| --- | --- | --- |
| `workers` | 4 | Tasks that run the actors |
| `mailbox` | 1024 | Messages that can wait for each worker. After that you get `Full` |
| `per_actor` | 256 | How many of those can be for one actor, so a popular one can't crowd out the rest |
| `outbox` | 1024 | Messages that a worker's actors can have waiting to go out. The same goes for jobs, and for `save_then` |
| `idle` | never | When to forget a quiet actor |
| `finish` | no time | How long to go on for messages, jobs and timers still under way when you're done |
| `keepers` | 4 | How many actors `run_saved` loads or saves at once |

Wondering how it's going? `bank.stats()` counts the actors, what's waiting and what was turned away.

## Finding the bug that only happens on Fridays

Ana is looking for a match in a game. She cancels, then searches again. The result of her *first* search
turns up late and drops her into the wrong game. Good luck getting that to happen twice.

`atria.explore` runs your real handlers in every order things could happen, up to a limit you set. If it
finds a bug, it hands you the shortest way there:

```text
breaks after 4 steps:
  1. Ana searches
  2. Ana cancels
  3. Ana searches again
  4. job 1 finishes
```

The fix is one line, `ctx.cancel(search)`. Once it's in, the same test holds in every order.
[Both versions are here.](explore_tests.blood)

It listens to what your actors say, too. The fridge at the top of this page had a bug until version 0.2:

```text
breaks after 2 steps:
  1. the donor gives 3 pints
  2. Ana takes 2, but stops waiting
```

Ana had already left, and the fridge took out two pints for her anyway. Now it checks. Every pint has to
be in the fridge or with someone who was told yes:

```blood
let report = atria.explore<Fridge, str, FridgeMsg, atria.NoWork>(.{}, 3, busy_morning, atria.no_work) { now =>
    let given = 3 * now.done(0)
    let taken = 2 * now.told("true")
    let gone = given > 0 && now.count { _, _ => true } == 0
    !gone && now.all { _, fridge => fridge.pints + taken == given }
}
assert report.is_proved()
```

The rest of that test is [here](examples/bank/bank_tests.blood).

[Stateright](https://github.com/stateright/stateright) for Rust and
[Lynx](https://dashbit.co/blog/model-checking-genservers-with-lynx) for Elixir did this first. You
supply the messages and what the slow jobs return. The handlers are the ones you ship.

## Put it on the web

[examples/web](examples/web/web.blood) is a chat. Start it and open two tabs:

```sh
git clone https://github.com/dylbradley/atria
cd atria
blood run --release web.main
```

Blood's [http](https://github.com/anomalyco/blood/tree/dev/pkg/http) package answers everyone on one
thread. Wait there and the whole site waits with you. With three requests in line that take a second each,
the front page took 2.9 seconds. So the chat does its waiting elsewhere:

- **Coming and going is a `tell`**, which doesn't wait.
- **Listening is a stream.** An open page costs a socket, not a thread.
- **Talking and reading are an `ask`**, which does wait, so their routes are a `BodyPlan.Worker` and run on
  a few threads of their own. The same three slow requests, and the front page took 1 ms.

A thousand open pages on a 4-core ARM server took about 15 threads and 25 MB, no more threads than with nobody there. A
message reached all 100 pages in its room in about 3 ms, not counting the internet.

Then there's the reload button. The old page closes as the new one opens, and a simple chat tells everyone
that Ana left while she's sitting right there. This room waits three seconds before it says so. Forget to
call that off when she comes back, and `explore` has the story:

```text
breaks after 4 steps:
  1. Ana opens page 1
  2. page 1 closes
  3. Ana opens page 2
  4. a timer fires, 3000 ms in
```

[The test](examples/web/room_tests.blood) runs the room you'd ship. No browser, no network, no waiting.

## Where it hurts

- **One crash takes everyone down.** An out-of-bounds index in one actor ends the program. Blood
  [can't contain that yet](https://github.com/anomalyco/blood/issues/3113), and atria can't either. If some
  code worries you, put it in a program of its own and have a helper talk to it. If you use `run_saved`,
  what was saved is still there when you start again.
- **A slow handler blocks its neighbours**, the other actors on the same worker. Their messages wait, and so do
  their timers. But once a timer is due, its actor hears nothing but timers first. There are two exceptions. An
  actor whose timers hardly rest does hear a message now and then. And all that waited for one save is heard in
  one go.
- **An `ask` [holds a thread](https://github.com/anomalyco/blood/issues/1881) until it's answered.** On most
  machines about 250 can wait at once. In a small container it can be far fewer. `atria.Questions` lets one
  thread wait for as many answers as you like, and ten thousand is in the tests. But then that one thread
  has to do something with them all.
- **Only what was saved is safe.** Timers and jobs aren't saved. If the program dies, whatever changed after
  the last save is lost. Every save writes the whole actor, so keep big things out of it.
- **Closing time is abrupt unless you say otherwise.** When your block ends, messages you already sent are
  handled. Timers, unfinished jobs and messages between actors may be refused. `finish` gives them time.
- **Raw channels are a loophole.** Blood doesn't track waiting on a `std.sync.Channel`, so a handler can
  still block on one. Don't. [tools/handlers.py](tools/handlers.py) finds the obvious cases. Run it in your
  own workspace.
- **`explore` checks your handlers only**, and only what your script does. Full mailboxes and outboxes are
  outside it. Handlers take no time in there and timers are never late, so if two timers are set by different
  messages, it only tries the orders that your pauses allow. A busy program can do it the other way round. Its
  clock moves when a timer fires, when you add a pause, or when a caller gives up just as one of those is due.
  So a bug that needs an hour needs an hour's pause. The number of orders grows fast. Keep the stories short.

## About that heart

A Blood program drew it, and the letters too. Each of the 10,449 blood vessels is an actor. A vessel gets a patch of flesh to
feed, grows toward it, splits the patch in two and messages two smaller vessels to deal with the
rest. When the last one is done, out comes the whole drawing.

```sh
blood run --release art.main > heart.svg
```

It comes out the same every time, whatever order the workers ran in. The code is in
[examples/art](examples/art).

## Working on atria

`tools/check.sh` runs everything, including a few handlers that must *not* compile. The examples you can run are
in `programs`, and `tools/examples.sh` copies them to `examples`.
You need Clang 16 or newer. No Clang? Point `ZIG` at a `zig` binary.

Bugs and ideas go in [issues](https://github.com/dylbradley/atria/issues). [MIT](LICENSE) licensed.
