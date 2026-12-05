"""Store-Use date sticker controls and print preview."""
from __future__ import annotations

from functools import partial

from PySide6.QtCore import QDate, QSignalBlocker, Qt, QThreadPool, Signal, Slot
from PySide6.QtWidgets import (
    QCheckBox, QComboBox, QDateEdit, QFormLayout, QFrame, QHBoxLayout, QLabel,
    QLineEdit, QPushButton, QSlider, QSpinBox, QVBoxLayout, QWidget,
)

from printpal import printing, stickers
from printpal.config import Config
from printpal.qtui.widgets import pil_to_qpixmap
from printpal.qtui.workers import PrintTask, PrintWorker

_FALLBACK_PAGE = (4.0, 6.0)  # width, height in inches


class StoreUseView(QWidget):
    print_status = Signal(str)

    def __init__(self, config: Config, parent: QWidget | None = None, *,
                 printers: list[str] | None = None, print_pool: QThreadPool | None = None):
        super().__init__(parent)
        self.config = config
        self._print_pool = print_pool if print_pool is not None else QThreadPool.globalInstance()
        self._print_worker: PrintWorker | None = None
        self._page = _FALLBACK_PAGE
        self._split_ratio = 0.5

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        card = QFrame()
        card.setObjectName("Card")
        outer.addWidget(card)
        layout = QVBoxLayout(card)
        layout.setContentsMargins(20, 16, 20, 16)
        title = QLabel("Date stickers")
        title.setObjectName("H1")
        layout.addWidget(title)
        subtitle = QLabel("One label, cut into strips.")
        subtitle.setObjectName("Muted")
        layout.addWidget(subtitle)

        body = QHBoxLayout()
        body.setSpacing(24)
        layout.addLayout(body, 1)
        form = QFormLayout()
        body.addLayout(form, 1)

        self.prefix = QLineEdit(config.store_prefix)
        form.addRow("Text", self.prefix)

        today = QDate.currentDate()
        self.date_a = QDateEdit(today)
        self.date_a.setDisplayFormat("MM/dd")
        self.date_a.setCalendarPopup(True)
        today_button = QPushButton("Today")
        today_button.setObjectName("Ghost")
        today_button.clicked.connect(lambda: self.date_a.setDate(QDate.currentDate()))
        date_row = QHBoxLayout()
        date_row.addWidget(self.date_a)
        date_row.addWidget(today_button)
        form.addRow("Date", date_row)

        self.two_dates = QCheckBox("Two dates")
        form.addRow(self.two_dates)
        self.date_a_split = QSlider(Qt.Orientation.Horizontal)
        self.date_a_split.setRange(0, 0)
        self.split_label = QLabel()
        self.split_label.setObjectName("Muted")
        self.date_b = QDateEdit(today.addDays(1))
        self.date_b.setDisplayFormat("MM/dd")
        self.date_b.setCalendarPopup(True)
        self.date_options = QWidget()
        dates = QFormLayout(self.date_options)
        dates.setContentsMargins(0, 0, 0, 0)
        dates.addRow("Date 2", self.date_b)
        dates.addRow("Split", self.date_a_split)
        dates.addRow(self.split_label)
        form.addRow(self.date_options)
        self.date_options.hide()

        self.printer = QComboBox()
        self.printer.setSizeAdjustPolicy(QComboBox.AdjustToMinimumContentsLengthWithIcon)
        self.printer.setMinimumContentsLength(16)
        form.addRow("Printer", self.printer)

        self.count = QSpinBox()
        self.count.setRange(1, 60)
        form.addRow("Stickers", self.count)
        self.page_hint = QLabel()
        self.page_hint.setObjectName("Muted")
        form.addRow(self.page_hint)

        self.cut_guides = QCheckBox("Cut guides")
        self.cut_guides.setChecked(config.store_cut_guides)
        form.addRow(self.cut_guides)

        self.preview = QLabel()
        self.preview.setAlignment(Qt.AlignmentFlag.AlignCenter)
        body.addWidget(self.preview, 1)

        self.status = QLabel()
        self.status.setObjectName("Muted")
        self.status.setTextFormat(Qt.TextFormat.PlainText)
        self.status.setWordWrap(True)
        footer = QHBoxLayout()
        footer.addWidget(self.status, 1)
        footer.addWidget(QLabel("Copies"))
        self.copies = QSpinBox()
        self.copies.setRange(1, 20)
        footer.addWidget(self.copies)
        self.print_button = QPushButton("Print")
        self.print_button.setObjectName("Primary")
        footer.addWidget(self.print_button)
        layout.addLayout(footer)

        self.prefix.textChanged.connect(self._refresh_preview)
        self.prefix.editingFinished.connect(self._save_preferences)
        self.cut_guides.toggled.connect(self._save_preferences)
        self.cut_guides.toggled.connect(self._refresh_preview)
        self.date_a.dateChanged.connect(self._refresh_preview)
        self.date_b.dateChanged.connect(self._refresh_preview)
        self.two_dates.toggled.connect(self.date_options.setVisible)
        self.two_dates.toggled.connect(self._refresh_preview)
        self.date_a_split.valueChanged.connect(self._split_changed)
        self.printer.currentTextChanged.connect(self._printer_changed)
        self.count.valueChanged.connect(self._count_changed)
        self.print_button.clicked.connect(self._print)

        if printers is None:
            try:
                printers = printing.list_printers()
            except Exception as exc:
                self._show_status(f"Couldn't list printers: {exc}")
                printers = []
        self.set_printers(printers)

    def set_printers(self, printers: list[str]) -> None:
        previous = self.printer.currentText()
        preferred = (self.config.thermal_printer, self.config.printer)
        available = printers or [name for name in preferred if name][:1]
        selected = next((name for name in (previous, *preferred) if name in available), "")
        with QSignalBlocker(self.printer):
            self.printer.clear()
            self.printer.addItems(available)
            if selected:
                self.printer.setCurrentText(selected)
        if self.printer.currentText() != previous or self.date_a_split.maximum() == 0:
            self._printer_changed(self.printer.currentText())

    def _save_preferences(self) -> None:
        prefix = self.prefix.text()
        guides = self.cut_guides.isChecked()
        if (prefix, guides) == (self.config.store_prefix, self.config.store_cut_guides):
            return
        self.config.store_prefix = prefix
        self.config.store_cut_guides = guides
        try:
            self.config.save()
        except Exception as exc:
            self._show_status(f"Couldn't save sticker preferences: {exc}")

    def _printer_changed(self, name: str) -> None:
        self._page = _FALLBACK_PAGE
        try:
            if name:
                self._page = printing.page_size_inches(name) or _FALLBACK_PAGE
        except Exception as exc:
            self._show_status(f"Couldn't read printer page size: {exc}")
        width, height = self._page
        usable = stickers.usable_height(height)
        default_count = min(self.count.maximum(), stickers.sticker_count(usable))
        note = " (tab left blank)" if usable < height else ""
        self.page_hint.setText(f"{width:g} × {height:g} in page → {default_count} strips{note}")
        with QSignalBlocker(self.count):
            self.count.setValue(default_count)
        self._count_changed(default_count)
        self.print_button.setEnabled(bool(name) and self._print_worker is None)

    def _count_changed(self, count: int) -> None:
        with QSignalBlocker(self.date_a_split):
            self.date_a_split.setRange(0, count)
            self.date_a_split.setValue(round(count * self._split_ratio))
        self._refresh_preview()

    def _split_changed(self, count_a: int) -> None:
        self._split_ratio = count_a / self.count.value()
        self._refresh_preview()

    def _texts(self) -> list[str]:
        date_a = self.date_a.date().toPython()
        date_b = self.date_b.date().toPython() if self.two_dates.isChecked() else None
        return stickers.strip_texts(self.prefix.text(), date_a, self.count.value(),
                                    date_b, self.date_a_split.value())

    def _refresh_preview(self) -> None:
        a = self.date_a_split.value()
        b = self.count.value() - a
        date_a = stickers.format_date(self.date_a.date().toPython())
        date_b = stickers.format_date(self.date_b.date().toPython())
        self.split_label.setText(f"{a} × {date_a} · {b} × {date_b}")
        try:
            image = stickers.render_sheet(self._texts(), *self._page, dpi=60,
                                          content_h_in=stickers.usable_height(self._page[1]),
                                          cut_guides=self.cut_guides.isChecked())
            pixmap = pil_to_qpixmap(image)
            if pixmap.width() > 300 or pixmap.height() > 320:
                pixmap = pixmap.scaled(300, 320, Qt.AspectRatioMode.KeepAspectRatio,
                                       Qt.TransformationMode.SmoothTransformation)
            self.preview.setPixmap(pixmap)
        except Exception as exc:
            self.preview.clear()
            self._show_status(f"Couldn't preview stickers: {exc}")

    def _show_status(self, message: str) -> None:
        self.status.setText(message)
        self.print_status.emit(message)

    def _print(self) -> None:
        printer = self.printer.currentText()
        if not printer or self._print_worker is not None:
            return
        try:
            render = partial(stickers.render_sheet, self._texts(), *self._page, dpi=300,
                             content_h_in=stickers.usable_height(self._page[1]),
                             cut_guides=self.cut_guides.isChecked())
            task = PrintTask(render=render, printer=printer, copies=self.copies.value())
            worker = PrintWorker([task], partial(printing.print_label, fit_rotate=False))
            worker.signals.finished.connect(self._print_finished)
            self._print_worker = worker
            self.print_button.setEnabled(False)
            self._show_status(f"Printing date stickers to {printer}…")
            self._print_pool.start(worker)
        except Exception as exc:
            self._print_finished(0, [str(exc)])

    @Slot(int, list)
    def _print_finished(self, printed: int, errors: list[str]) -> None:
        worker, self._print_worker = self._print_worker, None
        self.print_button.setEnabled(bool(self.printer.currentText()))
        if printed and worker is not None:
            self._show_status(f"Date stickers sent to {worker.tasks[0].printer}.")
        else:
            self._show_status(f"Print failed: {errors[0]}")
