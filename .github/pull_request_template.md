## What changed

<!-- What Lumen does differently now, and why. -->

## Tests

<!-- Which cases you added to tests/cases.luau. -->

## Speed

<!-- For anything that could change speed: `lune run tests/benchmark --no-readme` before and after. Otherwise "no effect". -->

## Checklist

- [ ] I only edited files in `src/` by hand, and ran `lune run tools/build`.
- [ ] `lune run tests/conformance` passes for every build, with no "NOT isolated".
- [ ] `lune run tests/malformed-bytecode` passes (if LumenVM changed).
- [ ] New behaviour has a case in `tests/cases.luau`.
- [ ] The README is updated if behaviour people can see changed.
