import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import 'package:justus/all_imports.dart';

class MediaPickerService {
  static final _picker = ImagePicker();

  static Future<XFile?> pickFileWith(FileType type,
      {List<String>? allowedExtensions}) async {
    try {
      final file = await FilePicker.pickFile(
        type: type,
        allowedExtensions: allowedExtensions,
      );

      if (file == null || file.path == null) return null;

      return XFile(file.path!,
          mimeType: MediaService.inferMimeFromPath(file.name));
    } catch (e) {
      return null;
    }
  }

  static Future<XFile?> showPickerSheet(
    BuildContext context, {
    bool imagesOnly = false,
    double? maxWidth,
    double? maxHeight,
  }) async {
    XFile? pickedFile;

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => VPSheet(
        children: [
          ListTile(
            leading:
                Icon(Icons.camera_alt, color: context.palette.accentPurple),
            title: Text(
              context.loc.drive_takePhoto,
              style: AppTypography.bodyLarge
                  .copyWith(color: context.palette.contentPrimary),
            ),
            onTap: () async {
              pickedFile = await _picker.pickImage(
                source: ImageSource.camera,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              );
              if (context.mounted) Navigator.pop(context);
            },
          ),
          ListTile(
            leading:
                Icon(Icons.photo_library, color: context.palette.accentAqua),
            title: Text(
              context.loc.drive_fromGallery,
              style: AppTypography.bodyLarge
                  .copyWith(color: context.palette.contentPrimary),
            ),
            onTap: () async {
              pickedFile = await _picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              );
              if (context.mounted) Navigator.pop(context);
            },
          ),
          if (!imagesOnly) ...[
            ListTile(
              leading:
                  Icon(Icons.video_library, color: context.palette.accentPink),
              title: Text(
                context.loc.drive_fromVideo,
                style: AppTypography.bodyLarge
                    .copyWith(color: context.palette.contentPrimary),
              ),
              onTap: () async {
                final video = await _picker.pickVideo(
                  source: ImageSource.gallery,
                );
                if (video != null) {
                  pickedFile = XFile(video.path,
                      mimeType: MediaService.inferMimeFromPath(video.name));
                }
                if (context.mounted) Navigator.pop(context);
              },
            ),
            ListTile(
              leading: Icon(Icons.library_music,
                  color: context.palette.accentPurple),
              title: Text(
                context.loc.drive_fromAudio,
                style: AppTypography.bodyLarge
                    .copyWith(color: context.palette.contentPrimary),
              ),
              onTap: () async {
                pickedFile = await pickFileWith(FileType.audio);
                if (context.mounted) Navigator.pop(context);
              },
            ),
            ListTile(
              leading:
                  Icon(Icons.description, color: context.palette.accentAqua),
              title: Text(
                context.loc.drive_fromDocuments,
                style: AppTypography.bodyLarge
                    .copyWith(color: context.palette.contentPrimary),
              ),
              onTap: () async {
                pickedFile = await pickFileWith(
                  FileType.custom,
                  allowedExtensions: ['pdf'],
                );
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ],
        ],
      ),
    );

    return pickedFile;
  }
}
