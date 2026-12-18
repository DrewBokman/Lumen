# Contributing to Lumen

Thanks for helping. Lumen has three goals, in this order:

1. **Behave exactly like native Luau.** Any difference in results, errors,
   error messages or line numbers is a bug, unless the README lists it
   under Limits.
2. **Be fast.** Speed comes from compiling to closures, and changes are
   measured, not guessed.
3. **Stay readable.** It is one file that people read to understand it.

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
| `src/Lumen.luau` | **Yes.** Lumen: lexer, parser, closure compiler, Lumen's bytecode. |
| `src/LuauBytecode.luau` | **Yes.** The compiler from Lumen's syntax tree to Luau bytecode. Only LumenLuau includes it. |
| `src/LumenVM.luau` | **Yes.** The Luau bytecode runner. LumenLuau includes it. |
| `src/Sandbox.luau` | **Yes.** The `getfenv`, `setfenv`, `error` and `debug` stand-ins, limiters and option reading. The build puts it into both Lumen.luau and LumenVM.luau, so a fix here reaches every module. |
| Anything in `dist/` | **No.** `lune run tools/build` makes it from `src/`. |
| `tests/cases.luau` | Yes: add a case for every fix or feature. |
| The benchmark table in `README.md` | **No.** `lune run tests/benchmark` rewrites it. |

`dist/luau/LumenLuau.luau` is Lumen.luau's header, lexer and parser
(sections 1 and 2), then `LuauBytecode.luau`, with LumenVM.luau inside.
`LuauBytecode.luau` may use only what those parts of Lumen.luau define, or
LumenLuau will not run.

Code only LumenLite should leave out (the bytecode encoder, decoder and
API) goes between `--#if FULL` and `--#end` lines. If you change
documentation that mentions bytecode, `tools/build.luau` may need its
`LITE_TEXT` updated; the build stops with a message if so.

## Making a change

1. **Start with a test.** Add a snippet to `tests/cases.luau` that shows the
   bug or the feature. The test runner runs it with native Luau and with
   every Lumen build and compares the results, so you never write the
   expected output yourself. A good case:
   - returns the values to compare (`return a, b, c`);
   - is deterministic: no `os.time`, `os.clock`, `math.random` or printed
     table addresses;
   - when it compares error messages, strips the chunk name first, as the
     existing cases do with
     `gsub('%[string "[^"]*"%]', "C")`. The test ignores a position at the
     start of a returned message; to compare its line too, rewrite it as
     `line N:` with `gsub('^%[string "[^"]*"%]:(%d+):', "line %1:")`.
2. **Check that the test fails** with `lune run tests/conformance`.
3. **Change the files in `src/`.**
4. **Regenerate** with `lune run tools/build`.
5. **Run the tests** with `lune run tests/conformance`. Every build must
   pass every case, in the plain and the Roblox-like environment, and no
   build may report "NOT isolated", "threads NOT freed" or "nesting
   DIFFERS". If you changed LumenVM, also run
   `lune run tests/malformed-bytecode`. If you changed how code is compiled
   or run, or anything in `src/Sandbox.luau`, also run `lune run
   tests/limits` and `lune run tests/isolation`. Lumen must not read a
   global from inside a function: `tests/isolation.luau` fails if one does.
   Use the locals at the top of the module (add one if needed).
6. **For anything that could change speed**, compare before and after with
   `lune run tests/benchmark --no-readme` (run it a few times; timings
   vary by about 10% between runs). Include the numbers in the pull request.

7. **For changes to how scripts run** (calls, errors, `debug`, environments,
   coroutines), also run `lune run tests/corpus/run`. It runs 259 real
   obfuscated scripts in native Luau and in Lumen and lists any that behave
   differently; the first run downloads them (about 76 MB) into
   `tests/corpus/samples/`. Add `--loader dist/lumen/LumenLite.luau` for LumenLite, or
   `--only Luraph` for one obfuscator.

To check `debug.traceback`, `debug.info` and `error(message, level)` in
Roblox itself, paste `tests/studio-debug-check.luau` into the Studio
command bar.

## Rules

These protect the things that are easy to break without noticing.

- **Compare with native Luau, not with your expectations.** If you are not
  sure what Luau does, write a case and let the test runner tell you.
- **Lumen.luau and LumenVM.luau must run in Roblox.** No Lune APIs, no
  `require` of other files, no dependencies. Each stays one ModuleScript.
- **Never name `getfenv` or `setfenv` as globals in either module.** Doing so
  makes Luau turn off fast built-in calls for the whole module. Use them as
  table keys only, as the stand-ins do.
- **Scripts must not reach Lumen's internals.** Anything shared between
  scripts (like the default built-ins) is frozen. Scripts loaded without an
  environment must not be able to affect each other. The conformance
  "isolation" check covers this; keep it passing.
- **Do not make recursion shallower.** The benchmark's "Deepest recursion"
  row must not drop. Each script call uses two Luau stack frames today. In
  LumenVM that is why a group of instructions ending in a call makes the
  call itself, and why only loops are grouped into larger regions.
- **Do not change the bytecode format silently.** If you add or change a
  node field, update `NODE_KINDS` and increase `BYTECODE_VERSION`.
- **Benchmarks must not call `getfenv()` in the harness.** It slows every
  chunk that shares the environment. See the top of
  `tests/benchmark.luau`.
- **Keep the generated files committed and up to date.** CI fails if
  `lune run tools/build` changes them.

## Style

- Tabs for indentation.
- Clear names over short ones; no single-letter names outside tiny loops
  and the frame `r`.
- Comments say *why*, not what. Explain any trick done for speed, since
  the next reader will want to undo it.
- Public API functions get a doc block like the existing ones.
- Match the code around you. Keep lines to about 100 columns where it
  reads well.

## Commits and pull requests

- One topic per pull request.
- Commit subjects are short and say what changed, in the imperative:
  "Match native error lines for multi-line calls".
- In the pull request, say what changed, which test cases you added and,
  for anything touching speed, the benchmark numbers before and after.
- Update the README when behaviour people can see changes.
- CI (tests and the generated-files check) must pass.

## Reporting bugs

Open an issue with:

- the smallest script that shows the problem;
- what native Luau gives and what Lumen gives;
- which module (Lumen, LumenLite, LumenLuau, LumenVM) and where (Roblox or Lune), and
  the Lumen version.

Security problems, such as a way for a script to escape its environment or
affect other scripts, should not go in a public issue: see
[SECURITY.md](SECURITY.md).

## License

By contributing, you agree that your contributions are licensed under the
[MIT License](LICENSE), like the rest of Lumen.
