"""A whole diagram in one line, laid out here and pasted into Excalidraw in one go.

    diagram "Title" | a: First box | b: Second box | a -> b: why

Drawing the same thing shape by shape took the planner about a minute and it
kept repairing its own arrows. Here it only names boxes and links.
"""
from __future__ import annotations

import json
import re
import textwrap
from typing import NamedTuple

MAX_NODES, MAX_EDGES = 24, 40
MAX_TEXT, MAX_LABEL, MAX_TITLE = 120, 18, 90
PER_ROW = 3  # fits half a screen
BOX_W, GAP_X, GAP_Y, PAD = 260, 70, 100, 18
LINE_H, WRAP = 25, 23
WIND_ROWS = 4  # a chain longer than this winds down the page: one thin column is too small to read
WIND_GAP_X = 170  # room for the words on a sideways arrow
INK, LINE = "#14202b", "#16588c"
ROW_FILLS = ("#cde5f7", "#e3f1fb", "#d5f0ec")
END_FILL = "#fff1bf"

_EDGE_RE = re.compile(r"^(?P<a>[\w .'-]{1,60}?)\s*(?:->|=>|→)\s*(?P<b>[\w .'-]{1,60}?)\s*(?::\s*(?P<label>.+))?$")
_NODE_RE = re.compile(r"^(?P<id>[\w'-]{1,30})\s*:\s*(?P<text>.+)$")


class Edge(NamedTuple):
    a: str
    b: str
    label: str = ""


class Box(NamedTuple):
    x: float
    y: float
    w: float
    h: float

    @property
    def cx(self) -> float:
        return self.x + self.w / 2

    @property
    def cy(self) -> float:
        return self.y + self.h / 2


def _plain(text: str, limit: int) -> str:
    text = " ".join(text.replace("\\n", " ").split()).strip().strip("\"“”").strip()
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _label(text: str) -> str:
    """Whole words that fit on an arrow without covering a box."""
    return textwrap.shorten(_plain(text, 200), MAX_LABEL, placeholder="")


def parse_diagram(rest: str) -> dict | str:
    """{"title", "nodes": {id: text}, "edges": [...]}, or what is wrong with it."""
    title, nodes, edges = "", {}, []
    if m := re.match(r"\s*\"((?:[^\"\\]|\\.)*)\"\s*(?:\||$)", rest):
        title, rest = _plain(m.group(1).replace('\\"', '"'), MAX_TITLE), rest[m.end():]
    for i, part in enumerate(p.strip() for p in rest.split("|")):
        if not part:
            continue
        if m := _EDGE_RE.match(part):
            edges.append(Edge(m["a"].strip(), m["b"].strip(), _label(m["label"] or "")))
        elif m := _NODE_RE.match(part):
            nodes[m["id"]] = _plain(m["text"], MAX_TEXT)
        elif i == 0 and not title:
            title = _plain(part, MAX_TITLE)
        else:
            return f"cannot read {part[:40]!r}; write `id: text` or `a -> b: label`"
    for name in (n for e in edges for n in e[:2]):
        nodes.setdefault(name, name)
    if not nodes:
        return 'needs boxes: diagram "Title" | a: First | b: Second | a -> b: why'
    if len(nodes) > MAX_NODES or len(edges) > MAX_EDGES:
        return f"at most {MAX_NODES} boxes and {MAX_EDGES} arrows"
    return {"title": title, "nodes": nodes, "edges": [list(e) for e in edges if e.a != e.b]}


def _rows(nodes: dict[str, str], edges: list[Edge]) -> list[list[str]]:
    """Boxes from top to bottom: every box below the ones that point at it."""
    out = {n: [e.b for e in edges if e.a == n] for n in nodes}
    state: dict[str, int] = {}
    order: list[str] = []
    back: set[tuple[str, str]] = set()

    def visit(n: str) -> None:
        state[n] = 1
        for b in out[n]:
            if state.get(b) == 1:
                back.add((n, b))  # closes a loop: drawn, but not used for the order
            elif b not in state:
                visit(b)
        state[n] = 2
        order.append(n)

    has_parent = {e.b for e in edges}
    for n in sorted(nodes, key=lambda n: n in has_parent):
        if n not in state:
            visit(n)
    rank = dict.fromkeys(nodes, 0)
    for n in reversed(order):
        for b in out[n]:
            if (n, b) not in back:
                rank[b] = max(rank[b], rank[n] + 1)
    linked = {x for e in edges for x in e[:2]}
    if linked:
        for n in nodes:
            if n not in linked:
                rank[n] = max(rank[x] for x in linked) + 1
    rows: list[list[str]] = []
    place: dict[str, float] = {}
    for r in range(max(rank.values()) + 1):
        names = [n for n in nodes if rank[n] == r]
        above = {n: [place[e.a] for e in edges if e.b == n and e.a in place] for n in names}
        names.sort(key=lambda n: sum(above[n]) / len(above[n]) if above[n] else 0.5)
        for i in range(0, len(names), PER_ROW):
            row = names[i : i + PER_ROW]
            rows.append(row)
            place |= {n: (k + 0.5) / len(row) for k, n in enumerate(row)}
    return rows


def _crosses(p: tuple[float, float], q: tuple[float, float], boxes: list[Box]) -> bool:
    points = [(p[0] + (q[0] - p[0]) * t / 40, p[1] + (q[1] - p[1]) * t / 40) for t in range(1, 40)]
    return any(b.x - 8 < x < b.x + b.w + 8 and b.y - 8 < y < b.y + b.h + 8 for b in boxes for x, y in points)


def _wind(rows: list[list[str]]) -> list[list[str | None]] | None:
    """A long chain as a grid read like a plough: left to right, then right to left."""
    names = [n for row in rows for n in row]
    if len(rows) <= WIND_ROWS or len(names) > 1.6 * len(rows):
        return None
    cols = 2 if len(names) <= 10 else 3
    grid: list[list[str | None]] = []
    for i in range(0, len(names), cols):
        row: list[str | None] = [*names[i : i + cols]]
        row += [None] * (cols - len(row))
        grid.append(row[::-1] if len(grid) % 2 else row)
    return grid


def _around(s: Box, t: Box, boxes: dict[str, Box], lanes: list[int]) -> list[tuple[float, float]]:
    """Out through the space between two rows, along the nearer side, and back in the same way."""
    side = 0 if s.cx < (min(b.x for b in boxes.values()) + max(b.x + b.w for b in boxes.values())) / 2 else 1
    lanes[side] += 1
    shift = 10 * (sum(lanes) % 4)
    x = max(b.x + b.w for b in boxes.values()) + 50 + 34 * lanes[1] if side else min(b.x for b in boxes.values()) - 50 - 34 * lanes[0]
    out_x, in_x = s.cx + 30, t.cx - 30  # beside the arrows that already use the middle
    low, high = s.y + s.h + 24 + shift, t.y - 24 - shift
    return [(out_x, s.y + s.h + 4), (out_x, low), (x, low), (x, high), (in_x, high), (in_x, t.y - 4)]


def _path(a: str, b: str, boxes: dict[str, Box], lanes: list[int], winding: bool = False) -> list[tuple[float, float]]:
    """Straight where nothing is in the way, else around the side."""
    s, t = boxes[a], boxes[b]
    others = [box for n, box in boxes.items() if n not in (a, b)]
    if s.y == t.y:
        p, q = ((s.x + s.w + 4, s.cy), (t.x - 4, t.cy)) if s.x < t.x else ((s.x - 4, s.cy), (t.x + t.w + 4, t.cy))
    elif s.y < t.y:
        p, q = (s.cx, s.y + s.h + 4), (t.cx, t.y - 4)
    else:
        p, q = (s.cx, s.y - 4), (t.cx, t.y + t.h + 4)
    down = s.y < t.y
    if winding and t.y - s.y > 2.2 * GAP_Y:  # more than one row down
        return _around(s, t, boxes, lanes)
    if (down or s.y == t.y) and not _crosses(p, q, others):
        return [p, q]
    if winding:
        return _around(s, t, boxes, lanes)
    side = 0 if down else 1
    lanes[side] += 1
    if down:
        x = max(box.x + box.w for box in boxes.values()) + 34 * lanes[side]
        return [(s.x + s.w + 4, s.cy), (x, s.cy), (x, t.cy), (t.x + t.w + 4, t.cy)]
    x = min(box.x for box in boxes.values()) - 34 * lanes[side]
    return [(s.x - 4, s.cy), (x, s.cy), (x, t.cy), (t.x - 4, t.cy)]


def excalidraw_clipboard(drawing: dict) -> str:
    """The text Excalidraw itself puts on the clipboard when shapes are copied."""
    nodes: dict[str, str] = drawing["nodes"]
    edges = [Edge(*e) for e in drawing["edges"]]
    wrapped = {n: textwrap.wrap(t, WRAP) or [t] for n, t in nodes.items()}
    rows: list[list[str | None]] = [*_rows(nodes, edges)]
    last = rows[-1] if len(rows) > 1 else []
    winding = _wind(rows)
    if winding:
        rows, last = winding, last[-1:]
    gap = WIND_GAP_X if winding else GAP_X
    boxes: dict[str, Box] = {}
    fills: dict[str, str] = {}
    y = 0.0
    for r, row in enumerate(rows):
        height = max(len(wrapped[n]) for n in row if n) * LINE_H + 2 * PAD
        x = -(len(row) * BOX_W + (len(row) - 1) * gap) / 2
        for n in row:
            if n:
                boxes[n] = Box(x, y, BOX_W, height)
                fills[n] = END_FILL if n in last else ROW_FILLS[r % len(ROW_FILLS)]
            x += BOX_W + gap
        y += height + GAP_Y

    def text(id_: str, body: str, x: float, y: float, w: float, size: int = 20, *, inside: str | None = None, color: str = INK) -> dict:
        lines = body.count("\n") + 1
        return {"id": id_, "type": "text", "x": x, "y": y, "width": w, "height": lines * size * 1.25, "text": body, "originalText": body,
                "fontSize": size, "fontFamily": 5, "lineHeight": 1.25, "textAlign": "center", "verticalAlign": "middle",
                "containerId": inside, "strokeColor": color, "autoResize": True}

    out: list[dict] = []
    if drawing["title"]:
        title = "\n".join(textwrap.wrap(drawing["title"], 36))
        w = max(len(line) for line in title.split("\n")) * 21
        out.append(text("title", title, -w / 2, -60 - 45 * (title.count("\n") + 1), w, 36, color=LINE))
    ids = {n: f"n{i}" for i, n in enumerate(nodes)}
    arrows: list[dict] = []
    links: dict[str, list[dict]] = {n: [] for n in nodes}
    lanes = [0, 0]
    for i, e in enumerate(edges):
        path = _path(e.a, e.b, boxes, lanes, bool(winding))
        x0, y0 = path[0]
        points = [[px - x0, py - y0] for px, py in path]
        arrow = {"id": f"e{i}", "type": "arrow", "x": x0, "y": y0, "points": points,
                 "width": max(p[0] for p in points) - min(p[0] for p in points),
                 "height": max(p[1] for p in points) - min(p[1] for p in points),
                 "strokeColor": LINE, "strokeWidth": 2, "roughness": 1, "endArrowhead": "arrow",
                 "startBinding": {"elementId": ids[e.a], "focus": 0, "gap": 4}, "endBinding": {"elementId": ids[e.b], "focus": 0, "gap": 4}}
        arrows.append(arrow)
        for n in (e.a, e.b):
            links[n].append({"type": "arrow", "id": arrow["id"]})
        if e.label:
            (ax, ay), (bx, by) = path[len(path) // 2 - 1], path[len(path) // 2]
            w = len(e.label) * 9
            arrow["boundElements"] = [{"type": "text", "id": f"e{i}t"}]
            arrows.append(text(f"e{i}t", e.label, (ax + bx) / 2 - w / 2, (ay + by) / 2 - 10, w, 16, inside=arrow["id"], color=LINE))
    for n, box in boxes.items():
        lines = wrapped[n]
        h = len(lines) * LINE_H
        out.append({"id": ids[n], "type": "rectangle", "x": box.x, "y": box.y, "width": box.w, "height": box.h, "strokeColor": LINE,
                    "backgroundColor": fills[n], "fillStyle": "solid", "strokeWidth": 2, "roughness": 1, "roundness": {"type": 3},
                    "boundElements": [{"type": "text", "id": ids[n] + "t"}, *links[n]]})
        out.append(text(ids[n] + "t", "\n".join(lines), box.x + 10, box.cy - h / 2, box.w - 20, inside=ids[n]))
    return json.dumps({"type": "excalidraw/clipboard", "elements": out + arrows, "files": {}}, ensure_ascii=False)
