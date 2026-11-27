import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Shows [columns] pages side by side. The first page is shown alone (like a book cover),
/// then every row has [columns] pages. Scrolls vertically.
@immutable
class GridPagesLayout extends PdfPageLayoutStrategy {
  const GridPagesLayout({required this.columns, this.margin = 8.0, this.fit = false});

  final int columns;
  final double margin;

  /// true = each row fits fully in the view (used for one-page-at-a-time mode).
  final bool fit;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final pages = context.pages;
    final viewport = context.viewport;
    final paged = context.paged;
    if (pages.isEmpty) return PdfPageLayout(pageLayouts: const [], documentSize: Size.zero, margin: margin);

    // Rows: [1], [2..n+1], ...
    final rows = <PdfPageRange>[const PdfPageRange.single(1)];
    for (var i = 1; i < pages.length; i += columns) {
      rows.add(PdfPageRange(i + 1, min(i + columns, pages.length)));
    }

    final availWidth = viewport.width - margin * 2;
    final availHeight = viewport.height - margin * 2;
    final hasViewport = availWidth > 0 && availHeight > 0;

    // Without a viewport yet, use native sizes.
    final maxPageWidth = pages.fold(0.0, (w, p) => max(w, p.width));
    final docWidth = hasViewport ? viewport.width : maxPageWidth * columns + margin * (columns + 1);
    final cellWidth = (docWidth - margin * (columns + 1)) / columns;

    final scales = List<double>.filled(pages.length, 1.0);
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      var s = cellWidth / page.width;
      if (fit && hasViewport) s = min(s, availHeight / page.height);
      scales[i] = s;
    }

    final slotLength = paged && viewport.width > 0 ? viewport.height * docWidth / viewport.width : 0.0;
    final layouts = List<Rect>.filled(pages.length, Rect.zero);
    var y = paged ? 0.0 : margin;
    for (final row in rows) {
      final count = row.lastPageNumber - row.firstPageNumber + 1;
      var rowHeight = 0.0;
      var rowWidth = 0.0;
      for (final n in row.pageNumbers) {
        rowHeight = max(rowHeight, pages[n - 1].height * scales[n - 1]);
        rowWidth += pages[n - 1].width * scales[n - 1];
      }
      rowWidth += margin * (count - 1);
      final slot = paged ? max(rowHeight + margin * 2, slotLength) : rowHeight;
      final top = paged ? y + (slot - rowHeight) / 2 : y;
      var x = (docWidth - rowWidth) / 2;
      for (final n in row.pageNumbers) {
        final w = pages[n - 1].width * scales[n - 1];
        final h = pages[n - 1].height * scales[n - 1];
        layouts[n - 1] = Rect.fromLTWH(x, top + (rowHeight - h) / 2, w, h);
        x += w + margin;
      }
      y += paged ? slot : rowHeight + margin;
    }

    return PdfPageLayout(
      pageLayouts: layouts,
      documentSize: Size(docWidth, y),
      margin: margin,
      fitMode: fit ? PdfFitMode.fit : PdfFitMode.fill,
      primaryAxis: Axis.vertical,
      spreads: rows,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GridPagesLayout && other.columns == columns && other.margin == margin && other.fit == fit;

  @override
  int get hashCode => Object.hash(columns, margin, fit);
}
