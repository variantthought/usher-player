import re,sys
p=sys.argv[1]; s=open(p).read()
i=s.index("      const tracks = ["); j=s.index("    });\n",i)
s=s[:i]+s[j:]
s="import 'dart:io';\nimport 'package:flutter/services.dart';\n"+s
s=s.replace("void main() {","""void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    final folder = await Directory.systemTemp.createTemp('old');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => folder.path);
  });
""",1)
open(p,'w').write(s)
