import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'app/main_shell.dart';
import 'core/data/app_controller.dart';
import 'core/data/local_store.dart';
import 'core/data/photo_picker.dart';
import 'core/imaging/image_processor.dart';
import 'core/ocr/isbn_recognizer.dart';
import 'core/ocr/orientation_detector.dart';
import 'core/ui/app_theme.dart';

class BookCollectionApp extends StatelessWidget {
  const BookCollectionApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppController>.value(
      value: controller,
      child: MaterialApp(
        title: '书集',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.system,
        home: const MainShell(),
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  final tmp = await getTemporaryDirectory();
  final localRepo = LocalRepository(
    JsonFileKeyValueStore(File('${dir.path}/book_collection_store.json')),
  );
  final controller = AppController(
    recognizer: MlKitIsbnRecognizer(),
    processor: DartImageProcessor(),
    localRepo: localRepo,
    photoPicker: DevicePhotoPicker(),
    orientationDetector: MlKitOrientationDetector(tempDir: tmp),
    processedDir: Directory('${dir.path}/book_collection_processed'),
  );
  await controller.initialize();
  runApp(BookCollectionApp(controller: controller));
}
