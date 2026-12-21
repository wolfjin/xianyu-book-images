import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../domain/models.dart';

abstract class PhotoPicker {
  Future<List<PhotoItem>> pickPhotos();
}

class DevicePhotoPicker implements PhotoPicker {
  DevicePhotoPicker({ImagePicker? picker}) : _picker = picker ?? ImagePicker();
  final ImagePicker _picker;

  @override
  Future<List<PhotoItem>> pickPhotos() async {
    final files = await _picker.pickMultiImage();
    // Android 系统相册/选择器返回顺序与用户选择顺序相反，这里反转回用户选择的顺序
    final ordered = Platform.isAndroid ? files.reversed.toList() : files;
    final result = <PhotoItem>[];
    const uuid = Uuid();
    for (final file in ordered) {
      result.add(PhotoItem(
        id: uuid.v4(),
        name: file.name,
        path: file.path,
      ));
    }
    return result;
  }
}
