import 'dart:convert';
import 'dart:io';

import 'catalog.dart';

final _id = RegExp(r'^[a-zA-Z0-9-]{1,128}$');
final _accountTag = RegExp(r'^[0-9a-f]{64}$');

/// Local metadata for a thread previously started by this BaoCode build.
/// Raw prompts, account names, sign-in tokens and tool output live in the
/// official native runtime, not this index.
final class CodexOwnedThread {
  const CodexOwnedThread({
    required this.id,
    required this.project,
    required this.accountTag,
    required this.model,
    required this.updatedAt,
  });

  final String id;
  final String project;
  final String accountTag;
  final CodexCatalogModel model;
  final DateTime updatedAt;

  static CodexOwnedThread? decode(Object? object) {
    if (object
        case {
          'id': final String id,
          'project': final String project,
          'accountTag': final String accountTag,
          'model': {
            'id': final String modelId,
            'slug': final String slug,
            'label': final String label,
          },
          'updatedAt': final String updatedAt,
        }
        when _id.hasMatch(id) &&
            _accountTag.hasMatch(accountTag) &&
            project.isNotEmpty &&
            project.length <= 2048 &&
            modelId.isNotEmpty &&
            slug.isNotEmpty &&
            label.isNotEmpty) {
      if (DateTime.tryParse(updatedAt) case final timestamp?) {
        return CodexOwnedThread(
          id: id,
          project: project,
          accountTag: accountTag,
          model: (id: modelId, slug: slug, label: label),
          updatedAt: timestamp,
        );
      }
    }
    return null;
  }

  Map<String, Object> toJson() => {
    'id': id,
    'project': project,
    'accountTag': accountTag,
    'model': {'id': model.id, 'slug': model.slug, 'label': model.label},
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

/// Owned thread IDs only, separated by origin project. It does not list
/// App Server threads and can be read without launching any remote process.
final class CodexOwnedThreads {
  CodexOwnedThreads(this._root);
  final Directory _root;
  static const _maxBytes = 4096;
  static const _maxRecordsPerRead = 4096;
  Future<void> _writes = Future.value();

  File _file(String id) =>
      File('${_root.path}${Platform.pathSeparator}thread-$id.json');

  Future<CodexOwnedThread?> locate(String id, String project) async {
    if (!_id.hasMatch(id)) return null;
    final record = await _read(_file(id));
    return record?.project == project && record?.id == id ? record : null;
  }

  Future<List<CodexOwnedThread>> list() async {
    if (!await _root.exists()) return [];
    final kept = <CodexOwnedThread>[];
    await for (final entity
        in _root
            .list(followLinks: false)
            .where((entity) => entity is File)
            .take(_maxRecordsPerRead)) {
      if (await _read(File(entity.path)) case final record?
          when _file(record.id).path == entity.path) {
        kept.add(record);
      }
    }
    kept.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return kept;
  }

  Future<void> keep(CodexOwnedThread record) {
    final task = _writes.then((_) => _keep(record));
    _writes = task.catchError((Object _) {});
    return task;
  }

  Future<void> forget(CodexOwnedThread reference) {
    final task = _writes.then((_) async {
      final entry = await locate(reference.id, reference.project);
      if (entry != null && entry.accountTag == reference.accountTag) {
        await _file(reference.id).delete();
      }
    });
    _writes = task.catchError((Object _) {});
    return task;
  }

  Future<void> _keep(CodexOwnedThread record) async {
    final json = record.toJson();
    final data = utf8.encode(jsonEncode(json));
    if (CodexOwnedThread.decode(json) == null || data.length > _maxBytes) {
      throw const FormatException('Invalid native Codex thread metadata.');
    }
    await _root.create(recursive: true);
    final dest = _file(record.id);
    final type = await FileSystemEntity.type(dest.path, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      final before = await _read(dest);
      if (before == null ||
          before.id != record.id ||
          before.project != record.project ||
          before.accountTag != record.accountTag) {
        throw const FormatException('Cannot reassign a native Codex thread.');
      }
    }
    final temporary = await _root.createTemp('pending-');
    try {
      final tempFile = File(
        '${temporary.path}${Platform.pathSeparator}metadata',
      );
      await tempFile.writeAsBytes(data, flush: true);
      await tempFile.rename(dest.path);
    } finally {
      await temporary.delete(recursive: true);
    }
  }

  Future<CodexOwnedThread?> _read(File file) async {
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      if (await file.length() > _maxBytes) return null;
      return CodexOwnedThread.decode(jsonDecode(await file.readAsString()));
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
