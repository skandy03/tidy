import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../api/meta_api.dart';
import '../models/models.dart';

class TagProvider extends ChangeNotifier {
  final ApiClient _api;
  late final MetaApi _metaApi;
  List<Tag> _tags = [];

  TagProvider(this._api) {
    _metaApi = MetaApi(_api);
  }

  List<Tag> get tags => _tags;

  Future<void> loadTags() async {
    _tags = await _metaApi.listTags();
    notifyListeners();
  }

  Future<bool> isTagNameExists(String name, {String? excludeId}) async {
    final results = await _metaApi.listTags();
    if (excludeId != null) {
      return results.any((t) => t.name == name && t.id != excludeId);
    }
    return results.any((t) => t.name == name);
  }

  Future<void> addTag({
    required String houseId,
    required String name,
  }) async {
    if (await isTagNameExists(name)) {
      return;
    }

    final maxOrder = _tags.isEmpty
        ? 0
        : _tags.map((t) => t.sortOrder).reduce((a, b) => a > b ? a : b);
    await _metaApi.createTag(name: name, sortOrder: maxOrder + 1);
    await loadTags();
  }

  Future<void> updateTag(Tag tag, String newName) async {
    if (await isTagNameExists(newName, excludeId: tag.id)) {
      return;
    }
    await _metaApi.updateTag(tag.id, name: newName, sortOrder: tag.sortOrder);
    await loadTags();
  }

  Future<void> deleteTag(Tag tag) async {
    await _metaApi.deleteTag(tag.id);
    await loadTags();
  }

  Future<void> reorderTags(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = _tags.removeAt(oldIndex);
    _tags.insert(newIndex, item);

    for (int i = 0; i < _tags.length; i++) {
      await _metaApi.updateTag(
        _tags[i].id,
        name: _tags[i].name,
        sortOrder: i,
      );
    }
    notifyListeners();
  }

  List<String> getTagNames() {
    return _tags.map((t) => t.name).toList();
  }
}
