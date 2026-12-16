String? _memoryStore;

Future<String?> readLibraryJson() async => _memoryStore;

Future<void> writeLibraryJson(String jsonContent) async {
  _memoryStore = jsonContent;
}
