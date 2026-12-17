"""Draws the benchmark charts in wiki/images/ from the table in README.md.

Run it after `lune run tests/benchmark` has updated the README:
    python docs/charts.py
"""

import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "wiki" / "images"

SURFACE = "#ffffff"
GRID = "#e6e6e6"
TEXT = "#191919"
TEXT_2 = "#666666"
LUMEN = "#257de0"  # Lumen's modules
OTHER = "#b0b0b0"  # other loaders
NATIVE = "#5c5c5c"  # native Luau, the reference
FONT = "system-ui, -apple-system, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif"

LUMEN_MODULES = {"Lumen", "LumenLite", "LumenLuau", "LumenVM"}


def read_table():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    block = readme.split("<!-- benchmark:start -->")[1].split("<!-- benchmark:end -->")[0]
    lines = [line for line in block.strip().splitlines() if line.startswith("|")]
    header = [cell.strip() for cell in lines[0].strip("|").split("|")]
    columns = [re.sub(r"\*\*|\s*\(.*\)", "", name).strip() for name in header[1:]]
    rows = {}
    for line in lines[2:]:
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        values = []
        for cell in cells[1:]:
            number = re.sub(r"[,\sKB]", "", cell)
            try:
                values.append(float(number))
            except ValueError:
                values.append(None)
        rows[cells[0]] = dict(zip(columns, values))
    return columns, rows


def esc(text):
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def fmt(value, unit=""):
    if value >= 100:
        text = f"{value:,.0f}"
    elif value >= 10:
        text = f"{value:.0f}" if value == int(value) else f"{value:.1f}".rstrip("0").rstrip(".")
    else:
        text = f"{value:.2f}".rstrip("0").rstrip(".")
    return text + unit


def nice_max(value):
    """The smallest round number (1, 2, 2.5, 4, 5, 8 times a power of ten) at or above `value`."""
    return min(
        step * 10**power
        for step in (1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8)
        for power in range(-1, 7)
        if step * 10**power >= value
    )


def ticks(top):
    for count in (5, 4, 6, 3, 2):
        step = top / count
        mantissa = step / 10 ** len(str(int(step))) * 10 if step >= 1 else step
        if step == int(step) and mantissa in (1, 2, 2.5, 5) or (step < 1 and step * 10 == int(step * 10)):
            return [step * i for i in range(count + 1)]
    return [0, top]


def bar(x, y, width, height, color):
    """A horizontal bar: square at the baseline, 4px rounded at the data end."""
    if width <= 0:
        return ""
    r = min(4, width, height / 2)
    return (
        f'<path d="M{x:.1f},{y:.1f} H{x + width - r:.1f} '
        f"Q{x + width:.1f},{y:.1f} {x + width:.1f},{y + r:.1f} "
        f"V{y + height - r:.1f} Q{x + width:.1f},{y + height:.1f} {x + width - r:.1f},{y + height:.1f} "
        f'H{x:.1f} Z" fill="{color}"/>'
    )


def hbar_chart(path, title, subtitle, items, unit="", note=None, legend=None, reference=None):
    """items: (label, value, color, value_text or None). One axis, bars from 0."""
    width = 820
    label_w = 280
    left = 24 + label_w
    right = 90
    top = (86 if legend else 72) + (16 if reference else 0)
    row = 34
    bar_h = 20
    plot_w = width - left - right
    height = top + row * len(items) + 44 + (22 if note else 0)
    vmax = nice_max(max(value for _, value, _, _ in items))
    scale = plot_w / vmax

    out = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
        f'font-family="{FONT}" role="img" aria-labelledby="t d">',
        f"<title id=\"t\">{esc(title)}</title><desc id=\"d\">{esc(subtitle)}</desc>",
        f'<rect width="{width}" height="{height}" rx="10" fill="{SURFACE}"/>',
        f'<text x="24" y="34" font-size="17" font-weight="600" fill="{TEXT}">{esc(title)}</text>',
        f'<text x="24" y="56" font-size="13" fill="{TEXT_2}">{esc(subtitle)}</text>',
    ]
    if legend:
        x = 24
        for name, color in legend:
            out.append(f'<rect x="{x}" y="66" width="12" height="12" rx="3" fill="{color}"/>')
            out.append(f'<text x="{x + 18}" y="76.5" font-size="12.5" fill="{TEXT_2}">{esc(name)}</text>')
            x += 18 + 7.2 * len(name) + 22
    plot_bottom = top + row * len(items)
    for tick in ticks(vmax):
        x = left + tick * scale
        out.append(f'<line x1="{x:.1f}" y1="{top - 6}" x2="{x:.1f}" y2="{plot_bottom}" stroke="{GRID}" stroke-width="1"/>')
        out.append(
            f'<text x="{x:.1f}" y="{plot_bottom + 18}" font-size="11.5" fill="{TEXT_2}" text-anchor="middle">{fmt(tick, unit)}</text>'
        )
    for i, (label, value, color, value_text) in enumerate(items):
        y = top + i * row + (row - bar_h) / 2
        bold = ' font-weight="600"' if color == LUMEN else ""
        out.append(
            f'<text x="{left - 12}" y="{y + bar_h / 2 + 4.5:.1f}" font-size="13" fill="{TEXT}" text-anchor="end"{bold}>{esc(label)}</text>'
        )
        w = value * scale
        out.append(bar(left, y, max(w, 1.5), bar_h, color))
        out.append(
            f'<text x="{left + w + 7:.1f}" y="{y + bar_h / 2 + 4.5:.1f}" font-size="12.5" fill="{TEXT}">{esc(value_text or fmt(value, unit))}</text>'
        )
    if reference:
        name, value = reference
        x = left + value * scale
        out.append(
            f'<line x1="{x:.1f}" y1="{top - 6}" x2="{x:.1f}" y2="{plot_bottom}" stroke="{TEXT_2}" stroke-width="1.5" stroke-dasharray="6 4"/>'
        )
        out.append(f'<text x="{x + 5:.1f}" y="{top - 9}" font-size="11.5" fill="{TEXT_2}">{esc(name)}</text>')
    out.append(f'<line x1="{left}" y1="{top - 6}" x2="{left}" y2="{plot_bottom}" stroke="#bdbdbd" stroke-width="1"/>')
    if note:
        out.append(f'<text x="24" y="{height - 16}" font-size="11.5" fill="{TEXT_2}">{esc(note)}</text>')
    out.append("</svg>")
    path.write_text("\n".join(out) + "\n", encoding="utf-8")


def color_of(name):
    if name == "Native":
        return NATIVE
    return LUMEN if name in LUMEN_MODULES else OTHER


LEGEND = [("Lumen's modules", LUMEN), ("Other loaders", OTHER), ("Native Luau", NATIVE)]
DISPLAY = {
    "Native": "Native Luau",
    "Adonis": "Adonis (Yueliang + FiOne)",
    "LumenVM": "LumenVM (Luau -O2 bytecode)",
}

WORKLOADS = [
    "Closures and method calls",
    "Recursive fib(24)",
    "Caught errors",
    "Tight arithmetic loop",
    "Strings",
    "Tables",
    "Module-level table used in a function",
    "Inheritance and method dispatch",
    "Sort with a script comparator",
    "Coroutines (resume and yield)",
    "Varargs and select",
    "Iteration (pairs, ipairs, next)",
    "Floating-point math",
    "String methods",
]


def main():
    columns, rows = read_table()
    OUT.mkdir(parents=True, exist_ok=True)
    # A loader the benchmark run did not include has no column.
    order = [n for n in ["Native", "Lumen", "LumenLite", "LumenVM", "LumenLuau", "Adonis", "vLuau", "LuauVM"] if n in columns]
    off_scale = [n for n in ("vLuau", "LuauVM") if n in columns]

    # 1. Compiling a 1,050-line script.
    compile_row = rows["Compile a 1,050-line script"]
    items = []
    for name in sorted((n for n in order if n not in ("vLuau", "LuauVM")), key=lambda n: compile_row[n]):
        items.append((DISPLAY.get(name, name), compile_row[name], color_of(name), None))
    hbar_chart(
        OUT / "compile.svg",
        "Compiling a 1,050-line script",
        "Milliseconds, lower is better",
        items,
        unit=" ms",
        legend=LEGEND,
        note="Off this scale: "
        + " and ".join(f"{n} {fmt(compile_row[n])} ms" for n in off_scale)
        + " (the real Luau compiler transpiled to Luau).",
    )

    # 2. Total running time over the workloads every loader finishes.
    common = [w for w in WORKLOADS if all(rows[w][n] is not None for n in order)]
    totals = {n: sum(rows[w][n] for w in common) for n in order}
    items = [(DISPLAY.get(n, n), totals[n], color_of(n), None) for n in sorted(order, key=lambda n: totals[n])]
    hbar_chart(
        OUT / "runtime-total.svg",
        f"Running {len(common)} workloads",
        "Total milliseconds, lower is better",
        items,
        unit=" ms",
        legend=LEGEND,
        note=f"The {len(common)} of {len(WORKLOADS)} workloads every loader completes (Adonis fails two).",
    )

    # 3. Lumen's speed-up over Adonis, per workload.
    pairs = [(w, rows[w]["Adonis"] / rows[w]["Lumen"]) for w in WORKLOADS if rows[w]["Adonis"]]
    pairs.sort(key=lambda p: -p[1])
    items = [(w.replace(" (resume and yield)", "").replace(" (pairs, ipairs, next)", ""), s, LUMEN, f"{s:.1f}×") for w, s in pairs]
    hbar_chart(
        OUT / "speedup-adonis.svg",
        "How much faster Lumen runs than Adonis (Yueliang + FiOne)",
        "Adonis's time divided by Lumen's, per workload; higher is better",
        items,
        unit="×",
        reference=("same speed", 1),
        note="Adonis fails the other two workloads (inheritance and string methods).",
    )

    # 4. Slowdown against native Luau, Lumen and LumenLuau.
    items = []
    for w in WORKLOADS:
        short = w.replace(" (resume and yield)", "").replace(" (pairs, ipairs, next)", "")
        items.append((short, rows[w]["Lumen"] / rows[w]["Native"], LUMEN, None))
    items.sort(key=lambda item: item[1])
    hbar_chart(
        OUT / "vs-native.svg",
        "Lumen's time compared with native Luau",
        "Lumen's time divided by native Luau's, per workload; lower is better",
        [(label, value, color, f"{value:.1f}×") for label, value, color, _ in items],
        unit="×",
        reference=("native", 1),
    )

    # 5. Getting a script ready: compile, or load saved bytecode.
    ready = rows["That script: load it from bytecode"]
    items = [
        ("Lumen, from source", compile_row["Lumen"], LUMEN, None),
        ("Lumen, load Lumen bytecode", ready["Lumen"], LUMEN, None),
        ("LumenLuau, from source", compile_row["LumenLuau"], LUMEN, None),
        ("LumenLuau, load Luau bytecode", ready["LumenLuau"], LUMEN, None),
        ("Adonis, from source", compile_row["Adonis"], OTHER, None),
    ]
    hbar_chart(
        OUT / "ready.svg",
        "Getting the 1,050-line script ready to run",
        "Milliseconds to compile from source, or to load bytecode made earlier; lower is better",
        items,
        unit=" ms",
    )
    print("Wrote", ", ".join(sorted(p.name for p in OUT.glob("*.svg"))))


if __name__ == "__main__":
    main()
