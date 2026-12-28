import 'dart:io';

import 'package:flutter/services.dart';

/// Pictures attached to notes of one account. They are private files on this
/// device, one folder per note, and are never sent to the server.
class NoteImages {
  NoteImages._(this._root, this._index);
  final Directory _root;
  final Map<String, List<File>> _index;

  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  /// Reads the folders once, so cards can show pictures without waiting.
  static Future<NoteImages> open(Directory root) async {
    final index = <String, List<File>>{};
    if (await root.exists()) {
      await for (final folder in root.list(followLinks: false)) {
        final note = _name(folder);
        if (folder is! Directory || !_id.hasMatch(note)) continue;
        final files = [
          await for (final file in folder.list(followLinks: false))
            if (file is File && !file.path.endsWith('.part')) file,
        ]..sort((a, b) => a.path.compareTo(b.path));
        if (files.isNotEmpty) index[note] = files;
      }
    }
    return NoteImages._(root, index);
  }

  static String _name(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

  /// Pictures of [note] in the order they were added.
  List<File> of(String note) => _index[note] ?? const [];

  /// Copies [sources] into the folder of [note]. All are added, or none.
  Future<void> add(String note, List<File> sources) async {
    if (!_id.hasMatch(note)) throw ArgumentError('Invalid note');
    if (sources.isEmpty) return;
    final folder = await Directory('${_root.path}/$note')
        .create(recursive: true);
    // Names keep the order, also when the clock was set back.
    final last = of(note).lastOrNull;
    var next = DateTime.now().microsecondsSinceEpoch;
    final before = last == null
        ? null
        : int.tryParse(_name(last).split('.').first);
    if (before != null && before >= next) next = before + 1;
    final added = <File>[];
    try {
      for (final source in sources) {
        final type = _name(source).split('.').last.toLowerCase();
        final path =
            '${folder.path}/${'${next++}'.padLeft(17, '0')}'
            '.${const {'jpg', 'png', 'webp', 'gif'}.contains(type) ? type : 'img'}';
        final part = await source.copy('$path.part');
        added.add(await part.rename(path));
      }
    } catch (_) {
      for (final file in added) {
        await _drop(file);
      }
      rethrow;
    }
    _index[note] = [...of(note), ...added];
  }

  Future<void> remove(String note, File file) async {
    final left = [
      for (final other in of(note))
        if (other.path != file.path) other,
    ];
    await _drop(file);
    left.isEmpty ? _index.remove(note) : _index[note] = left;
  }

  /// Deletes the pictures of every note that is not in [notes].
  Future<void> keepOnly(Set<String> notes) async {
    for (final note in _index.keys.toList()) {
      if (notes.contains(note)) continue;
      _index.remove(note);
      try {
        await Directory('${_root.path}/$note').delete(recursive: true);
      } on FileSystemException {
        // Tried again the next time the account opens.
      }
    }
  }

  static Future<void> _drop(File file) async {
    if (await file.exists()) await file.delete();
  }
}

const _channel = MethodChannel('dayora/private_storage');

/// Opens the Android photo picker. The app only receives the chosen pictures.
Future<List<File>> pickImages() async => [
  for (final path
      in await _channel.invokeListMethod<String>('pickImages') ?? const [])
    File(path),
];
