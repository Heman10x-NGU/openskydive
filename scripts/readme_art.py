"""Draws the animated pictures in the README: docs/assets/*-{light,dark}.svg.

    python scripts/readme_art.py

GitHub shows an SVG as an image: CSS animation runs, scripts and web fonts do
not. Every picture is complete without its animation, so it still reads with
Reduce Motion on.
"""
from pathlib import Path

NAME = "Skydrift"
TAGLINE = "Say it. Your Mac does it."
LINE = ("OpenSkydive: the open-source Skydive for Mac.", "It runs on the AI plan you already pay for.")
SAID = ["open arXiv and find papers on always-on agents", "split the window and open Excalidraw",
        "explain this paper in a drawing", "show my pull requests in vLLM"]

OUT = Path(__file__).resolve().parent.parent / "docs" / "assets"
FONT = "-apple-system,BlinkMacSystemFont,'SF Pro Display','Segoe UI',Helvetica,Arial,sans-serif"
LIGHT = {"sky": ("#1F6FAE", "#4FA3DC", "#A9DAF7"), "paper": "#F3FAFF", "box": "#FFFFFF", "line": "#B5D6EC", "ink": "#15232F",
         "soft": "#435B6E", "accent": "#1F7FC4", "tint": "#E1F1FC", "track": "#DCEDF9"}
DARK = {"sky": ("#0C2238", "#1B4E78", "#3C86B8"), "paper": "#0F1A24", "box": "#172532", "line": "#2F4A60", "ink": "#E9F1F7",
        "soft": "#9FB2C2", "accent": "#8CCBF2", "tint": "#1D3447", "track": "#1D2F3F"}
STILL = "@media (prefers-reduced-motion:reduce){*{animation:none!important}.move{display:none}}"


def svg(w: int, h: int, label: str, css: str, body: str) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-label="{label}" '
            f'font-family="{FONT}"><title>{label}</title><style>{css}{STILL}</style>{body}</svg>\n')


def mark(pitch: int = 29) -> tuple[str, str]:
    """The app's dotted mark (DotMark.swift): the pointer stands, its wings follow a voice, wind runs past."""
    reach = [(0, 6), (3, 7), (6, 8), None, (3, 8), (5, 8), (7, 8)]  # lit rows per column, from the middle outward
    css = (".p,.q,.n{transform-box:fill-box;transform-origin:center}"
           ".q{animation:wind 2.6s linear infinite}@keyframes wind{0%{opacity:.2;transform:scale(.4)}4%{opacity:.85;transform:scale(.8)}34%,100%{opacity:.2;transform:scale(.4)}}"
           ".p{animation:pulse 4.2s ease-in-out infinite}@keyframes pulse{0%,30%,100%{transform:scale(1)}12%{transform:scale(1.14)}}")
    for height in range(9):  # a higher dot of a wing is lit for a shorter part of each beat
        on = 46 - height * 5
        css += (f".h{height}{{animation:h{height} 2.2s ease-in-out infinite}}@keyframes h{height}{{0%,{50 - on - 4:.0f}%,{50 + on + 4:.0f}%,100%{{opacity:.2;transform:scale(.4)}}"
                f"{50 - on:.0f}%,{50 + on:.0f}%{{opacity:1;transform:scale(1)}}}}")
    out = ""
    for column in range(13):
        x = abs(column - 6)
        for row in range(9):
            at = f'cx="{(column - 6) * pitch}" cy="{(row - 4) * pitch}" r="{pitch * .43:.1f}" fill="#fff"'
            lit = reach[x] and reach[x][0] <= row <= reach[x][1]
            if x > 3 and row > x - 4:
                out += f'<circle class="n h{8 - row}" style="animation-delay:{-(x * .31 + (column > 6) * .12):.2f}s" {at} opacity="{1 if lit else .2}"/>'
            elif lit:
                out += f'<circle class="p" style="animation-delay:{(8 - row) * .07:.2f}s" {at}/>'
            else:
                out += f'<circle class="q" style="animation-delay:{row * .085 - column * 37 % 26 / 10:.2f}s" {at} opacity=".2"/>'
    return out, css


def hero(c: dict) -> str:
    each, total = 3, 3 * len(SAID)
    show = 100 / len(SAID)
    css = (".f{animation:float 5s ease-in-out infinite}@keyframes float{50%{transform:translateY(-9px)}}"
           ".c1{animation:drift 26s ease-in-out infinite alternate}.c2{animation:drift 34s ease-in-out infinite alternate-reverse}"
           "@keyframes drift{from{transform:translateX(-50px)}to{transform:translateX(70px)}}"
           ".shine{animation:shine 7s ease-in-out infinite}@keyframes shine{0%,45%{transform:translateX(-700px)}85%,100%{transform:translateX(1700px)}}"
           f".s{{opacity:0;animation:say {total}s infinite}}.s0{{opacity:1}}"
           f"@keyframes say{{0%{{opacity:0;transform:translateY(8px)}}{show * .12:.2f}%,{show * .88:.2f}%{{opacity:1;transform:none}}"
           f"{show:.2f}%,100%{{opacity:0;transform:translateY(-8px)}}}}")
    dots, dot_css = mark()
    css += dot_css
    said = "".join(f'<text class="s s{i}" style="animation-delay:{i * each}s" x="118" y="348" font-size="25" fill="#fff">“{t}”</text>' for i, t in enumerate(SAID))
    a, b, d = c["sky"]
    body = f'''<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop stop-color="{a}"/><stop offset=".55" stop-color="{b}"/><stop offset="1" stop-color="{d}"/></linearGradient>
<linearGradient id="sh"><stop stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".2"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
<filter id="soft" x="-30%" y="-60%" width="160%" height="220%"><feGaussianBlur stdDeviation="20"/></filter>
<filter id="lift" x="-30%" y="-30%" width="160%" height="170%"><feDropShadow dx="0" dy="8" stdDeviation="9" flood-color="#0F3D63" flood-opacity=".35"/></filter>
<clipPath id="r"><rect width="1280" height="420" rx="24"/></clipPath></defs>
<g clip-path="url(#r)"><rect width="1280" height="420" fill="url(#sky)"/>
<g fill="#fff" filter="url(#soft)"><g class="c1" opacity=".42"><ellipse cx="960" cy="405" rx="260" ry="46"/><ellipse cx="1080" cy="372" rx="140" ry="40"/></g>
<g class="c2" opacity=".28"><ellipse cx="330" cy="428" rx="330" ry="42"/><ellipse cx="620" cy="60" rx="190" ry="20"/></g></g>
<g transform="rotate(18 640 210)"><rect class="shine move" x="0" y="-300" width="220" height="1100" fill="url(#sh)"/></g>
<text x="64" y="142" font-size="86" font-weight="700" letter-spacing="-2" fill="#fff">{NAME}</text>
<text x="66" y="204" font-size="38" font-weight="600" fill="#fff">{TAGLINE}</text>
<text x="66" y="246" font-size="24" fill="#fff">{LINE[0]}</text><text x="66" y="278" font-size="24" fill="#fff">{LINE[1]}</text>
<rect x="64" y="308" width="650" height="62" rx="31" fill="#0B2439" opacity=".42"/><circle cx="94" cy="339" r="8" fill="#fff"/>{said}
<g transform="translate(1010 190)"><g class="f">{dots}</g></g></g>'''
    return svg(1280, 420, f"{NAME}. {TAGLINE} {' '.join(LINE)}", css, body)


def flow(c: dict) -> str:
    def box(x: int, y: int, w: int, name: str, sub: str, cls: str = "") -> str:
        return (f'<rect x="{x}" y="{y}" width="{w}" height="90" rx="10" fill="{c["box"]}" stroke="{c["line"]}" stroke-width="1.5"/>'
                + (f'<rect class="{cls} move" x="{x}" y="{y}" width="{w}" height="90" rx="10" fill="{c["tint"]}" stroke="{c["accent"]}" stroke-width="2.5"/>' if cls else "")
                + f'<text x="{x + w / 2}" y="{y + 40}" text-anchor="middle" font-size="23" font-weight="600" fill="{c["ink"]}">{name}</text>'
                f'<text x="{x + w / 2}" y="{y + 67}" text-anchor="middle" font-size="18" fill="{c["soft"]}">{sub}</text>')

    ways = ["M230 185H552Q560 185 560 177V123Q560 115 568 115H950", "M230 185H552Q560 185 560 193V247Q560 255 568 255H907Q915 255 915 247V123Q915 115 923 115H950",
            "M230 185H552Q560 185 560 193V407Q560 415 568 415H907Q915 415 915 407V123Q915 115 923 115H950"]
    # One request at a time takes one of the three ways; each has a third of the cycle.
    css = (".w{stroke-dasharray:" + "0 .017 " * 7 + "0 3;stroke-dashoffset:.13;animation:run 10.5s cubic-bezier(.45,.1,.55,.9) infinite}"
           "@keyframes run{0%{stroke-dashoffset:.13}26%,100%{stroke-dashoffset:-1.02}}"
           ".g{opacity:0;animation:glow 10.5s ease-in-out infinite}@keyframes glow{0%,9%{opacity:0}14%,19%{opacity:1}25%,100%{opacity:0}}"
           ".e{opacity:0;animation:end 3.5s ease-in-out infinite}@keyframes end{0%,70%{opacity:0}78%,88%{opacity:1}100%{opacity:0}}"
           ".d1{animation-delay:3.5s}.d2{animation-delay:7s}")
    grey = f'fill="none" stroke="{c["line"]}" stroke-width="2.5"'
    body = (f'<defs><pattern id="dots" width="20" height="20" patternUnits="userSpaceOnUse"><circle cx="10" cy="10" r="1.3" fill="{c["line"]}" opacity=".55"/></pattern></defs>'
            f'<rect width="1280" height="490" rx="20" fill="{c["paper"]}"/><rect width="1280" height="490" rx="20" fill="url(#dots)"/>'
            f'<rect x="284" y="26" width="950" height="304" rx="14" fill="none" stroke="{c["accent"]}" stroke-opacity=".5" stroke-width="1.5" stroke-dasharray="6 6"/>'
            f'<text x="306" y="58" font-size="18" font-weight="600" fill="{c["accent"]}">Stays on your Mac</text>'
            + "".join(f'<path d="{w}" {grey}/>' for w in ways) + f'<path d="M1085 160V210" {grey}/>'
            + "".join(f'<path class="w d{i} move" pathLength="1" d="{w}" fill="none" stroke="{c["accent"]}" stroke-width="9" stroke-linecap="round"/>' for i, w in enumerate(ways))
            + box(30, 140, 200, "You speak", "any app, any time") + box(310, 140, 210, "Speech to text", "about 40 ms")
            + box(600, 70, 270, "Instant rules", "about 8 ms", "g d0") + box(600, 210, 270, "Small local model", "about 50 ms", "g d1")
            + box(600, 370, 270, "Your AI model", "ChatGPT, Claude, Gemini", "g d2")
            + box(950, 70, 270, "Safety check", "every single step") + box(950, 210, 270, "Your Mac does it", "click, type, open, draw", "e")
            + "".join(f'<text x="950" y="{y}" font-size="19" fill="{c["soft"]}">{t}</text>' for y, t in
                      ((390, "Only this step can leave"), (416, "your Mac. Pick a local"), (442, "model and nothing does."))))
    return svg(1280, 490, "You speak. Your Mac turns it into text, then instant rules, a small local model, or your own AI model decide. "
               "Every step passes a safety check before your Mac does it.", css, body)


def speed(c: dict) -> str:
    cycle, lead = 6.5, .6
    rows = [("Do a shortcut", "7.6 ms", .0076), ("Turn speech into text", "38 ms", .038), ("Local model picks a button", "54 ms", .054),
            ("ChatGPT looks and clicks", "2.9 s", 2.907)]
    css, body = "", f'<rect width="1280" height="390" rx="20" fill="{c["paper"]}"/>'
    body += (f'<defs><linearGradient id="g"><stop stop-color="{c["sky"][1]}"/><stop offset="1" stop-color="{c["accent"]}"/></linearGradient></defs>'
             f'<text x="44" y="62" font-size="28" font-weight="700" fill="{c["ink"]}">Each bar fills in the time that step really takes</text>')
    at = lead / cycle * 100
    for i, (name, time, seconds) in enumerate(rows):
        y, end = 100 + i * 66, at + seconds / cycle * 100
        css += (f".r{i}{{transform-box:fill-box;transform-origin:0 0;animation:r{i} {cycle}s linear infinite}}"
                f"@keyframes r{i}{{0%,{at:.3f}%{{transform:scaleX(0);opacity:1}}{end:.3f}%,92%{{transform:scaleX(1);opacity:1}}98%,100%{{transform:scaleX(1);opacity:0}}}}")
        body += (f'<text x="44" y="{y + 31}" font-size="23" fill="{c["ink"]}">{name}</text><rect x="370" y="{y + 10}" width="690" height="28" rx="14" fill="{c["track"]}"/>'
                 f'<clipPath id="k{i}"><rect x="370" y="{y + 10}" width="690" height="28" rx="14"/></clipPath><g clip-path="url(#k{i})">'
                 f'<rect class="r{i}" x="370" y="{y + 10}" width="690" height="28" fill="url(#g)"/></g>'
                 f'<text x="1236" y="{y + 33}" text-anchor="end" font-size="28" font-weight="700" fill="{c["accent"]}">{time}</text>')
    body += f'<text x="44" y="368" font-size="18" fill="{c["soft"]}">Middle value of repeated runs on an Apple M4 with 16 GB. Each step is timed on its own.</text>'
    return svg(1280, 390, "Measured on an Apple M4: " + ", ".join(f"{n} {t}" for n, t, _ in rows), css, body)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for theme, colors in (("light", LIGHT), ("dark", DARK)):
        for draw in (hero, flow, speed):
            (OUT / f"{draw.__name__}-{theme}.svg").write_text(draw(colors))
