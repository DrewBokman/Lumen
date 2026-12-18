# 🤝 Contributing

Bug reports and pull requests are welcome! Lumen has three goals, **in this
order**:

1. 🎯 **Behave exactly like native Luau.** Any difference in results, errors,
   error messages or line numbers is a bug, unless [Limits](Limits) lists it.
2. ⚡ **Be fast.** Speed comes from compiling to closures, and changes are
   *measured*, not guessed.
3. 📖 **Stay readable.** It is one file people read to understand it.

The full guide lives in
[CONTRIBUTING.md](https://github.com/DrewBokman/Lumen/blob/main/CONTRIBUTING.md);
this page is the short version.

## Setup

The tools and tests run on [Lune](https://github.com/lune-org/lune), at the
version pinned in `aftman.toml`. Install it with
[Aftman](https://github.com/LPGhatguy/aftman) or
[Rokit](https://github.com/rojo-rbx/rokit):

```sh
aftman install
```

Run everything from the repository root.

## Which files to edit

| File | Edit it? |
|---|---|
| `src/*.luau` | ✅ **Yes** — the hand-written source. |
| `tests/cases.luau` | ✅ Yes — add a case for every fix or feature. |
| `dist/**` | ❌ **No** — `lune run tools/build` makes it. |
| The README benchmark table | ❌ **No** — `lune run tests/benchmark` rewrites it. |

## The workflow

```mermaid
flowchart LR
    A[Add a case to<br/>tests/cases.luau] --> B[See it fail<br/>tests/conformance]
    B --> C[Change src/]
    C --> D[lune run tools/build]
    D --> E[See it pass<br/>tests/conformance]
    E --> F[Benchmark if<br/>speed could change]
    F --> G[Open a PR]
```

```sh
lune run tests/conformance          # every build vs native Luau
lune run tools/build                # regenerate dist/
lune run tests/malformed-bytecode   # if you touched LumenVM
lune run tests/limits               # limiters, cancellation, compile limits
lune run tests/isolation            # what scripts can and cannot reach
lune run tests/benchmark --no-readme  # before and after, a few times
lune run tests/corpus/run           # for changes to how scripts run
```

### Writing a good test case

The test runner runs each snippet in native Luau **and** in every Lumen build,
and compares — you never write the expected output yourself. A good case:

- returns the values to compare (`return a, b, c`);
- is deterministic: no `os.time`, `os.clock`, `math.random` or printed table
  addresses;
- strips the chunk name when it compares error messages, as the existing cases
  do with `gsub('%[string "[^"]*"%]', "C")`.

## Rules that keep Lumen correct

- **Compare with native Luau, not with your expectations.**
- **Lumen.luau and LumenVM.luau must run in Roblox** — no Lune APIs, no
  `require` of other files, no dependencies.
- **Never name `getfenv` or `setfenv` as globals** in either module; it turns
  off Luau's fast built-in calls for the whole module.
- **Scripts must not reach Lumen's internals**; keep the isolation checks
  passing.
- **Read no globals inside a function** in the modules: use the locals at
  the top of the file. `tests/isolation.luau` fails otherwise.
- **Don't slow down unlimited scripts**: limit checks go in only when a load
  has a limiter.
- **Do not make recursion shallower.**
- **Do not change the bytecode format silently** — update `NODE_KINDS` and bump
  `BYTECODE_VERSION`.
- **Keep generated files committed and up to date** — CI fails otherwise.

## Pull requests

- One topic per pull request.
- Short, imperative commit subjects: *"Match native error lines for multi-line
  calls"*.
- Say what changed, which test cases you added and, for anything touching
  speed, the benchmark numbers before and after.

## Reporting bugs

[Open an issue](https://github.com/DrewBokman/Lumen/issues/new/choose) with the
smallest script that shows the problem, what native Luau gives vs what Lumen
gives, and which module, where (Roblox or Lune) and which version.

> [!CAUTION]
> Security problems — a way for a script to escape its environment or affect
> other scripts — go **privately**, not in a public issue. See
> [SECURITY.md](https://github.com/DrewBokman/Lumen/blob/main/SECURITY.md).
