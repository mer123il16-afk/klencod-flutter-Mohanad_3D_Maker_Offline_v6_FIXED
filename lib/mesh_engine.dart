import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class MeshBuildRequest {
  final Uint8List imageBytes;
  final int quality;
  final double depth;
  final bool smooth;
  final bool solidBase;
  final bool invertHeight;

  const MeshBuildRequest({
    required this.imageBytes,
    required this.quality,
    required this.depth,
    required this.smooth,
    required this.solidBase,
    required this.invertHeight,
  });
}

class MeshPreviewData {
  final int cols;
  final int rows;
  final Float32List positions;
  final Int32List colors;
  final double aspect;
  final double depth;

  const MeshPreviewData({
    required this.cols,
    required this.rows,
    required this.positions,
    required this.colors,
    required this.aspect,
    required this.depth,
  });
}

class MeshBuildResult {
  final Uint8List glbBytes;
  final MeshPreviewData preview;
  final int vertexCount;
  final int triangleCount;

  const MeshBuildResult({
    required this.glbBytes,
    required this.preview,
    required this.vertexCount,
    required this.triangleCount,
  });
}

MeshBuildResult buildGlbInIsolate(MeshBuildRequest req) {
  final decoded = img.decodeImage(req.imageBytes);
  if (decoded == null) {
    throw Exception('تعذّر قراءة الصورة. جرّب صورة بصيغة JPG أو PNG.');
  }

  final int w = req.quality.clamp(16, 220);
  final int h = math.max(2, (w * decoded.height / decoded.width).round());
  final img.Image resized = img.copyResize(
    decoded,
    width: w,
    height: h,
    interpolation: img.Interpolation.average,
  );

  // Limit embedded texture to 1024px max dimension for fast export and compatibility.
  final img.Image texImg = (decoded.width > 1024 || decoded.height > 1024)
      ? img.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? 1024 : null,
          height: decoded.height > decoded.width ? 1024 : null,
          interpolation: img.Interpolation.linear,
        )
      : decoded;
  final Uint8List pngBytes = Uint8List.fromList(img.encodePng(texImg));

  final double aspect = decoded.width / decoded.height;
  final double spanX = aspect >= 1.0 ? 1.0 : aspect;
  final double spanY = aspect >= 1.0 ? 1.0 / aspect : 1.0;

  // 1. Compute heightmap
  Float64List heights = Float64List(w * h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final p = resized.getPixel(x, y);
      double lum = (0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b) / 255.0;
      if (req.invertHeight) lum = 1.0 - lum;
      heights[y * w + x] = (lum - 0.5) * req.depth;
    }
  }

  // 2. Optional 3x3 smoothing (2 passes for clean organic relief)
  if (req.smooth) {
    for (int pass = 0; pass < 2; pass++) {
      final Float64List next = Float64List(w * h);
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          double sum = 0.0;
          double weightSum = 0.0;
          for (int dy = -1; dy <= 1; dy++) {
            final int ny = y + dy;
            if (ny < 0 || ny >= h) continue;
            for (int dx = -1; dx <= 1; dx++) {
              final int nx = x + dx;
              if (nx < 0 || nx >= w) continue;
              final double wt = (dx == 0 && dy == 0) ? 4.0 : ((dx == 0 || dy == 0) ? 2.0 : 1.0);
              sum += heights[ny * w + nx] * wt;
              weightSum += wt;
            }
          }
          next[y * w + x] = sum / weightSum;
        }
      }
      heights = next;
    }
  }

  // 3. Build front relief vertices
  final List<double> positions = <double>[];
  final List<double> normals = <double>[];
  final List<double> uvs = <double>[];
  final List<int> indices = <int>[];

  double minX = double.infinity, maxX = double.negativeInfinity;
  double minY = double.infinity, maxY = double.negativeInfinity;
  double minZ = double.infinity, maxZ = double.negativeInfinity;

  void addVertex(double x, double y, double z, double nx, double ny, double nz, double u, double v) {
    positions.addAll([x, y, z]);
    normals.addAll([nx, ny, nz]);
    uvs.addAll([u, v]);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
    if (z < minZ) minZ = z;
    if (z > maxZ) maxZ = z;
  }

  for (int y = 0; y < h; y++) {
    final double py = (0.5 - y / (h - 1)) * spanY;
    final double v = y / (h - 1);
    for (int x = 0; x < w; x++) {
      final double px = (x / (w - 1) - 0.5) * spanX;
      final double u = x / (w - 1);
      final double pz = heights[y * w + x];

      final int xl = math.max(0, x - 1);
      final int xr = math.min(w - 1, x + 1);
      final int yu = math.max(0, y - 1);
      final int yd = math.min(h - 1, y + 1);

      final double stepX = spanX / (w - 1);
      final double stepY = spanY / (h - 1);
      final double dx = (heights[y * w + xr] - heights[y * w + xl]) / math.max(1e-5, (xr - xl) * stepX);
      final double dy = (heights[yd * w + x] - heights[yu * w + x]) / math.max(1e-5, (yd - yu) * stepY);

      double nx = -dx;
      double ny = dy;
      double nz = 1.0;
      final double len = math.sqrt(nx * nx + ny * ny + nz * nz);
      nx /= len;
      ny /= len;
      nz /= len;

      addVertex(px, py, pz, nx, ny, nz, u, v);
    }
  }

  for (int y = 0; y < h - 1; y++) {
    for (int x = 0; x < w - 1; x++) {
      final int a = y * w + x;
      final int b = a + 1;
      final int c = a + w;
      final int d = c + 1;
      indices.addAll([a, c, b, b, c, d]);
    }
  }

  // 4. Optional solid base & side walls (watertight 3D plaque)
  if (req.solidBase) {
    final double backZ = -req.depth * 0.65 - 0.03;
    final int backStart = positions.length ~/ 3;

    // 4 corners of back plate
    addVertex(-0.5 * spanX, 0.5 * spanY, backZ, 0, 0, -1, 0, 0);
    addVertex(0.5 * spanX, 0.5 * spanY, backZ, 0, 0, -1, 1, 0);
    addVertex(-0.5 * spanX, -0.5 * spanY, backZ, 0, 0, -1, 0, 1);
    addVertex(0.5 * spanX, -0.5 * spanY, backZ, 0, 0, -1, 1, 1);

    // Back face triangles (facing -Z)
    indices.addAll([
      backStart, backStart + 1, backStart + 2,
      backStart + 1, backStart + 3, backStart + 2,
    ]);

    // Helper to extrude a border edge to backZ
    void addWallStrip(List<int> frontIndices, double nx, double ny) {
      final int wallStart = positions.length ~/ 3;
      for (int i = 0; i < frontIndices.length; i++) {
        final int fi = frontIndices[i];
        final double fx = positions[fi * 3];
        final double fy = positions[fi * 3 + 1];
        final double fz = positions[fi * 3 + 2];
        final double fu = uvs[fi * 2];
        final double fv = uvs[fi * 2 + 1];
        addVertex(fx, fy, fz, nx, ny, 0, fu, fv);
        addVertex(fx, fy, backZ, nx, ny, 0, fu, fv);
      }
      for (int i = 0; i < frontIndices.length - 1; i++) {
        final int f0 = wallStart + i * 2;
        final int b0 = f0 + 1;
        final int f1 = f0 + 2;
        final int b1 = f0 + 3;
        indices.addAll([f0, b0, f1, f1, b0, b1]);
      }
    }

    // Top edge (left -> right)
    addWallStrip([for (int x = 0; x < w; x++) x], 0, 1);
    // Bottom edge (right -> left)
    addWallStrip([for (int x = w - 1; x >= 0; x--) (h - 1) * w + x], 0, -1);
    // Left edge (bottom -> top)
    addWallStrip([for (int y = h - 1; y >= 0; y--) y * w], -1, 0);
    // Right edge (top -> bottom)
    addWallStrip([for (int y = 0; y < h; y++) y * w + (w - 1)], 1, 0);
  }

  final int vertexCount = positions.length ~/ 3;
  final int triangleCount = indices.length ~/ 3;

  // 5. Build binary GLB
  final BytesBuilder bin = BytesBuilder();
  int align4() {
    while (bin.length % 4 != 0) {
      bin.addByte(0);
    }
    return bin.length;
  }

  final int posOffset = align4();
  for (final v in positions) {
    _f32(bin, v);
  }
  final int normOffset = align4();
  for (final v in normals) {
    _f32(bin, v);
  }
  final int uvOffset = align4();
  for (final v in uvs) {
    _f32(bin, v);
  }
  final int idxOffset = align4();
  for (final v in indices) {
    _u32(bin, v);
  }
  final int pngOffset = align4();
  bin.add(pngBytes);
  final Uint8List binary = bin.toBytes();

  final Map<String, dynamic> jsonMap = {
    'asset': {'version': '2.0', 'generator': 'Mohanad 3D Maker Offline v2'},
    'scene': 0,
    'scenes': [
      {'nodes': [0]}
    ],
    'nodes': [
      {'mesh': 0, 'name': 'Mohanad3DRelief'}
    ],
    'meshes': [
      {
        'primitives': [
          {
            'attributes': {'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3,
            'material': 0,
          }
        ]
      }
    ],
    'materials': [
      {
        'pbrMetallicRoughness': {
          'baseColorTexture': {'index': 0},
          'metallicFactor': 0.05,
          'roughnessFactor': 0.78,
        },
        'doubleSided': true,
      }
    ],
    'textures': [
      {'source': 0, 'sampler': 0}
    ],
    'samplers': [
      {'magFilter': 9729, 'minFilter': 9987, 'wrapS': 33071, 'wrapT': 33071}
    ],
    'images': [
      {'bufferView': 4, 'mimeType': 'image/png'}
    ],
    'accessors': [
      {
        'bufferView': 0,
        'componentType': 5126,
        'count': vertexCount,
        'type': 'VEC3',
        'min': [minX, minY, minZ],
        'max': [maxX, maxY, maxZ],
      },
      {'bufferView': 1, 'componentType': 5126, 'count': vertexCount, 'type': 'VEC3'},
      {'bufferView': 2, 'componentType': 5126, 'count': vertexCount, 'type': 'VEC2'},
      {'bufferView': 3, 'componentType': 5125, 'count': indices.length, 'type': 'SCALAR'},
    ],
    'bufferViews': [
      {'buffer': 0, 'byteOffset': posOffset, 'byteLength': vertexCount * 12, 'target': 34962},
      {'buffer': 0, 'byteOffset': normOffset, 'byteLength': vertexCount * 12, 'target': 34962},
      {'buffer': 0, 'byteOffset': uvOffset, 'byteLength': vertexCount * 8, 'target': 34962},
      {'buffer': 0, 'byteOffset': idxOffset, 'byteLength': indices.length * 4, 'target': 34963},
      {'buffer': 0, 'byteOffset': pngOffset, 'byteLength': pngBytes.length},
    ],
    'buffers': [
      {'byteLength': binary.length}
    ],
  };

  final Uint8List jsonBytes = Uint8List.fromList(utf8.encode(jsonEncode(jsonMap)));
  final Uint8List jsonPadded = _pad4(jsonBytes, 0x20);
  final Uint8List binPadded = _pad4(binary, 0x00);
  final int totalLength = 12 + 8 + jsonPadded.length + 8 + binPadded.length;

  final BytesBuilder out = BytesBuilder();
  _u32(out, 0x46546C67); // 'glTF'
  _u32(out, 2);
  _u32(out, totalLength);
  _u32(out, jsonPadded.length);
  _u32(out, 0x4E4F534A); // 'JSON'
  out.add(jsonPadded);
  _u32(out, binPadded.length);
  _u32(out, 0x004E4942); // 'BIN\0'
  out.add(binPadded);

  // 6. Build lightweight interactive preview grid (max 42 cols for silky 60fps Canvas rendering)
  final MeshPreviewData preview = _buildPreviewGrid(
    resized: resized,
    heights: heights,
    w: w,
    h: h,
    spanX: spanX,
    spanY: spanY,
    aspect: aspect,
    depth: req.depth,
  );

  return MeshBuildResult(
    glbBytes: out.toBytes(),
    preview: preview,
    vertexCount: vertexCount,
    triangleCount: triangleCount,
  );
}

MeshPreviewData _buildPreviewGrid({
  required img.Image resized,
  required Float64List heights,
  required int w,
  required int h,
  required double spanX,
  required double spanY,
  required double aspect,
  required double depth,
}) {
  final int cols = math.min(42, w);
  final int rows = math.max(2, math.min(42, (cols * h / w).round()));
  final Float32List pos = Float32List(cols * rows * 3);
  final Int32List colors = Int32List(cols * rows);

  for (int r = 0; r < rows; r++) {
    final int sy = ((r / (rows - 1)) * (h - 1)).round().clamp(0, h - 1);
    final double py = (0.5 - r / (rows - 1)) * spanY;
    for (int c = 0; c < cols; c++) {
      final int sx = ((c / (cols - 1)) * (w - 1)).round().clamp(0, w - 1);
      final double px = (c / (cols - 1) - 0.5) * spanX;
      final double pz = heights[sy * w + sx];

      final int idx = r * cols + c;
      pos[idx * 3] = px;
      pos[idx * 3 + 1] = py;
      pos[idx * 3 + 2] = pz;

      final p = resized.getPixel(sx, sy);
      final int red = p.r.toInt().clamp(0, 255);
      final int green = p.g.toInt().clamp(0, 255);
      final int blue = p.b.toInt().clamp(0, 255);
      colors[idx] = (0xFF << 24) | (red << 16) | (green << 8) | blue;
    }
  }

  return MeshPreviewData(
    cols: cols,
    rows: rows,
    positions: pos,
    colors: colors,
    aspect: aspect,
    depth: depth,
  );
}

Uint8List _pad4(Uint8List b, int padByte) {
  final int n = (4 - b.length % 4) % 4;
  if (n == 0) return b;
  return Uint8List.fromList([...b, ...List<int>.filled(n, padByte)]);
}

void _f32(BytesBuilder b, double v) {
  final ByteData d = ByteData(4)..setFloat32(0, v, Endian.little);
  b.add(d.buffer.asUint8List());
}

void _u32(BytesBuilder b, int v) {
  final ByteData d = ByteData(4)..setUint32(0, v, Endian.little);
  b.add(d.buffer.asUint8List());
}
