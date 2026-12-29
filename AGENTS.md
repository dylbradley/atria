# Writing actors with atria

For AI agents, and anybody else in a hurry. The [README](README.md) says what atria is for. This says how to
start it, test it and not get caught out. Changing atria itself? Skip to [the end](#changing-atria-itself).

This page is for releases after v0.3.0. That one doesn't bring the examples, and there an actor can hear a message
while a timer of its own is overdue.

In your own package, `blood pkg info atria` prints where atria is (`cached:`). This file, the README and
`examples/` are all in there. `blood map atria --docs` lists every function with a line about each.

The code below is from [examples/door](examples/door/door.blood): a fridge door that beeps after half a minute.

## Start a system

```blood
let seen = provide { std.tasks.PoolTasks, std.sys.Clock.Live } {
    atria.run<Hinge, str, Msg, Result<Door, atria.Error>>(.{}) { doors =>
        try {
            doors.tell("O-", .Open)?
            doors.ask("O-", std.time.millis(100)) { move reply => Msg.Look { reply } }?
        }
    }
}
```

- The types are the actor, its key, its message and what the block returns. The block can't fail or change
  variables outside it, so return a `Result`.
- `.{}` is an `atria.Config` with the usual settings.
- `tell` doesn't wait. `ask` waits for the answer, up to the time you give it.
- Everything stops when the block ends.

| | Call | Type arguments |
| --- | --- | --- |
| Actors only | `run(config) { sys => .. }` | actor, key, message, result |
| With slow work | `run_with(config, { team => helpers(team) }) { sys => .. }` | actor, key, message, job, result |
| Kept in a store | `run_saved(config, { team => atria.no_helpers(team) }) { sys => .. }` | actor, key, message, job, result |

`helpers` has to be a function of its own that calls `team.work`: see [examples/chat](examples/chat/chat.blood).
`run_saved` also needs an `atria.Store`. `atria.Store.Memory` is one for tests, and
[examples/vault](examples/vault/vault.blood) has one that keeps files.

## Test with simulated time

Half a minute passes at once, and `(seed: u64)` runs the test with eight different schedules:

```blood
test "a door beeps after half a minute, and not before" (seed: u64) {
    let seen = provide { std.tasks.Tasks.Deterministic, std.tasks.SimClock } {
        atria.run<Hinge, str, Msg, Result<(Door, Door), atria.Error>>(.{}) { doors =>
            try {
                doors.tell("O-", .Open)?
                wait(29_000)
                let before = look(doors, "O-")?
                wait(2_000)
                (before, look(doors, "O-")?)
            }
        }
    }
    assert seen? == (Door.Open, Door.Beeping)
}
```

`wait` is a function of your own that calls `std.sys.Clock.sleep`. Return what you saw and `assert` it outside,
so that the test can't pass without checking anything.

**A timer that is due goes first.** However busy the worker is, an actor hears nothing else while a timer of its
own is overdue. So let the timer end things, and don't check the clock as well. Only a timer's own handler may have
to: if two are overdue, the first to fire finds the time of the second past, though that one is still to come.

"Overdue" goes by `ctx.now()`. If an actor's timers keep coming due while others fire, that clock stands still after
a few, so that its messages get a turn. It also stands still while an actor hears all the `ctx.save_then` messages
that waited for one save. In both cases the actor can hear a message a little after a timer's real time.

## Try every order

`explore` runs your handlers in every order things could happen. Do this for each promise your actor makes. Each
client goes through its own events one by one, and the clients overtake each other in every way they can:

```blood
/// Ana opens the door, waits and looks. Ben shuts it, at any point.
fn story(client: u64, step: u64) -> Option<atria.Event<str, Msg>> {
    match (client, step) {
        (0, 0) => .Some(atria.Event.tell("O-", "Ana opens the door", Msg.Open)),
        (0, 1) => .Some(atria.Event.pause(std.time.millis(31_000))),
        (0, 2) => .Some(atria.Event.ask("O-", "Ana looks") { move reply => Msg.Look { reply } }),
        (1, 0) => .Some(atria.Event.tell("O-", "Ben shuts it", Msg.Shut)),
        _ => .None,
    }
}

test "after half a minute a door is shut or it beeps" {
    let report = atria.explore<Hinge, str, Msg, atria.NoWork>(.{}, 2, story, atria.no_work) { now =>
        // What Ana hears in her step 2 is text, so compare it with the text of what you mean.
        now.heard(0, 2) != .Some("${Door.Open}")
    }
    assert report.is_proved()
}
```

**Answers are text.** `"${Door.Open}"` is `Door.Open`, and `.Some(2)` is `Option.Some { value: 2 }`. Don't write
that by hand: put the value in a string, as above.

| In the rule | |
| --- | --- |
| `now.heard(client, step)` | What that client heard to that question. `.None` if nothing yet, or if it was refused |
| `now.answers` | Every answer so far. Here a refusal is one too, with `said: .None` |
| `now.told("true")` | How many times anybody heard this |
| `now.done(client)` | How many of its events that client has been through |
| `now.all { key, actor => .. }` | Whether it's true of every actor. Also when there are none |
| `now.count { key, actor => .. }` | How many actors it's true of |

- The rule has to hold after **every** step, not only at the end.
- Callers can stop waiting at any moment. `explore` tries that between any two steps, and just as the next timer or
  pause is due. If a time in between matters, give another client a pause that ends then. That's what `reply.send`
  returning `false` is for: nobody heard, so usually nothing should change.
- `is_proved()` is false if the search was cut short, or if a handler read `ctx.now()` and no time ever passed.
  `assert report.to_str() == ""` shows you why, or the story that broke the rule.
- Add a pause to let time pass. A timer may fire at any point before a later event, unless a pause that ends
  sooner is still under way.
- **Handlers take no time in `explore`, and timers are never late.** In a running system they can be. So if two timers
  are set by different messages and it matters which fires first, `is_proved()` covers only the order your pauses
  give. Write a second story with the pauses the other way round. If a timer sets one of them, no pause can make it
  late: write handlers for which the order doesn't matter, or test a slow one in a running system.
- Two timers of one actor that are due at the same moment can have a message in between, as in a running system
  there may be a moment between the two. Sometimes there can't be, as when one handler set both. Then that's one
  order too many.
- The number of orders grows fast. Three clients with two or three events each is plenty. `atria.Limits { steps: 16 }`
  allows longer stories than the usual 12.
- An actor that uses `ctx.save_then` needs `atria.Limits { saved: true }`. Add `crash: true` to pull the plug.
- Full mailboxes, `Overloaded` and a store that fails aren't tried. Test those in a running system.

## When a message is refused

Every message ends up in one of two places: a handler, or `Message.refuse`. Pass on any `Reply` in there with
`reply.refuse()`, so that the caller hears at once.

It's refused if the mailbox is full, `create` returns `.None`, the saved copy can't be loaded, the caller stopped
waiting before a handler had it, or the system stops. So is the message of a timer or job that was cancelled
or whose actor stopped.

```blood
test "a door nobody ever opened can't be looked at" (seed: u64) {
    let seen = provide { std.tasks.Tasks.Deterministic, std.tasks.SimClock } {
        atria.run<Hinge, str, Msg, Result<Door, atria.Error>>(.{}) { doors => try look(doors, "AB+") }
    }
    assert seen == .Err(.Unavailable)
}
```

| The caller gets | Why | A handler ran? |
| --- | --- | --- |
| `Full` | No room in the mailbox | No |
| `Unavailable` | No actor for it, or the system is stopping | No |
| `Expired` | Time ran out before a handler had it | No |
| `Timeout` | Time ran out after a handler had it | Maybe, so be careful with asking again |
| `Refused` | A handler had it and called `reply.refuse()` | Yes |

**A handler that can't send loses the message.** `ctx.tell` can fail with `Overloaded`, and by then the message has
been refused, with everything in it. Keep a `Reply` you still need in the actor, not in the message.

## Changing atria itself

- `tools/check.sh` runs everything. It needs Clang 16 or newer, or `zig`.
- The examples live in `programs/`. The copies in `examples/` are what an install gets, as Blood leaves out
  folders with a `package.blood`. After a change, run `tools/examples.sh`.
- Every block of Blood in this file and the README has to be in an example, word for word.
