# ❓ FAQ

<details>
<summary><b>Which module should I use?</b></summary>

**Lumen**, unless you have a specific reason not to. See
[Choosing a Module](Choosing-a-Module).
</details>

<details>
<summary><b>Can I drop it in where Adonis / Yueliang + FiOne used to be?</b></summary>

Yes — that is what Lumen was built for. `Lumen(source, env, chunkName)` has the
same shape as `loadstring`, returning a function or `nil, errorMessage`. It is
about 2.8× faster to compile, about 5× faster to run, passes all 126 of its
test snippets where Adonis's loader passes 83, and understands modern Luau
syntax. Those snippets are Lumen's own tests, so they emphasise what it was
built for (error messages, tracebacks, `getfenv`); on Luau's own conformance
suite Lumen passes 33 of 36 files (see [Comparison](Comparison)).
</details>

<details>
<summary><b>Does it work on the client?</b></summary>

Yes. Every module is plain Luau with no dependencies and runs anywhere a
ModuleScript can. A common pattern is compiling to [Bytecode](Bytecode) on the
server and loading it on the client.
</details>

<details>
<summary><b>Does it support type annotations?</b></summary>

It parses them — annotations, `type`/`export type` declarations, generics,
`::` casts — and throws them away, exactly as Roblox does when running a
script. Type checking only happens in the editor.
</details>

<details>
<summary><b>Is it safe to run code from players?</b></summary>

Lumen isolates scripts from **each other** and from your environment, but a
script can do anything its environment allows. Pass an explicit `env`
containing only what the script needs. Read
[Environments and Sandboxing](Environments-and-Sandboxing).

Load it with a limiter too, so an endless loop or runaway allocation stops
instead of hanging the server, and with `maxSourceLength` to refuse huge
input: see [Stopping Scripts](Stopping-Scripts).
</details>

<details>
<summary><b>How do I stop a script, or one stuck in <code>while true do end</code>?</b></summary>

Load it with a limiter: `Lumen(source, env, "Name", { limiter = Lumen.newLimiter({ timeout = 2 }) })`.
The script stops when it passes `steps`, `timeout` or `memoryKB`, or when you
call `limiter:cancel()`, and its own `pcall` cannot keep it going. All four
modules take limiters. A single long built-in call (`string.rep` of a huge
string) still runs to its end. See [Stopping Scripts](Stopping-Scripts).
</details>

<details>
<summary><b>Why can't I add a function to the module table?</b></summary>

The module tables are frozen, so code you hand a module to cannot replace
`Lumen.loadstring` for everyone else. Wrap it instead:
`local MyLumen = setmetatable({ extra = f }, { __index = Lumen })`.
</details>

<details>
<summary><b>Why is my error message <code>[string "..."]:1:</code> instead of my script's name?</b></summary>

Pass a chunk name as the third argument: `Lumen(source, env, "MyScript")`
gives `[string "MyScript"]:1:`, and `"=MyScript"` gives `MyScript:1:`.
</details>

<details>
<summary><b>Why does deep recursion overflow sooner than in native Luau?</b></summary>

Each script call uses two Luau stack frames, so Lumen reaches about 10,000
calls deep against native Luau's ~20,000. Yueliang + FiOne manages about 6,600.
See [Limits](Limits).
</details>

<details>
<summary><b>Can I run bytecode from <code>luau-compile</code> or Lune?</b></summary>

Yes, with **LumenVM** (or LumenLuau). Any optimization level, bytecode versions
3–14, debug levels 0–2. See [Bytecode](Bytecode).
</details>

<details>
<summary><b>Does it run obfuscated scripts?</b></summary>

Yes. On 259 samples from 15 obfuscators (Luraph, MoonSec, IronBrew,
Prometheus, PSU and others), 258 behave exactly as in native Luau; the other
recurses deeper than Lumen allows. Compiled by LumenLuau and run by native
Luau, all 259 match.
</details>

<details>
<summary><b>I found a difference from native Luau. Is that a bug?</b></summary>

If it isn't listed in [Limits](Limits), yes!
[Open an issue](https://github.com/DrewBokman/Lumen/issues/new/choose) with the
smallest script that shows it.
</details>
