import 'package:flutter/services.dart';

const _channel = MethodChannel('pl.grekot.homeautomation/links');

/// Kanał natywny (MainActivity.kt, AppDelegate.swift) - bez dodatkowej wtyczki.
Future<bool> openUrl(Uri uri) async {
  try {
    return await _channel.invokeMethod<bool>('open', {'url': uri.toString()}) ?? false;
  } on Object {
    return false;
  }
}
