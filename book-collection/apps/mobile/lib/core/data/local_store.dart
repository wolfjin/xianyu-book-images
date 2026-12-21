import 'dart:convert';
import 'dart:io';
import '../domain/models.dart';

abstract class KeyValueStore {
  Future<Map<String, dynamic>> readAll();
  Future<void> writeAll(Map<String, dynamic> data);
}

class MemoryKeyValueStore implements KeyValueStore {
  Map<String, dynamic> _data = {};

  @override
  Future<Map<String, dynamic>> readAll() async => jsonDecode(jsonEncode(_data)) as Map<String, dynamic>;

  @override
  Future<void> writeAll(Map<String, dynamic> data) async {
    _data = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
  }
}

class JsonFileKeyValueStore implements KeyValueStore {
  JsonFileKeyValueStore(this.file);
  final File file;

  @override
  Future<Map<String, dynamic>> readAll() async {
    if (!await file.exists()) return {};
    try {
      final text = await file.readAsString();
      if (text.trim().isEmpty) return {};
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> writeAll(Map<String, dynamic> data) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }
}

class LocalRepository {
  LocalRepository(this.store);
  final KeyValueStore store;

  Future<SettingsModel> loadSettings() async {
    final all = await store.readAll();
    final raw = all['settings'];
    if (raw is Map<String, dynamic>) return SettingsModel.fromJson(raw);
    return SettingsModel.defaults;
  }

  Future<void> saveSettings(SettingsModel settings) async {
    final all = await store.readAll();
    all['settings'] = settings.toJson();
    await store.writeAll(all);
  }

  Future<List<TaskRecord>> loadTasks() async {
    final all = await store.readAll();
    final raw = all['tasks'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => TaskRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return [];
  }

  Future<void> saveTasks(List<TaskRecord> tasks) async {
    final all = await store.readAll();
    all['tasks'] = tasks.map((t) => t.toJson()).toList();
    await store.writeAll(all);
  }
}
