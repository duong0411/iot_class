/// Khai báo FFI cho native/face_engine/face_engine.h. Bố cục struct phải khớp file .h.
library;

import 'dart:ffi';
import 'package:ffi/ffi.dart';

const int faceEmbeddingSize = 256;

final class FeImage extends Struct {
  external Pointer<Uint8> plane0;
  external Pointer<Uint8> plane1;
  external Pointer<Uint8> plane2;
  @Int32()
  external int width;
  @Int32()
  external int height;
  @Int32()
  external int stride0;
  @Int32()
  external int strideUv;
  @Int32()
  external int pixelStrideUv;
  @Int32()
  external int format;
  @Int32()
  external int rotation;
}

final class FeResult extends Struct {
  @Int32()
  external int faceCount;
  @Int32()
  external int hasEmbedding;
  @Float()
  external double score;
  @Float()
  external double x;
  @Float()
  external double y;
  @Float()
  external double w;
  @Float()
  external double h;
  @Float()
  external double yaw;
  @Float()
  external double roll;
  @Float()
  external double brightness;
  @Float()
  external double sharpness;
  @Array(faceEmbeddingSize)
  external Array<Float> embedding;
}

@Native<Pointer<Void> Function(Pointer<Utf8>, Pointer<Uint8>, Pointer<Utf8>, Pointer<Uint8>, Int32)>(symbol: 'fe_create')
external Pointer<Void> feCreate(
    Pointer<Utf8> detParam, Pointer<Uint8> detBin, Pointer<Utf8> recParam, Pointer<Uint8> recBin, int threads);

@Native<Void Function(Pointer<Void>)>(symbol: 'fe_destroy')
external void feDestroy(Pointer<Void> engine);

@Native<Int32 Function(Pointer<Void>, Pointer<FeImage>, Int32, Pointer<FeResult>)>(symbol: 'fe_process')
external int feProcess(Pointer<Void> engine, Pointer<FeImage> image, int wantEmbedding, Pointer<FeResult> out);

@Native<Int32 Function(Pointer<Void>, Int32, Pointer<Uint8>, Pointer<Int32>, Pointer<Int32>)>(symbol: 'fe_snapshot')
external int feSnapshot(Pointer<Void> engine, int maxSide, Pointer<Uint8> rgb, Pointer<Int32> width, Pointer<Int32> height);
