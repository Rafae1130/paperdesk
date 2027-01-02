import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _P = Pointer<Void>;
typedef _PP = Pointer<Pointer<Void>>;

/// ONNX Runtime by its C interface. Its functions stand in a table whose order never changes (onnxruntime_c_api.h, struct OrtApi).
class Onnx {
  Onnx(DynamicLibrary from) {
    final base = from.lookupFunction<Pointer<_Base> Function(), Pointer<_Base> Function()>('OrtGetApiBase')();
    _all = base.ref.api.asFunction<Pointer<_P> Function(int)>()(14);
    if (_all == nullptr) throw StateError('onnxruntime is too old');
    final name = 'paperdesk'.toNativeUtf8();
    _env = _made(
      (to) =>
          _at<_P Function(Int32, Pointer<Utf8>, _PP)>(3)
              .asFunction<_P Function(int, Pointer<Utf8>, _PP)>()(3, name, to),
    );
    calloc.free(name);
    _memory = _made((to) => _at<_P Function(Int32, Int32, _PP)>(69).asFunction<_P Function(int, int, _PP)>()(1, 0, to));
  }

  late final Pointer<_P> _all;
  late final _P _env, _memory;

  Pointer<NativeFunction<T>> _at<T extends Function>(int n) => (_all + n).value.cast();
  late final _message = _at<Pointer<Utf8> Function(_P)>(2).asFunction<Pointer<Utf8> Function(_P)>();
  late final _free = {
    for (final n in const [93, 95, 96, 99, 100]) n: _at<Void Function(_P)>(n).asFunction<void Function(_P)>(),
  };

  void _check(_P status) {
    if (status == nullptr) return;
    final why = _message(status).toDartString();
    _free[93]!(status);
    throw StateError(why);
  }

  _P _made(_P Function(_PP to) make) {
    final to = calloc<_P>();
    try {
      _check(make(to));
      return to.value;
    } finally {
      calloc.free(to);
    }
  }

  late final _tensor = _at<_P Function(_P, _P, Size, Pointer<Int64>, Size, Int32, _PP)>(49)
      .asFunction<_P Function(_P, _P, int, Pointer<Int64>, int, int, _PP)>();
  late final _data = _at<_P Function(_P, _PP)>(51).asFunction<_P Function(_P, _PP)>();
  late final _shape = _at<_P Function(_P, _PP)>(65).asFunction<_P Function(_P, _PP)>();
  late final _count = _at<_P Function(_P, Pointer<Size>)>(64).asFunction<_P Function(_P, Pointer<Size>)>();
  late final _run = _at<_P Function(_P, _P, _PP, _PP, Size, _PP, Size, _PP)>(9)
      .asFunction<_P Function(_P, _P, _PP, _PP, int, _PP, int, _PP)>();

  Value _value(int type, int bytes, void Function(_P) fill, List<int> shape) {
    final data = malloc<Uint8>(bytes == 0 ? 1 : bytes).cast<Void>(),
        dims = calloc<Int64>(shape.isEmpty ? 1 : shape.length);
    fill(data);
    for (final (i, n) in shape.indexed) {
      dims[i] = n;
    }
    try {
      return Value._(this, _made((to) => _tensor(_memory, data, bytes, dims, shape.length, type, to)), data);
    } finally {
      calloc.free(dims);
    }
  }

  Value floats(Float32List v, List<int> shape) =>
      _value(1, v.length * 4, (p) => p.cast<Float>().asTypedList(v.length).setAll(0, v), shape);
  Value ints(List<int> v, List<int> shape) =>
      _value(7, v.length * 8, (p) => p.cast<Int64>().asTypedList(v.length).setAll(0, v), shape);
  Value flag(bool v) => _value(9, 1, (p) => p.cast<Uint8>().value = v ? 1 : 0, const [1]);

  /// [threads]: for one run.
  Model model(Uint8List file, {int threads = 1}) {
    final options = _made((to) => _at<_P Function(_PP)>(10).asFunction<_P Function(_PP)>()(to));
    final bytes = malloc<Uint8>(file.length)..asTypedList(file.length).setAll(0, file);
    try {
      _check(_at<_P Function(_P, Int)>(24).asFunction<_P Function(_P, int)>()(options, threads));
      return Model._(
        this,
        _made(
          (to) => _at<_P Function(_P, _P, Size, _P, _PP)>(8).asFunction<_P Function(_P, _P, int, _P, _PP)>()(
            _env,
            bytes.cast(),
            file.length,
            options,
            to, //
          ),
        ),
      );
    } finally {
      malloc.free(bytes);
      _free[100]!(options);
    }
  }
}

final class _Base extends Struct {
  external Pointer<NativeFunction<Pointer<_P> Function(Uint32)>> api;
  external Pointer<NativeFunction<Pointer<Utf8> Function()>> version;
}

/// Numbers that go into a model or come out of it. To be freed.
class Value {
  Value._(this._of, this._it, [this._own]);
  final Onnx _of;
  final _P _it;
  final _P? _own;

  /// Only as long as it is not freed.
  Float32List get floats {
    final info = _of._made((to) => _of._shape(_it, to)), n = calloc<Size>();
    try {
      _of._check(_of._count(info, n));
      return _of._made((to) => _of._data(_it, to)).cast<Float>().asTypedList(n.value);
    } finally {
      calloc.free(n);
      _of._free[99]!(info);
    }
  }

  void free() {
    _of._free[96]!(_it);
    if (_own case final p?) malloc.free(p);
  }
}

class Model {
  Model._(this._of, this._it);
  final Onnx _of;
  final _P _it;
  final _names = <String, Pointer<Utf8>>{};

  Map<String, Value> run(Map<String, Value> given, List<String> wanted) => using((a) {
    final names = a<_P>(given.length),
        values = a<_P>(given.length),
        want = a<_P>(wanted.length),
        out = a<_P>(wanted.length);
    _P name(String n) => (_names[n] ??= n.toNativeUtf8()).cast();
    for (final (i, MapEntry(:key, :value)) in given.entries.indexed) {
      names[i] = name(key);
      values[i] = value._it;
    }
    for (final (i, n) in wanted.indexed) {
      want[i] = name(n);
      out[i] = nullptr;
    }
    _of._check(_of._run(_it, nullptr, names, values, given.length, want, wanted.length, out));
    return {for (final (i, n) in wanted.indexed) n: Value._(_of, out[i])};
  });

  void free() {
    _of._free[95]!(_it);
    _names.values.forEach(malloc.free);
    _names.clear();
  }
}
