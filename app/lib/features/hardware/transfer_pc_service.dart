import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../../src/rust/db/models.dart';

enum TransferFormat { xyzSemicolon, xyzComma, slopeDist, dhDz }

enum TransferTrailingKey { none, tab, enter }

// Win32 SendInput structs for x64 Windows
const int _inputKeyboard = 1;
const int _keyeventfKeyup = 0x0002;
const int _keyeventfUnicode = 0x0004;
const int _vkTab = 0x09;
const int _vkReturn = 0x0D;

final class _KeybdInput extends Struct {
  @Uint16()
  external int wVk;
  @Uint16()
  external int wScan;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int time;
  @IntPtr()
  external int dwExtraInfo;
}

final class _InputUnion extends Union {
  external _KeybdInput ki;
  @Array(28)
  external Array<Uint8> padding;
}

final class _Input extends Struct {
  @Uint32()
  external int type;
  external _InputUnion union;
}

typedef _SendInputNative = Uint32 Function(
  Uint32 cInputs,
  Pointer<_Input> pInputs,
  Int32 cbSize,
);
typedef _SendInputDart = int Function(
  int cInputs,
  Pointer<_Input> pInputs,
  int cbSize,
);

class TransferPcService {
  static _SendInputDart? _sendInputFn;

  static _SendInputDart? _getSendInput() {
    if (!Platform.isWindows) return null;
    _sendInputFn ??= DynamicLibrary.open('user32.dll')
        .lookupFunction<_SendInputNative, _SendInputDart>('SendInput');
    return _sendInputFn;
  }

  static String formatPoint(MeasuredPointDto pt, TransferFormat format) {
    return switch (format) {
      TransferFormat.xyzSemicolon =>
        '${pt.x.toStringAsFixed(3)};${pt.y.toStringAsFixed(3)};${pt.z.toStringAsFixed(3)}',
      TransferFormat.xyzComma =>
        '${pt.x.toStringAsFixed(3)},${pt.y.toStringAsFixed(3)},${pt.z.toStringAsFixed(3)}',
      TransferFormat.slopeDist => pt.slopeDist.toStringAsFixed(4),
      TransferFormat.dhDz =>
        '${pt.slopeDist.toStringAsFixed(3)};${pt.z.toStringAsFixed(3)}',
    };
  }

  static Future<void> copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// Types [text] into the foreground Windows application using Win32 SendInput (Unicode).
  static void injectKeyboardText(
    String text, {
    TransferTrailingKey trailingKey = TransferTrailingKey.enter,
  }) {
    final sendInput = _getSendInput();
    if (sendInput == null) return;

    final units = text.codeUnits;
    final hasTrailing = trailingKey != TransferTrailingKey.none;
    final totalInputs = units.length * 2 + (hasTrailing ? 2 : 0);
    if (totalInputs == 0) return;

    final ptr = calloc<_Input>(totalInputs);
    try {
      var idx = 0;
      for (final u in units) {
        ptr[idx].type = _inputKeyboard;
        ptr[idx].union.ki.wVk = 0;
        ptr[idx].union.ki.wScan = u;
        ptr[idx].union.ki.dwFlags = _keyeventfUnicode;
        idx++;

        ptr[idx].type = _inputKeyboard;
        ptr[idx].union.ki.wVk = 0;
        ptr[idx].union.ki.wScan = u;
        ptr[idx].union.ki.dwFlags = _keyeventfUnicode | _keyeventfKeyup;
        idx++;
      }

      if (hasTrailing) {
        final vk = trailingKey == TransferTrailingKey.tab ? _vkTab : _vkReturn;
        ptr[idx].type = _inputKeyboard;
        ptr[idx].union.ki.wVk = vk;
        ptr[idx].union.ki.wScan = 0;
        ptr[idx].union.ki.dwFlags = 0;
        idx++;

        ptr[idx].type = _inputKeyboard;
        ptr[idx].union.ki.wVk = vk;
        ptr[idx].union.ki.wScan = 0;
        ptr[idx].union.ki.dwFlags = _keyeventfKeyup;
      }

      sendInput(totalInputs, ptr, sizeOf<_Input>());
    } finally {
      calloc.free(ptr);
    }
  }
}
