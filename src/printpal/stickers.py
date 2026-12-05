"""Lay out a thermal label sheet of cut-apart date stickers."""
from __future__ import annotations

from datetime import date
from math import floor

from PIL import Image, ImageDraw, ImageFont

STRIP_PITCH_IN = 0.26

# A FedEx doc-tab label is 4 x 6.75 in: a 4x6 label plus a 0.75 in tab. The shop's
# printer for it shifts everything down by the tab (driver vertical offset), so
# only the top 6 in of the page lands on the label; the rest would be cut off.
DOCTAB_PAGE_IN = (6.6, 6.9)
DOCTAB_LABEL_IN = 6.0


def usable_height(page_h_in: float) -> float:
    """The part of the page, from the top, that stickers may use."""
    lo, hi = DOCTAB_PAGE_IN
    return DOCTAB_LABEL_IN if lo <= page_h_in <= hi else page_h_in


def sticker_count(page_h_in: float) -> int:
    return max(1, floor(page_h_in / STRIP_PITCH_IN + 1e-6))


def format_date(d: date) -> str:
    return f"{d.month:02d}/{d.day:02d}"


def strip_texts(prefix: str, date_a: date, n: int, date_b: date | None = None,
                count_a: int | None = None) -> list[str]:
    prefix = prefix.strip()

    def text(d: date) -> str:
        return f"{prefix} {format_date(d)}" if prefix else format_date(d)

    if date_b is None:
        return [text(date_a)] * n
    split = n if count_a is None else max(0, min(n, count_a))
    return [text(date_a)] * split + [text(date_b)] * (n - split)


def _font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    for name in ("arialbd.ttf", "Arial Bold.ttf", "DejaVuSans-Bold.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default(size=size)


def _fit_text(draw: ImageDraw.ImageDraw, text: str, max_w: float, max_h: float,
              max_size: int):
    low, high = 1, max_size
    best = None
    while low <= high:
        size = (low + high) // 2
        font = _font(size)
        left, top, right, bottom = draw.textbbox((0, 0), text, font=font)
        if right - left <= max_w and bottom - top <= max_h:
            best = font, (left, top, right, bottom)
            low = size + 1
        else:
            high = size - 1
    return best


def render_sheet(texts: list[str], page_w_in: float, page_h_in: float,
                 dpi: int = 300, cut_guides: bool = True,
                 content_h_in: float | None = None) -> Image.Image:
    """The whole page; the strips fill its top ``content_h_in`` (default: all)."""
    width, page_height = round(page_w_in * dpi), round(page_h_in * dpi)
    image = Image.new("L", (width, page_height), 255)
    image.info["dpi"] = (dpi, dpi)
    height = page_height if content_h_in is None else min(page_height, round(content_h_in * dpi))
    if not texts or not width or not height:
        return image

    draw = ImageDraw.Draw(image)
    row_height = height / len(texts)
    fitted = {
        text: _fit_text(draw, text, width * 0.92, row_height * 0.70,
                        max(1, round(row_height * 2)))
        for text in dict.fromkeys(texts) if text
    }
    for i, text in enumerate(texts):
        fit = fitted.get(text)
        if fit is not None:
            font, (left, top, right, bottom) = fit
            x = (width - left - right) / 2
            y = (i + 0.5) * row_height - (top + bottom) / 2
            draw.text((round(x), round(y)), text, font=font, fill=0)

    if cut_guides:
        dash = max(2, round(dpi * 0.04))
        for i in range(1, len(texts)):
            y = round(i * row_height)
            if 0 < y < height - 1:
                for x in range(0, width, dash * 2):
                    draw.line((x, y, min(x + dash - 1, width - 1), y), fill=0)
    return image
