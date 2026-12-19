import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows MEMORYSTATUSEX 结构（GlobalMemoryStatusEx 使用）。
///
/// 字段顺序与字节对齐必须与实际 API 一致：两个 DWORD(4B) 后是 6 个 DWORDLONG(8B)。
final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int dwLength;

  @Uint32()
  external int dwMemoryLoad;

  @Uint64()
  external int ullTotalPhys;

  @Uint64()
  external int ullAvailPhys;

  @Uint64()
  external int ullTotalPageFile;

  @Uint64()
  external int ullAvailPageFile;

  @Uint64()
  external int ullTotalVirtual;

  @Uint64()
  external int ullAvailVirtual;

  @Uint64()
  external int ullAvailExtendedVirtual;
}

/// 读取本机物理内存容量（字节），供 imageCache 上限按机器配置动态计算。
abstract final class MemoryInfo {
  /// 物理内存总字节数；非 Windows 或读取失败返回 0，调用方用兜底值。
  static int totalPhysicalBytes() {
    if (!Platform.isWindows) return 0;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final globalMemoryStatusEx = kernel32.lookupFunction<
          Bool Function(Pointer<_MemoryStatusEx>),
          bool Function(Pointer<_MemoryStatusEx>)>('GlobalMemoryStatusEx');
      final status = calloc<_MemoryStatusEx>();
      try {
        status.ref.dwLength = sizeOf<_MemoryStatusEx>();
        if (!globalMemoryStatusEx(status)) return 0;
        return status.ref.ullTotalPhys;
      } finally {
        calloc.free(status);
      }
    } catch (_) {
      return 0;
    }
  }
}
