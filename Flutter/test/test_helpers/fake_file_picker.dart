import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Records `saveFile` calls and returns [savedUri] without touching the disk.
class FakeFilePickerPlatform extends FilePickerPlatform {
  FakeFilePickerPlatform({this.savedUri});

  final Uri? savedUri;
  String? fileName;
  Uint8List? bytes;
  String? mimeType;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.fileName = fileName;
    this.bytes = bytes;
    this.mimeType = mimeType;
    return savedUri;
  }
}
