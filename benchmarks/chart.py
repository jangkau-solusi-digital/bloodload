#!/usr/bin/env python3
"""Draw benchmarks/measurements.json as an SVG chart for the README.

    python3 benchmarks/chart.py [--input FILE] [--output FILE]

Writes docs/assets/benchmarks.svg. Each bar is a tool's median time, and the thin line over it
spans its fastest and slowest trial. Exits 2 when the measurements cannot be read.
"""

import argparse
import json
import statistics
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHOWN = ("get", "get-50", "post", "https", "http2", "mixed")
LABELS = {"bloodload": "Bloodload", "hey": "hey", "vegeta": "Vegeta", "k6": "k6"}

BACKGROUND, TEXT, MUTED, GRID = "#0c0c0c", "#fff0e8", "#cbb8b4", "#3a2529"
ACCENT, NEUTRAL = "#ff4157", "#8d7f7c"

WIDTH, MARGIN, TOP = 1200, 48, 120
COLUMNS = 2
PANEL_WIDTH = (WIDTH - MARGIN * 3) // COLUMNS
PANEL_HEIGHT, ROW_HEIGHT = 190, 32
BAR_LEFT, VALUE_WIDTH, BAR_HEIGHT = 96, 86, 16


def text(x: float, y: float, content: str, size: int, color: str, extra: str = "") -> str:
    return (
        f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{color}" {extra}>{content}</text>'
    )


def bar_path(x: float, y: float, width: float) -> str:
    """Return a bar that is square at the baseline and rounded at its data end."""
    radius = min(4, width)
    return (
        f"M{x:.1f} {y}h{width - radius:.1f}q{radius} 0 {radius} {radius}"
        f"v{BAR_HEIGHT - radius * 2}q0 {radius} -{radius} {radius}h-{width - radius:.1f}z"
    )


def draw_panel(load: dict, x: float, y: float) -> list[str]:
    seconds = {
        tool: [trial["seconds"] for trial in data["trials"]] for tool, data in load["tools"].items()
    }
    medians = {tool: statistics.median(values) for tool, values in seconds.items()}
    span = PANEL_WIDTH - BAR_LEFT - VALUE_WIDTH
    longest = max(max(values) for values in seconds.values())
    parts = [text(x, y, load["title"], 17, TEXT, 'font-weight="700"')]
    for row, (tool, median) in enumerate(medians.items()):
        top = y + 20 + row * ROW_HEIGHT
        middle = top + BAR_HEIGHT / 2
        color = ACCENT if tool == "bloodload" else NEUTRAL
        low = min(seconds[tool]) / longest * span
        high = max(seconds[tool]) / longest * span
        parts += [
            text(x, top + 13, LABELS[tool], 15, TEXT if tool == "bloodload" else MUTED),
            f'<path d="{bar_path(x + BAR_LEFT, top, median / longest * span)}" fill="{color}"/>',
            (
                f'<path d="M{x + BAR_LEFT + low:.1f} {middle}H{x + BAR_LEFT + high:.1f}"'
                f' stroke="{TEXT}" stroke-width="2"/>'
            ),
            text(
                x + PANEL_WIDTH, top + 13, f"{median * 1000:,.0f} ms", 15, TEXT, 'text-anchor="end"'
            ),
        ]
    parts.append(
        f'<path d="M{x + BAR_LEFT} {y + 14}v{ROW_HEIGHT * len(medians) - 4}" stroke="{GRID}"/>'
    )
    return parts


def draw(report: dict) -> str:
    loads = [load for load in report["workloads"] if load["name"] in SHOWN]
    rows = -(-len(loads) // COLUMNS)
    height = TOP + rows * PANEL_HEIGHT + 10
    parts = [
        (
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" role="img"'
            ' font-family="ui-monospace, SFMono-Regular, Menlo, Consolas, monospace">'
        ),
        "<title>Median time to finish six HTTP workloads with Bloodload, hey, Vegeta, and k6</title>",
        f'<rect width="{WIDTH}" height="{height}" fill="{BACKGROUND}"/>',
        text(MARGIN, 52, "Time to finish the same work", 26, TEXT, 'font-weight="700"'),
        text(
            MARGIN,
            80,
            f"Median of {report['trials']} trials. The light line spans the fastest and slowest."
            " Shorter is faster.",
            15,
            MUTED,
        ),
    ]
    for index, load in enumerate(loads):
        x = MARGIN + index % COLUMNS * (PANEL_WIDTH + MARGIN)
        parts += draw_panel(load, x, TOP + 14 + index // COLUMNS * PANEL_HEIGHT)
    return "\n".join([*parts, "</svg>"]) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--input", type=Path, default=ROOT / "benchmarks/measurements.json")
    parser.add_argument("--output", type=Path, default=ROOT / "docs/assets/benchmarks.svg")
    args = parser.parse_args()
    try:
        report = json.loads(args.input.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        print(f"cannot read {args.input}: {error}", file=sys.stderr)
        return 2
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(draw(report), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
