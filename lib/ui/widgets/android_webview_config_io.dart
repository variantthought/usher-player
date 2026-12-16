import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

void configureAndroidWebView(WebViewController controller) {
  final platformController = controller.platform;
  if (platformController is AndroidWebViewController) {
    platformController.setMediaPlaybackRequiresUserGesture(false);
  }
}
