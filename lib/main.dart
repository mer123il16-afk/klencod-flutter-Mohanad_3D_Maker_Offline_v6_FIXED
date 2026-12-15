import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'mesh_engine.dart';
import 'preview_3d.dart';

void main() => runApp(const MakerApp());

class MakerApp extends StatelessWidget {
  const MakerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Mohanad 3D Maker',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF090D16),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF7A18),
          brightness: Brightness.dark,
          surface: const Color(0xFF121928),
        ),
        sliderTheme: SliderThemeData(
          activeTrackColor: const Color(0xFFFF7A18),
          inactiveTrackColor: Colors.white12,
          thumbColor: const Color(0xFFFF9A3C),
          overlayColor: const Color(0xFFFF7A18).withOpacity(0.2),
        ),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const MakerHome(),
    );
  }
}

class MakerHome extends StatefulWidget {
  const MakerHome({super.key});

  @override
  State<MakerHome> createState() => _MakerHomeState();
}

class _MakerHomeState extends State<MakerHome> with TickerProviderStateMixin {
  static const MethodChannel _downloadsChannel =
      MethodChannel('com.mohanad.threedmaker/downloads');

  File? _sourceFile;
  Uint8List? _sourceBytes;
  double _depth = 0.28;
  int _quality = 112;
  bool _smooth = true;
  bool _solidBase = true;
  bool _invertHeight = false;

  bool _busy = false;
  double _progress = 0.0;
  String _status = 'اختر صورة من المعرض أو الكاميرا لبدء التحويل إلى مجسّم 3D';
  String? _errorMsg;

  MeshBuildResult? _result;
  String? _sharePath;
  String? _downloadsLocation;
  String? _savedFileName;

  bool _show3DPreview = true;
  bool _autoRotate = true;
  PreviewRenderMode _renderMode = PreviewRenderMode.textured;

  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_busy) return;
    try {
      final XFile? picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 100,
      );
      if (picked == null) return;
      final File file = File(picked.path);
      final Uint8List bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _sourceFile = file;
        _sourceBytes = bytes;
        _result = null;
        _sharePath = null;
        _downloadsLocation = null;
        _savedFileName = null;
        _errorMsg = null;
        _show3DPreview = false;
        _status = 'الصورة جاهزة! اضبط الإعدادات ثم اضغط "إنشاء مجسّم 3D"';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'تعذّر فتح الصورة: $e';
      });
    }
  }

  Future<void> _generate() async {
    if (_sourceBytes == null || _busy) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
      _progress = 0.12;
      _status = 'جاري تحليل الصورة وحساب خريطة العمق...';
    });

    try {
      // Allow UI frame to render progress animation smoothly before heavy isolate work
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) return;
      setState(() {
        _progress = 0.38;
        _status = 'جاري بناء الشبكة ثلاثية الأبعاد وتغليف الخامة...';
      });

      final MeshBuildRequest req = MeshBuildRequest(
        imageBytes: _sourceBytes!,
        quality: _quality,
        depth: _depth,
        smooth: _smooth,
        solidBase: _solidBase,
        invertHeight: _invertHeight,
      );

      final MeshBuildResult built = await compute(buildGlbInIsolate, req);
      if (!mounted) return;

      setState(() {
        _progress = 0.82;
        _status = 'جاري حفظ ملف GLB في مجلد التنزيلات (Download)...';
      });

      final String fileName = 'Mohanad_3D_${DateTime.now().millisecondsSinceEpoch}.glb';

      // Save internal copy for sharing
      final Directory docsDir = await getApplicationDocumentsDirectory();
      final File shareFile = File('${docsDir.path}/$fileName');
      await shareFile.writeAsBytes(built.glbBytes, flush: true);

      // Save directly to Android public Downloads/Mohanad_3D_Maker/
      String? savedInDownloads;
      try {
        savedInDownloads = await _downloadsChannel.invokeMethod<String>(
          'saveToDownloads',
          <String, dynamic>{
            'fileName': fileName,
            'bytes': built.glbBytes,
          },
        );
      } catch (_) {
        savedInDownloads = null;
      }

      if (!mounted) return;
      setState(() {
        _result = built;
        _sharePath = shareFile.path;
        _downloadsLocation = savedInDownloads;
        _savedFileName = fileName;
        _show3DPreview = true;
        _progress = 1.0;
        _status = savedInDownloads != null
            ? 'تم إنشاء المجسّم وحفظه في التنزيلات بنجاح!'
            : 'تم إنشاء المجسّم بنجاح! استخدم زر المشاركة للحفظ.';
      });

      if (savedInDownloads != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15322B),
            behavior: SnackBarBehavior.floating,
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Color(0xFF2EE59D)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'تم الحفظ في: $savedInDownloads',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = 'حدث خطأ أثناء التحويل: $e';
        _status = 'فشلت العملية';
        _progress = 0.0;
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _saveCopyToDownloads() async {
    if (_result == null || _busy) return;
    final String fileName =
        _savedFileName ?? 'Mohanad_3D_${DateTime.now().millisecondsSinceEpoch}.glb';
    try {
      final String? savedPath = await _downloadsChannel.invokeMethod<String>(
        'saveToDownloads',
        <String, dynamic>{
          'fileName': fileName,
          'bytes': _result!.glbBytes,
        },
      );
      if (!mounted) return;
      setState(() {
        _downloadsLocation = savedPath;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15322B),
          behavior: SnackBarBehavior.floating,
          content: Text('تم الحفظ في التنزيلات: ${savedPath ?? fileName}'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF3D181E),
          content: Text('تعذّر الحفظ في التنزيلات: $e'),
        ),
      );
    }
  }

  Future<void> _shareModel() async {
    if (_sharePath == null) return;
    await Share.shareXFiles(
      [XFile(_sharePath!)],
      text: 'مجسّم ثلاثي الأبعاد من تطبيق Mohanad 3D Maker',
    );
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(),
                    const SizedBox(height: 14),
                    _buildViewportCard(),
                    if (_busy) ...[
                      const SizedBox(height: 14),
                      _buildLoadingCard(),
                    ],
                    if (_errorMsg != null) ...[
                      const SizedBox(height: 12),
                      _buildErrorBanner(),
                    ],
                    if (_result != null && !_busy) ...[
                      const SizedBox(height: 14),
                      _buildResultStatsCard(),
                    ],
                    const SizedBox(height: 14),
                    _buildImageSourceButtons(),
                    const SizedBox(height: 14),
                    _buildControlsCard(),
                    const SizedBox(height: 16),
                    _buildGenerateButton(),
                    if (_result != null && !_busy) ...[
                      const SizedBox(height: 12),
                      _buildExportActions(),
                    ],
                    const SizedBox(height: 16),
                    _buildStatusFooter(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: const LinearGradient(
              colors: [Color(0xFFFF7A18), Color(0xFFFFB347)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFFF7A18).withOpacity(0.35),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(Icons.view_in_ar_rounded, color: Colors.black, size: 26),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Mohanad 3D Maker',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                ),
              ),
              Text(
                'استوديو تحويل الصور إلى مجسّمات GLB ثلاثية الأبعاد',
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF00E5FF).withOpacity(0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.35)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.offline_bolt, size: 14, color: Color(0xFF00E5FF)),
              SizedBox(width: 4),
              Text(
                'أوفلاين',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildViewportCard() {
    final bool has3D = _result != null;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101624),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: has3D
              ? const Color(0xFF00E5FF).withOpacity(0.35)
              : Colors.white.withOpacity(0.10),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          if (has3D)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(
                children: [
                  _buildViewSwitchPill(
                    label: 'معاينة 3D',
                    icon: Icons.threed_rotation,
                    selected: _show3DPreview,
                    onTap: () => setState(() => _show3DPreview = true),
                  ),
                  const SizedBox(width: 6),
                  _buildViewSwitchPill(
                    label: 'الصورة',
                    icon: Icons.image_outlined,
                    selected: !_show3DPreview,
                    onTap: () => setState(() => _show3DPreview = false),
                  ),
                  const Spacer(),
                  if (_show3DPreview) ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: _autoRotate ? 'إيقاف الدوران التلقائي' : 'تفعيل الدوران التلقائي',
                      onPressed: () => setState(() => _autoRotate = !_autoRotate),
                      icon: Icon(
                        _autoRotate ? Icons.pause_circle_filled : Icons.play_circle_filled,
                        color: _autoRotate ? const Color(0xFF00E5FF) : Colors.white54,
                        size: 22,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          SizedBox(
            height: 290,
            width: double.infinity,
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(has3D ? 0 : 22),
                bottom: Radius.circular(has3D && _show3DPreview ? 0 : 22),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (has3D && _show3DPreview)
                    InteractiveMesh3D(
                      preview: _result!.preview,
                      mode: _renderMode,
                      autoRotate: _autoRotate,
                    )
                  else if (_sourceFile != null)
                    Container(
                      color: const Color(0xFF0B101B),
                      padding: const EdgeInsets.all(10),
                      child: Image.file(_sourceFile!, fit: BoxFit.contain),
                    )
                  else
                    _buildEmptyViewport(),
                  if (_busy)
                    Container(
                      color: const Color(0xFF090D16).withOpacity(0.76),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ScaleTransition(
                              scale: Tween<double>(begin: 0.92, end: 1.08)
                                  .animate(CurvedAnimation(
                                parent: _pulseController,
                                curve: Curves.easeInOut,
                              )),
                              child: Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFFFF7A18).withOpacity(0.18),
                                  border: Border.all(
                                    color: const Color(0xFFFF7A18).withOpacity(0.65),
                                    width: 2,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.view_in_ar_rounded,
                                  size: 40,
                                  color: Color(0xFFFF9A3C),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              '${(_progress * 100).round()}%',
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF00E5FF),
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'جاري المعالجة والبناء...',
                              style: TextStyle(color: Colors.white70, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (has3D && _show3DPreview)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.03),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(22)),
                border: Border(top: BorderSide(color: Colors.white.withOpacity(0.07))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildRenderModeChip('ملوّن', Icons.palette_outlined, PreviewRenderMode.textured),
                  _buildRenderModeChip('طين 3D', Icons.layers_outlined, PreviewRenderMode.clay),
                  _buildRenderModeChip('شبكة', Icons.grid_4x4, PreviewRenderMode.wireframe),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyViewport() {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          colors: [
            const Color(0xFFFF7A18).withOpacity(0.10),
            const Color(0xFF0E1422),
          ],
          radius: 0.9,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ScaleTransition(
              scale: Tween<double>(begin: 0.95, end: 1.05).animate(
                CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
              ),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFFF7A18).withOpacity(0.12),
                  border: Border.all(color: const Color(0xFFFF7A18).withOpacity(0.35)),
                ),
                child: const Icon(Icons.view_in_ar_rounded, size: 54, color: Color(0xFFFF8C32)),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'منطقة العرض ثلاثي الأبعاد',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 5),
            const Text(
              'اختر صورة لتحويلها ومعاينة المجسّم وتدويره 360°',
              style: TextStyle(fontSize: 12.5, color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewSwitchPill({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFF7A18) : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? Colors.black : Colors.white70),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRenderModeChip(String label, IconData icon, PreviewRenderMode mode) {
    final bool active = _renderMode == mode;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _renderMode = mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF00E5FF).withOpacity(0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? const Color(0xFF00E5FF) : Colors.white12,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? const Color(0xFF00E5FF) : Colors.white60),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? const Color(0xFF00E5FF) : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF131D2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Color(0xFF00E5FF),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _status,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${(_progress * 100).round()}%',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: _progress,
              minHeight: 7,
              backgroundColor: Colors.white10,
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFF7A18)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF33151B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFF5C77).withOpacity(0.6)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Color(0xFFFF5C77)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _errorMsg!,
              style: const TextStyle(fontSize: 13, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultStatsCard() {
    final res = _result!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF10221D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF2EE59D).withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_rounded, color: Color(0xFF2EE59D), size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'تم بناء المجسّم ثلاثي الأبعاد بنجاح',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: Color(0xFF2EE59D),
                  ),
                ),
              ),
              Text(
                _formatBytes(res.glbBytes.length),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _statChip('النقاط (Vertices)', '${res.vertexCount}'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statChip('المثلثات (Triangles)', '${res.triangleCount}'),
              ),
            ],
          ),
          if (_downloadsLocation != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.folder_open, size: 16, color: Color(0xFF2EE59D)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'تم الحفظ في التنزيلات: $_downloadsLocation',
                      style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statChip(String title, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 11, color: Colors.white54)),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildImageSourceButtons() {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF192234),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.white.withOpacity(0.12)),
              ),
            ),
            onPressed: _busy ? null : () => _pickImage(ImageSource.gallery),
            icon: const Icon(Icons.photo_library_rounded, color: Color(0xFFFF8C32)),
            label: const Text('اختيار من المعرض', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF192234),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.white.withOpacity(0.12)),
              ),
            ),
            onPressed: _busy ? null : () => _pickImage(ImageSource.camera),
            icon: const Icon(Icons.camera_alt_rounded, color: Color(0xFF00E5FF)),
            label: const Text('تصوير بالكاميرا', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  Widget _buildControlsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF121928),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'عمق البروز ثلاثي الأبعاد',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF7A18).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _depth.toStringAsFixed(2),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFF9A3C),
                  ),
                ),
              ),
            ],
          ),
          Slider(
            value: _depth,
            min: 0.05,
            max: 0.80,
            divisions: 75,
            onChanged: _busy ? null : (v) => setState(() => _depth = v),
          ),
          const SizedBox(height: 6),
          const Text(
            'دقة الشبكة (Mesh Quality)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 64, label: Text('سريعة (64)')),
                ButtonSegment(value: 112, label: Text('متوسطة (112)')),
                ButtonSegment(value: 160, label: Text('عالية (160)')),
              ],
              selected: {_quality},
              onSelectionChanged: _busy
                  ? null
                  : (s) => setState(() => _quality = s.first),
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('تنعيم السطح والحواف', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: const Text('يقلل التعرّجات الحادة ويعطي بروزاً أنعم', style: TextStyle(fontSize: 11.5, color: Colors.white54)),
            value: _smooth,
            activeColor: const Color(0xFFFF7A18),
            onChanged: _busy ? null : (v) => setState(() => _smooth = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('مجسّم صلب بقاعدة خلفية', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: const Text('يغلق الجوانب والخلفية ليصبح قطعة 3D متكاملة', style: TextStyle(fontSize: 11.5, color: Colors.white54)),
            value: _solidBase,
            activeColor: const Color(0xFFFF7A18),
            onChanged: _busy ? null : (v) => setState(() => _solidBase = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('عكس البروز (الغامق للأعلى)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            value: _invertHeight,
            activeColor: const Color(0xFF00E5FF),
            onChanged: _busy ? null : (v) => setState(() => _invertHeight = v),
          ),
        ],
      ),
    );
  }

  Widget _buildGenerateButton() {
    final bool enabled = _sourceBytes != null && !_busy;
    return SizedBox(
      height: 54,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFFF7A18),
          foregroundColor: Colors.black,
          disabledBackgroundColor: Colors.white12,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        onPressed: enabled ? _generate : null,
        icon: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.black),
              )
            : const Icon(Icons.auto_awesome_rounded),
        label: Text(
          _busy ? 'جاري البناء والحفظ (${(_progress * 100).round()}%)...' : 'تحويل إلى 3D وحفظ في التنزيلات',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _buildExportActions() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF2EE59D),
              side: const BorderSide(color: Color(0xFF2EE59D)),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _saveCopyToDownloads,
            icon: const Icon(Icons.download_done_rounded),
            label: const Text('حفظ بالتنزيلات', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF00E5FF),
              side: const BorderSide(color: Color(0xFF00E5FF)),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _shareModel,
            icon: const Icon(Icons.share_rounded),
            label: const Text('مشاركة GLB', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusFooter() {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.07)),
      ),
      child: Row(
        children: [
          Icon(
            _result != null ? Icons.check_circle_outline : Icons.info_outline,
            size: 18,
            color: _result != null ? const Color(0xFF2EE59D) : Colors.white54,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _status,
              style: const TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}