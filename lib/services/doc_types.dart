import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

enum DocKind { pdf, word, excel, powerpoint, other }

const supportedExtensions = ['pdf', 'docx', 'xlsx', 'pptx'];

DocKind docKindOf(String path) {
  switch (p.extension(path).toLowerCase()) {
    case '.pdf':
      return DocKind.pdf;
    case '.docx':
      return DocKind.word;
    case '.xlsx':
      return DocKind.excel;
    case '.pptx':
      return DocKind.powerpoint;
    default:
      return DocKind.other;
  }
}

extension DocKindUi on DocKind {
  String get label => switch (this) {
    DocKind.pdf => 'PDF',
    DocKind.word => 'Word',
    DocKind.excel => 'Excel',
    DocKind.powerpoint => 'PowerPoint',
    DocKind.other => 'File',
  };

  IconData get icon => switch (this) {
    DocKind.pdf => Icons.picture_as_pdf,
    DocKind.word => Icons.description,
    DocKind.excel => Icons.table_chart,
    DocKind.powerpoint => Icons.slideshow,
    DocKind.other => Icons.insert_drive_file,
  };

  Color get color => switch (this) {
    DocKind.pdf => const Color(0xFFD93025),
    DocKind.word => const Color(0xFF2B579A),
    DocKind.excel => const Color(0xFF217346),
    DocKind.powerpoint => const Color(0xFFD24726),
    DocKind.other => Colors.grey,
  };
}
