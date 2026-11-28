// Native (Android/Windows) writer; the browser preview gets a stub.
export 'pdf_writer_stub.dart' if (dart.library.ffi) 'pdf_writer_native.dart';
