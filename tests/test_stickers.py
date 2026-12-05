from datetime import date

import pytest

from printpal.stickers import format_date, render_sheet, sticker_count, strip_texts, usable_height

DATE_A = date(2026, 12, 4)
DATE_B = date(2026, 12, 5)


@pytest.mark.parametrize(("height", "expected"), [(6.0, 23), (6.75, 25), (0.01, 1)])
def test_sticker_count(height, expected):
    assert sticker_count(height) == expected


def test_format_date():
    assert format_date(DATE_A) == "12/04"
    assert format_date(date(2026, 1, 9)) == "01/09"


def test_strip_texts_one_date():
    assert strip_texts("  SMS  ", DATE_A, 3) == ["SMS 12/04"] * 3
    assert strip_texts("  ", DATE_A, 1) == ["12/04"]


@pytest.mark.parametrize(("count_a", "expected_a"), [(0, 0), (2, 2), (8, 3), (-1, 0), (None, 3)])
def test_strip_texts_two_dates(count_a, expected_a):
    assert strip_texts("SMS", DATE_A, 3, DATE_B, count_a) == (
        ["SMS 12/04"] * expected_a + ["SMS 12/05"] * (3 - expected_a)
    )


def test_render_sheet():
    texts = strip_texts("SMS", DATE_A, 3, DATE_B, 1)
    plain = render_sheet(texts, 4, 6.75, dpi=60, cut_guides=False)
    guided = render_sheet(texts, 4, 6.75, dpi=60)
    assert plain.size == guided.size == (240, 405)
    assert guided.info["dpi"] == plain.info["dpi"] == (60, 60)

    for top in (0, 135, 270):
        assert plain.crop((0, top, 240, top + 135)).getextrema() == (0, 255)
    for y in (135, 270):
        assert plain.crop((0, y, 240, y + 1)).getextrema() == (255, 255)
        assert guided.crop((0, y, 240, y + 1)).getextrema() == (0, 255)
    for y in (0, 404):
        assert guided.crop((0, y, 240, y + 1)).getextrema() == (255, 255)


def test_doctab_page_uses_top_six_inches():
    assert usable_height(6.75) == 6.0
    assert usable_height(6.0) == 6.0
    assert usable_height(8.0) == 8.0
    assert sticker_count(usable_height(6.75)) == 23
    img = render_sheet(["SMS 12/04"] * 23, 4, 6.75, dpi=60, content_h_in=6.0)
    assert img.size == (240, 405)
    tail = img.crop((0, 361, 240, 405))          # the bottom 0.73 in
    assert tail.getextrema() == (255, 255)       # left blank
    assert img.crop((0, 0, 240, 360)).getextrema()[0] < 128
