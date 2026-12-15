import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'mesh_engine.dart';

enum PreviewRenderMode { textured, clay, wireframe }

class InteractiveMesh3D extends StatefulWidget {
  final MeshPreviewData preview;
  final PreviewRenderMode mode;
  final bool autoRotate;

  const InteractiveMesh3D({
    super.key,
    required this.preview,
    this.mode = PreviewRenderMode.textured,
    this.autoRotate = true,
  });

  @override
  State<InteractiveMesh3D> createState() => _InteractiveMesh3DState();
}

class _InteractiveMesh3DState extends State<InteractiveMesh3D>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinController;
  double _yaw = 0.45;
  double _pitch = -0.35;
  double _zoom = 1.05;
  double _baseZoom = 1.05;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..addListener(() {
        if (widget.autoRotate && mounted) {
          setState(() {
            _yaw += 0.012;
          });
        }
      });
    if (widget.autoRotate) {
      _spinController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant InteractiveMesh3D oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autoRotate && !_spinController.isAnimating) {
      _spinController.repeat();
    } else if (!widget.autoRotate && _spinController.isAnimating) {
      _spinController.stop();
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  void _resetCamera() {
    setState(() {
      _yaw = 0.45;
      _pitch = -0.35;
      _zoom = 1.05;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GestureDetector(
          onScaleStart: (details) {
            _baseZoom = _zoom;
          },
          onScaleUpdate: (details) {
            setState(() {
              _yaw += details.focalPointDelta.dx * 0.011;
              _pitch = (_pitch + details.focalPointDelta.dy * 0.011).clamp(-1.45, 1.45);
              if (details.scale != 1.0) {
                _zoom = (_baseZoom * details.scale).clamp(0.55, 2.4);
              }
            });
          },
          child: CustomPaint(
            painter: _Mesh3DPainter(
              preview: widget.preview,
              yaw: _yaw,
              pitch: _pitch,
              zoom: _zoom,
              mode: widget.mode,
            ),
            size: Size.infinite,
          ),
        ),
        Positioned(
          left: 10,
          bottom: 10,
          child: Row(
            children: [
              _MiniIconButton(
                icon: Icons.zoom_in,
                tooltip: 'تكبير',
                onTap: () => setState(() => _zoom = (_zoom + 0.18).clamp(0.55, 2.4)),
              ),
              const SizedBox(width: 6),
              _MiniIconButton(
                icon: Icons.zoom_out,
                tooltip: 'تصغير',
                onTap: () => setState(() => _zoom = (_zoom - 0.18).clamp(0.55, 2.4)),
              ),
              const SizedBox(width: 6),
              _MiniIconButton(
                icon: Icons.center_focus_strong,
                tooltip: 'إعادة ضبط الكاميرا',
                onTap: _resetCamera,
              ),
            ],
          ),
        ),
        Positioned(
          right: 10,
          bottom: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.55),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white12),
            ),
            child: const Text(
              'اسحب بإصبعك لتدوير المجسّم 360°',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _MiniIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withOpacity(0.55),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(icon, size: 17, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _QuadFace {
  final double depth;
  final double x0, y0, x1, y1, x2, y2, x3, y3;
  final Color color;

  _QuadFace(
    this.depth,
    this.x0,
    this.y0,
    this.x1,
    this.y1,
    this.x2,
    this.y2,
    this.x3,
    this.y3,
    this.color,
  );
}

class _Mesh3DPainter extends CustomPainter {
  final MeshPreviewData preview;
  final double yaw;
  final double pitch;
  final double zoom;
  final PreviewRenderMode mode;

  _Mesh3DPainter({
    required this.preview,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.mode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width * 0.5;
    final double cy = size.height * 0.5;
    final double scale = math.min(size.width, size.height) * 0.78 * zoom;

    final double cosY = math.cos(yaw);
    final double sinY = math.sin(yaw);
    final double cosX = math.cos(pitch);
    final double sinX = math.sin(pitch);

    // Draw subtle studio grid background
    _drawStudioGrid(canvas, size, cx, cy, scale, cosY, sinY, cosX, sinX);

    final int cols = preview.cols;
    final int rows = preview.rows;
    final Float32List pos = preview.positions;
    final int n = cols * rows;

    final Float64List tx = Float64List(n);
    final Float64List ty = Float64List(n);
    final Float64List tz = Float64List(n);
    final Float64List sx = Float64List(n);
    final Float64List sy = Float64List(n);

    const double camDist = 2.6;

    for (int i = 0; i < n; i++) {
      final double x = pos[i * 3];
      final double y = pos[i * 3 + 1];
      final double z = pos[i * 3 + 2];

      // Rotate around Y (yaw)
      final double rx = x * cosY + z * sinY;
      final double rz = -x * sinY + z * cosY;

      // Rotate around X (pitch)
      final double ry = y * cosX - rz * sinX;
      final double rz2 = y * sinX + rz * cosX;

      tx[i] = rx;
      ty[i] = ry;
      tz[i] = rz2;

      final double persp = camDist / math.max(0.4, camDist - rz2);
      sx[i] = cx + rx * scale * persp;
      sy[i] = cy - ry * scale * persp;
    }

    // Light direction (top-right-front)
    const double lx = 0.45;
    const double ly = 0.55;
    const double lz = 0.70;
    final double lLen = math.sqrt(lx * lx + ly * ly + lz * lz);
    final double lnx = lx / lLen;
    final double lny = ly / lLen;
    final double lnz = lz / lLen;

    final List<_QuadFace> faces = <_QuadFace>[];
    final Int32List colors = preview.colors;

    for (int r = 0; r < rows - 1; r++) {
      for (int c = 0; c < cols - 1; c++) {
        final int a = r * cols + c;
        final int b = a + 1;
        final int d = a + cols;
        final int e = d + 1;

        final double avgZ = (tz[a] + tz[b] + tz[d] + tz[e]) * 0.25;

        // Compute face normal in view space for shading
        final double ux = tx[b] - tx[a];
        final double uy = ty[b] - ty[a];
        final double uz = tz[b] - tz[a];

        final double vx = tx[d] - tx[a];
        final double vy = ty[d] - ty[a];
        final double vz = tz[d] - tz[a];

        // Cross product (v x u) for outward normal
        double nx = vy * uz - vz * uy;
        double ny = vz * ux - vx * uz;
        double nz = vx * uy - vy * ux;
        final double nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
        if (nLen > 1e-6) {
          nx /= nLen;
          ny /= nLen;
          nz /= nLen;
        } else {
          nx = 0;
          ny = 0;
          nz = 1;
        }

        // Flip normal if viewing from back so double-sided lighting looks clean
        if (nz < 0) {
          nx = -nx;
          ny = -ny;
          nz = -nz;
        }

        final double diff = math.max(0.0, nx * lnx + ny * lny + nz * lnz);
        final double shade = 0.32 + 0.68 * diff;

        Color faceColor;
        if (mode == PreviewRenderMode.clay) {
          final int g = (210 * shade).round().clamp(30, 255);
          faceColor = Color.fromARGB(255, g, (g * 0.96).round(), (g * 0.92).round());
        } else if (mode == PreviewRenderMode.wireframe) {
          faceColor = Color.fromARGB(
            220,
            (40 + 180 * shade).round().clamp(0, 255),
            (200 * shade).round().clamp(0, 255),
            255,
          );
        } else {
          final Color raw = Color(colors[a]);
          faceColor = Color.fromARGB(
            255,
            (raw.red * shade).round().clamp(0, 255),
            (raw.green * shade).round().clamp(0, 255),
            (raw.blue * shade).round().clamp(0, 255),
          );
        }

        faces.add(_QuadFace(
          avgZ,
          sx[a],
          sy[a],
          sx[b],
          sy[b],
          sx[e],
          sy[e],
          sx[d],
          sy[d],
          faceColor,
        ));
      }
    }

    // Painter's algorithm: draw farthest quads first
    faces.sort((a, b) => a.depth.compareTo(b.depth));

    final Paint fillPaint = Paint()..style = PaintingStyle.fill;
    final Paint strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = mode == PreviewRenderMode.wireframe ? 0.9 : 0.45;

    final Path path = Path();
    for (final f in faces) {
      path
        ..reset()
        ..moveTo(f.x0, f.y0)
        ..lineTo(f.x1, f.y1)
        ..lineTo(f.x2, f.y2)
        ..lineTo(f.x3, f.y3)
        ..close();

      if (mode == PreviewRenderMode.wireframe) {
        strokePaint.color = f.color;
        canvas.drawPath(path, strokePaint);
      } else {
        fillPaint.color = f.color;
        canvas.drawPath(path, fillPaint);
        // Subtle seam fill to avoid hairline gaps between quads
        strokePaint.color = f.color;
        canvas.drawPath(path, strokePaint);
      }
    }
  }

  void _drawStudioGrid(
    Canvas canvas,
    Size size,
    double cx,
    double cy,
    double scale,
    double cosY,
    double sinY,
    double cosX,
    double sinX,
  ) {
    final Paint gridPaint = Paint()
      ..color = const Color(0xFF00E5FF).withOpacity(0.10)
      ..strokeWidth = 1.0;

    Offset project(double x, double y, double z) {
      final double rx = x * cosY + z * sinY;
      final double rz = -x * sinY + z * cosY;
      final double ry = y * cosX - rz * sinX;
      final double rz2 = y * sinX + rz * cosX;
      final double persp = 2.6 / math.max(0.4, 2.6 - rz2);
      return Offset(cx + rx * scale * persp, cy - ry * scale * persp);
    }

    const int lines = 6;
    const double extent = 0.65;
    const double floorY = -0.58;
    for (int i = -lines; i <= lines; i++) {
      final double t = (i / lines) * extent;
      canvas.drawLine(project(t, floorY, -extent), project(t, floorY, extent), gridPaint);
      canvas.drawLine(project(-extent, floorY, t), project(extent, floorY, t), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _Mesh3DPainter oldDelegate) {
    return oldDelegate.preview != preview ||
        oldDelegate.yaw != yaw ||
        oldDelegate.pitch != pitch ||
        oldDelegate.zoom != zoom ||
        oldDelegate.mode != mode;
  }
}
