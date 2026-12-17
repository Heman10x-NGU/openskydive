"""Names the voice model gets wrong, put right before the rules and the planner see them."""
import pytest

from skydrift.fastpath import FastPath
from skydrift.misheard import fix_names

ARXIV = 'open_url "https://arxiv.org"'


def lines(text):
    res = FastPath().match(fix_names(text), app="Dia")
    return [c.raw for c in res.commands] if res else None


@pytest.mark.parametrize("heard,meant", [
    ("Can you open archive.org?", "Can you open arxiv.org?"),
    ("Can you open rziv.org", "Can you open arxiv.org"),
    ("rcube.org", "arxiv.org"),
    ("go to archive dot org", "go to arxiv.org"),
    ("I mean archive.org for research papers", "I mean arxiv.org for research papers"),
    ("on the left archive.org and on the right Excalibra", "on the left arxiv.org and on the right Excalidraw"),
    ("the cleared excali draw should be open", "the cleared Excalidraw should be open"),
    ("open Excalibur on the right", "open Excalidraw on the right"),
    ("and here you open Excalib", "and here you open Excalidraw"),
])
def test_names_seen_in_real_sessions(heard, meant):
    assert fix_names(heard) == meant


@pytest.mark.parametrize("text", [
    "open the Internet Archive", "open archive.org, the Internet Archive", "show archive.org on the Wayback Machine",
    "open https://web.archive.org/web/2020/example.com", "archive this email", "open the archive folder",
    "tell me the story of Excalibur", "where is the Sea of Azov", "open myarchive.org", "open arxiv.org", "open archive.org/details/texts"])
def test_other_words_stay(text):
    assert fix_names(text) == text


@pytest.mark.parametrize("said", ["Can you open archive.org?", "Can you or can you open archive.org?", "Can you open rziv.org",
                                  "Can you open archive.org from Cornell for research papers?", "open archive.org for papers"])
def test_arxiv_opens_at_once(said):
    assert lines(said) == [ARXIV]


def test_a_search_in_a_named_browser():
    (line,) = lines("Can you open archive.org in my DIA browser and search for recursive self-improvement papers?")
    assert "arxiv.org/search/?query=%22recursive+self-improvement%22" in line and line.endswith('"Dia"')


def test_papers_in_a_subject():
    (line,) = lines("Can you search for research papers in always on agents?")
    assert "arxiv.org/search/?query=always+on+agents" in line or "%22always+on+agents%22" in line


@pytest.mark.parametrize("said", ["search for papers in my folder", "find papers in the downloads folder", "find papers in Finder"])
def test_papers_on_this_mac_are_not_on_arxiv(said):
    assert "arxiv" not in str(lines(said))


@pytest.mark.parametrize("said", ["find papers in slack", "show me papers in the browser", "look up papers in the library", "find research papers in Notion"])
def test_papers_in_an_app_are_not_on_arxiv(said):
    assert "arxiv" not in str(lines(said))


def test_words_to_type_keep_what_was_said():
    assert fix_names("type archive.org is great") == "type archive.org is great"
