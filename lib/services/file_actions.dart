import 'package:file_picker/file_picker.dart';

import '../app_controller.dart';
import 'doc_types.dart';

/// Shows the system "Open file" dialog and opens the chosen files.
Future<void> pickAndOpenFiles() async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: supportedExtensions);
    for (final f in files) {
      final path = f.path;
      if (path != null) await AppController.instance.open(path);
    }
  } catch (e) {
    AppController.instance.showMessage('Could not open the file picker.');
  }
}
