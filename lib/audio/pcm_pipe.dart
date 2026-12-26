import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Именованный канал: libmpv пишет в него звук как в обычный файл, а программа
/// читает из памяти. На диск ничего не попадает. Чтение никогда не ждёт.
abstract class PcmPipe {
  PcmPipe._(this.path);

  /// Путь, который можно открыть на запись.
  final String path;

  /// Дескриптор на стороне чтения (Linux и Android), иначе -1.
  int get fd => -1;

  static int _next = 0;

  /// [dir] — папка для канала (нужна только на Linux и Android).
  static PcmPipe create(String dir) {
    final name = 'wave-radio-$pid-${_next++}';
    return Platform.isWindows ? _WindowsPipe(name) : _UnixPipe('$dir/$name.pcm');
  }

  final Pointer<Uint8> _buf = malloc<Uint8>(_chunk);
  static const _chunk = 64 * 1024;
  bool _closed = false;

  /// Всё, что уже накопилось, но не больше [_chunk] байт; пусто — данных нет.
  Uint8List read() {
    if (_closed) return Uint8List(0);
    final n = _read();
    return n <= 0 ? Uint8List(0) : Uint8List.fromList(_buf.asTypedList(n));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _close();
    malloc.free(_buf);
  }

  int _read();
  void _close();
}

class _UnixPipe extends PcmPipe {
  _UnixPipe(super.path) : super._() {
    final p = path.toNativeUtf8();
    try {
      if (_mkfifo(p, 0x180) != 0) throw FileSystemException('mkfifo', path); // 0600
      _fd = _open(p, 0x800); // O_RDONLY | O_NONBLOCK
      if (_fd < 0) throw FileSystemException('open', path);
    } catch (_) {
      malloc.free(_buf);
      _unlink(p);
      rethrow;
    } finally {
      malloc.free(p);
    }
  }

  static final _c = DynamicLibrary.process();
  static final _mkfifo = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, int)>('mkfifo');
  static final _open = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32),
      int Function(Pointer<Utf8>, int)>('open');
  static final _readFd = _c.lookupFunction<IntPtr Function(Int32, Pointer<Uint8>, Size),
      int Function(int, Pointer<Uint8>, int)>('read');
  static final _closeFd =
      _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _unlink = _c.lookupFunction<Int32 Function(Pointer<Utf8>),
      int Function(Pointer<Utf8>)>('unlink');

  late final int _fd;

  @override
  int get fd => _fd;

  @override
  int _read() => _readFd(_fd, _buf, PcmPipe._chunk);

  @override
  void _close() {
    _closeFd(_fd);
    final p = path.toNativeUtf8();
    _unlink(p);
    malloc.free(p);
  }
}

class _WindowsPipe extends PcmPipe {
  _WindowsPipe(String name) : super._('\\\\.\\pipe\\$name') {
    final p = path.toNativeUtf16();
    // только чтение, единственный экземпляр, без доступа по сети
    _h = _create(p, 0x00000001 | 0x00080000, 0x00000008, 1, 0, PcmPipe._chunk, 0, nullptr);
    malloc.free(p);
    if (_h == -1) {
      malloc.free(_buf);
      malloc.free(_n);
      throw FileSystemException('CreateNamedPipe', path);
    }
  }

  static final _k = DynamicLibrary.open('kernel32.dll');
  static final _create = _k.lookupFunction<
      IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Pointer<Void>),
      int Function(Pointer<Utf16>, int, int, int, int, int, int, Pointer<Void>)>('CreateNamedPipeW');
  static final _peek = _k.lookupFunction<
      Int32 Function(IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>),
      int Function(int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>,
          Pointer<Uint32>)>('PeekNamedPipe');
  static final _readFile = _k.lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('ReadFile');
  static final _closeHandle =
      _k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  late final int _h;
  final Pointer<Uint32> _n = malloc<Uint32>();

  @override
  int _read() {
    // ReadFile ждал бы данных, поэтому сначала узнаём, сколько их есть
    if (_peek(_h, nullptr, 0, nullptr, _n, nullptr) == 0 || _n.value == 0) return 0;
    final want = _n.value < PcmPipe._chunk ? _n.value : PcmPipe._chunk;
    return _readFile(_h, _buf, want, _n, nullptr) == 0 ? 0 : _n.value;
  }

  @override
  void _close() {
    _closeHandle(_h);
    malloc.free(_n);
  }
}
