"""One `diagram` line becomes a laid-out drawing, pasted in one go."""
import json

import pytest

from skydrift.commands import Command, Rejected, parse_line
from skydrift.diagram import excalidraw_clipboard

LINE = ('diagram "Always-on agents: a survey" | event: New event | agent: Agent wakes up | mem: Long-term memory | act: Acts for you'
        " | event -> agent: triggers | agent -> mem: saves what it learned | mem -> agent | agent -> act")


def drawn(line):
    cmd = parse_line(line)
    assert isinstance(cmd, Command), cmd
    data = json.loads(excalidraw_clipboard(cmd.args))
    assert data["type"] == "excalidraw/clipboard"
    return data["elements"]


def boxes(elements):
    texts = {e["containerId"]: e["text"].replace("\n", " ") for e in elements if e["type"] == "text" and e["containerId"]}
    return {texts[e["id"]]: e for e in elements if e["type"] == "rectangle"}


def test_names_links_and_title_are_read():
    cmd = parse_line(LINE)
    assert cmd.verb == "diagram" and cmd.args["title"] == "Always-on agents: a survey"
    assert cmd.args["nodes"]["mem"] == "Long-term memory"
    assert ["event", "agent", "triggers"] in cmd.args["edges"] and len(cmd.args["edges"]) == 4


def test_boxes_follow_the_arrows_downward_and_never_overlap():
    b = boxes(drawn(LINE))
    assert b["New event"]["y"] < b["Agent wakes up"]["y"] < b["Acts for you"]["y"]
    r = list(b.values())
    for i, p in enumerate(r):
        for q in r[i + 1:]:
            assert p["x"] + p["width"] <= q["x"] or q["x"] + q["width"] <= p["x"] or p["y"] + p["height"] <= q["y"] or q["y"] + q["height"] <= p["y"]


def test_every_arrow_is_tied_to_its_boxes():
    els = drawn(LINE)
    ids = {e["id"] for e in els}
    arrows = [e for e in els if e["type"] == "arrow"]
    assert len(arrows) == 4 and len(ids) == len(els)
    assert all(a["startBinding"]["elementId"] in ids and a["endBinding"]["elementId"] in ids for a in arrows)


def test_an_arrow_goes_around_a_box_in_its_way():
    els = drawn('diagram "T" | a: A | b: B | c: C | a -> b | b -> c | a -> c')
    assert sorted(len(e["points"]) for e in els if e["type"] == "arrow") == [2, 2, 4]


STEPS = " | ".join(f"s{i}: Step number {i}" for i in range(1, 10))
CHAIN = " | ".join(f"s{i} -> s{i + 1}: next" for i in range(1, 9))


def test_a_long_chain_winds_down_the_page_and_stays_readable():
    b = boxes(drawn(f'diagram "Nine steps" | {STEPS} | {CHAIN} | s8 -> s3: repeats | s9 -> s1'))
    width = max(e["x"] + e["width"] for e in b.values()) - min(e["x"] for e in b.values())
    height = max(e["y"] + e["height"] for e in b.values()) - min(e["y"] for e in b.values())
    assert height < 1.6 * width  # half a screen is about that shape
    one, two, three, four = (b[f"Step number {i}"] for i in range(1, 5))
    assert one["y"] == two["y"] and two["x"] > one["x"]
    assert three["x"] == two["x"] and three["y"] > two["y"] and four["x"] == one["x"]


def test_no_line_runs_through_a_box():
    els = drawn(f'diagram "Nine steps" | {STEPS} | {CHAIN} | s8 -> s3: repeats | s9 -> s1 | s1 -> s6')
    rects = [e for e in els if e["type"] == "rectangle"]
    for a in (e for e in els if e["type"] == "arrow"):
        points = [(a["x"] + x, a["y"] + y) for x, y in a["points"]]
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            for t in range(41):
                x, y = x0 + (x1 - x0) * t / 40, y0 + (y1 - y0) * t / 40
                assert not any(r["x"] < x < r["x"] + r["width"] and r["y"] < y < r["y"] + r["height"] for r in rects), a


@pytest.mark.parametrize("line", [
    "diagram a -> b", 'diagram "Loop" | a -> b | b -> a', 'diagram "One" | a: only', 'diagram "Wide" | ' + " | ".join(f"hub -> n{i}" for i in range(9)),
    'diagram Plain title | a: x | b: y | a → b: why'])
def test_odd_shapes_still_draw(line):
    assert boxes(drawn(line))


@pytest.mark.parametrize("line", ['diagram "Empty"', "diagram", 'diagram "T" | just words here', 'diagram "T" | ' + " | ".join(f"n{i}: x" for i in range(30))])
def test_a_line_without_a_drawing_is_refused_with_a_reason(line):
    assert isinstance(parse_line(line), Rejected)


def test_prose_is_not_a_command():
    assert parse_line("Diagram of the system follows") is None


def test_a_long_label_keeps_only_the_words_that_fit():
    cmd = parse_line('diagram "T" | a: A | b: B | a -> b: authority scope provenance and more')
    assert cmd.args["edges"] == [["a", "b", "authority scope"]]


def test_a_long_title_has_room_for_every_letter():
    """Excalidraw cuts text at its box, and its hand-drawn letters are wide."""
    line = 'diagram "Always-On Agents: Persistent State and Governance" | a: One | b: Two | a -> b'
    title = next(e for e in drawn(line) if e["type"] == "text" and "Always-On" in e["text"])
    assert title["width"] >= 0.58 * title["fontSize"] * max(len(x) for x in title["text"].split("\n"))
