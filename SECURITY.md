# Security

Lumen is often used to run code its host does not trust, for example in
admin systems. A script loaded through Lumen should not be able to:

- reach Lumen's own internals or its module environment;
- change what other scripts loaded without an environment see;
- reach the host's environments through `getfenv`/`setfenv` when it was
  loaded without an environment.

(`_G` and `shared` are shared between scripts on purpose, as in Roblox, and
an environment you pass yourself is as isolated as you make it.)

A script loaded with a limiter (see the README's
[Usage](README.md#stopping-a-script-limits-and-cancellation)) should also not
be able to run past a stop, or reach the limiter.

`tests/isolation.luau` checks these in the default environment, an
environment that forwards to the globals through `__index`, a Roblox-like
locked one and a frozen one. It also checks that no function in the modules
reads a global after they load, so that a script that gets hold of the real
`getfenv` or `setfenv` (from an environment you passed) cannot change how
Lumen works for other scripts.

## Environments you pass

- Lumen puts script-aware `getfenv`, `setfenv`, `error` and `debug` into an
  environment you pass, unless it is frozen (see the README's Limits). Do
  not freeze an environment that holds or forwards to the real ones.
- If the environment holds or forwards to the real `getfenv` and `setfenv`,
  a script can use level 0 as a native script can: `getfenv(0)` is the
  environment of the thread running it, and `setfenv(0, t)` replaces it.
  Called from your own code, that is your thread. Run such a script in a
  coroutine of its own (`coroutine.wrap(fn)()`, or `task.spawn`), so that
  level 0 is that coroutine's, or leave `getfenv` and `setfenv` out.
- Anything you put in the environment is the script's: a module table,
  `require`, `game`, or another loader. A loader you pass does not apply
  your limiter to what it loads.

## What limits cannot do

- **A single built-in call cannot be interrupted.** Checks run in script
  code, so a long `string.rep`, `table.concat`, `table.sort` without a
  comparator, a pattern that backtracks a lot
  (`("a"):rep(1e5):find(".-.-.-.-x")`), or a host function that blocks or
  never returns, runs to its end before the script can be stopped.
- **Cancelling from outside takes effect at the next check**, and you can
  only cancel when your code runs: from a callback the script calls, after a
  yield, from another script or task, or from `onCheck`. A script that never yields
  is stopped by `steps`, `timeout` or `memoryKB`, which look at the clock
  and heap every `checkEvery` checks.
- **Memory is approximate and shared.** `memoryKB` watches `gcinfo()`, the
  whole Luau heap, so it counts anything else that allocates meanwhile, and
  a garbage collection can hide growth for a while. Lower `checkEvery` (64
  or less) to look more often. It cannot stop a single allocation, such as
  one huge `string.rep`.
- **Steps are not instructions.** A step is one function call or loop turn,
  whatever the function or loop does, and the modules count slightly
  differently from each other.
- **`timeout` counts time spent yielded** (`task.wait`), since it reads
  `os.clock()`.
- **Parallel Luau:** a limiter cannot be shared between Actors.

## Reporting a problem

If you find a way around any of the above, please do not open a public
issue. Use **Report a vulnerability** on the repository's
[Security tab](https://github.com/DrewBokman/Lumen/security) instead, with a
script that shows the problem.

## Supported versions

Fixes go into the latest release only. Update to it if you run untrusted
code through Lumen.
