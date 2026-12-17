import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Something shared into Safar from another app: a payment screenshot, a bill, or text.
typedef Shared = ({String? file, String? text, String? error});

const _channel = MethodChannel('safar/share');

/// The latest share, until a screen takes it.
final incoming = ValueNotifier<Shared?>(null);

Future<void> _take() async {
  try {
    final m = await _channel.invokeMapMethod<String, String>('take');
    if (m != null) incoming.value = (file: m['file'], text: m['text'], error: m['error']);
  } catch (e) {
    debugPrint('share: $e');
  }
}

/// Picks up a share that opened the app, and any that arrive while it is open.
Future<void> listenForShares() async {
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'shared') await _take();
  });
  await _take();
}
