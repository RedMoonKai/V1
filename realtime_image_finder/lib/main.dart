import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:screen_capturer/screen_capturer.dart';

void main() {
  runApp(const RealtimeImageFinderApp());
}

class RealtimeImageFinderApp extends StatelessWidget {
  const RealtimeImageFinderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '실시간 이미지 찾기',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const ImageFinderHomePage(),
    );
  }
}

class ImageFinderHomePage extends StatefulWidget {
  const ImageFinderHomePage({super.key});

  @override
  State<ImageFinderHomePage> createState() =>
      _ImageFinderHomePageState();
}

class _ImageFinderHomePageState
    extends State<ImageFinderHomePage> {
  Uint8List? referenceImage;
  Uint8List? screenImage;

  bool isCapturing = false;
  bool isSearching = false;

  Timer? searchTimer;

  double matchPercent = 0;
  Rect? foundRect;

  int searchCount = 0;

  /// 기준 사진 선택
  Future<void> selectReferenceImage() async {
    const typeGroup = XTypeGroup(
      label: '이미지',
      extensions: <String>[
        'jpg',
        'jpeg',
        'png',
        'webp',
      ],
    );

    final XFile? file = await openFile(
      acceptedTypeGroups: <XTypeGroup>[typeGroup],
    );

    if (file == null) {
      return;
    }

    final Uint8List bytes = await file.readAsBytes();

    stopSearch();

    if (!mounted) {
      return;
    }

    setState(() {
      referenceImage = bytes;
      foundRect = null;
      matchPercent = 0;
      screenImage = null;
    });
  }

  /// 현재 화면 캡처
  Future<void> captureCurrentScreen() async {
    if (isCapturing) {
      return;
    }

    if (mounted) {
      setState(() {
        isCapturing = true;
      });
    }

    try {
      final tempDirectory = Directory.systemTemp;

      final fileName =
          'realtime_image_finder_${DateTime.now().millisecondsSinceEpoch}.png';

      final imagePath =
          '${tempDirectory.path}${Platform.pathSeparator}$fileName';

      final CapturedData? capturedData =
          await screenCapturer.capture(
        mode: CaptureMode.screen,
        imagePath: imagePath,
        silent: true,
      );

      if (capturedData != null &&
          capturedData.imagePath != null) {
        final File file = File(capturedData.imagePath!);

        if (await file.exists()) {
          final Uint8List bytes = await file.readAsBytes();

          if (mounted) {
            setState(() {
              screenImage = bytes;
            });
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('화면 캡처에 실패했습니다.\n$e'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          isCapturing = false;
        });
      }
    }
  }

  /// 검색 시작
  Future<void> startSearch() async {
    if (referenceImage == null || isSearching) {
      return;
    }

    setState(() {
      isSearching = true;
      searchCount = 0;
      foundRect = null;
      matchPercent = 0;
    });

    await searchOnce();

    searchTimer = Timer.periodic(
      const Duration(milliseconds: 333),
      (_) {
        if (!isSearching) {
          return;
        }

        searchOnce();
      },
    );
  }

  /// 검색 중지
  void stopSearch() {
    searchTimer?.cancel();
    searchTimer = null;

    if (mounted) {
      setState(() {
        isSearching = false;
      });
    }
  }

  /// 한 번 검색
  Future<void> searchOnce() async {
    if (referenceImage == null || !isSearching) {
      return;
    }

    if (isCapturing) {
      return;
    }

    searchCount++;

    await captureCurrentScreen();

    if (!mounted ||
        referenceImage == null ||
        screenImage == null ||
        !isSearching) {
      return;
    }

    final result = findImage(
      referenceImage!,
      screenImage!,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      matchPercent = result.percent;
      foundRect = result.rect;
    });
  }

  /// 이미지 비교
  MatchResult findImage(
    Uint8List referenceBytes,
    Uint8List screenBytes,
  ) {
    final img.Image? reference =
        img.decodeImage(referenceBytes);

    final img.Image? screen =
        img.decodeImage(screenBytes);

    if (reference == null || screen == null) {
      return const MatchResult(
        percent: 0,
        rect: null,
      );
    }

    final int referenceWidth = reference.width;
    final int referenceHeight = reference.height;

    if (referenceWidth < 2 || referenceHeight < 2) {
      return const MatchResult(
        percent: 0,
        rect: null,
      );
    }

    /*
     * 여러 크기로 비교한다.
     *
     * 0.50 = 기준 사진의 50%
     * 0.60
     * 0.70
     * ...
     * 1.50 = 기준 사진의 150%
     *
     * 따라서 화면에서 이미지 크기가 달라져도
     * 찾을 가능성을 높인다.
     */
    const scales = <double>[
      0.50,
      0.60,
      0.70,
      0.80,
      0.90,
      1.00,
      1.10,
      1.20,
      1.30,
      1.40,
      1.50,
    ];

    double bestPercent = 0;
    Rect? bestRect;

    for (final scale in scales) {
      final int targetWidth =
          (referenceWidth * scale).round();

      final int targetHeight =
          (referenceHeight * scale).round();

      if (targetWidth < 4 ||
          targetHeight < 4 ||
          targetWidth > screen.width ||
          targetHeight > screen.height) {
        continue;
      }

      final img.Image resized =
          img.copyResize(
        reference,
        width: targetWidth,
        height: targetHeight,
      );

      /*
       * 너무 많은 위치를 모두 비교하면
       * 화면 전체 검색이 지나치게 느려질 수 있다.
       *
       * 우선 일정 간격으로 위치를 검사한다.
       */
      const step = 8;

      for (
        int y = 0;
        y <= screen.height - targetHeight;
        y += step
      ) {
        for (
          int x = 0;
          x <= screen.width - targetWidth;
          x += step
        ) {
          final double similarity =
              compareRegion(
            resized,
            screen,
            x,
            y,
          );

          if (similarity > bestPercent) {
            bestPercent = similarity;

            bestRect = Rect.fromLTWH(
              x.toDouble(),
              y.toDouble(),
              targetWidth.toDouble(),
              targetHeight.toDouble(),
            );
          }

          /*
           * 90% 이상이면 찾은 것으로 판단한다.
           */
          if (similarity >= 0.90) {
            return MatchResult(
              percent: similarity,
              rect: Rect.fromLTWH(
                x.toDouble(),
                y.toDouble(),
                targetWidth.toDouble(),
                targetHeight.toDouble(),
              ),
            );
          }
        }
      }
    }

    return MatchResult(
      percent: bestPercent,
      rect: bestPercent >= 0.90 ? bestRect : null,
    );
  }

  /// 특정 영역의 유사도 계산
  double compareRegion(
    img.Image reference,
    img.Image screen,
    int startX,
    int startY,
  ) {
    /*
     * 계산량을 줄이기 위해 내부 샘플만 비교한다.
     */
    const sampleStep = 4;

    double totalDifference = 0;
    int samples = 0;

    for (
      int y = 0;
      y < reference.height;
      y += sampleStep
    ) {
      for (
        int x = 0;
        x < reference.width;
        x += sampleStep
      ) {
        final img.Pixel a =
            reference.getPixel(x, y);

        final img.Pixel b =
            screen.getPixel(
          startX + x,
          startY + y,
        );

       final double r =
    (a.r.toDouble() - b.r.toDouble()).abs();

final double g =
    (a.g.toDouble() - b.g.toDouble()).abs();

final double blue =
    (a.b.toDouble() - b.b.toDouble()).abs();

totalDifference +=
    (r + g + blue) / 3.0;

        samples++;
      }
    }

    if (samples == 0) {
      return 0;
    }

    final double averageDifference =
        totalDifference / samples;

    /*
     * RGB 평균 차이 0 = 완전히 동일
     * RGB 평균 차이 255 = 완전히 다름
     */
    final double similarity =
        1.0 - (averageDifference / 255.0);

    return similarity.clamp(0.0, 1.0);
  }

  void removeReferenceImage() {
    stopSearch();

    setState(() {
      referenceImage = null;
      foundRect = null;
      matchPercent = 0;
    });
  }

  void removeScreenImage() {
    setState(() {
      screenImage = null;
      foundRect = null;
      matchPercent = 0;
    });
  }

  @override
  void dispose() {
    searchTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '실시간 이미지 찾기',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Text(
              '화면에서 찾을 이미지를 설정하세요',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 8),

            const Text(
              '기준 사진과 현재 컴퓨터 화면을 비교하여\n'
              '같은 이미지를 찾아냅니다.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                color: Colors.grey,
              ),
            ),

            const SizedBox(height: 20),

            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _buildImagePanel(
                      title: '① 기준 사진',
                      image: referenceImage,
                      emptyIcon: Icons.image_search,
                      emptyText: '찾을 사진을 선택하세요',
                      onDelete:
                          referenceImage != null
                              ? removeReferenceImage
                              : null,
                    ),
                  ),

                  const SizedBox(width: 16),

                  Expanded(
                    child: _buildScreenPanel(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            Row(
              mainAxisAlignment:
                  MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: isSearching
                      ? null
                      : selectReferenceImage,
                  icon: const Icon(Icons.folder_open),
                  label: Text(
                    referenceImage == null
                        ? '기준 사진 선택'
                        : '다른 사진 선택',
                  ),
                ),

                const SizedBox(width: 12),

                FilledButton.icon(
                  onPressed: isSearching || isCapturing
                      ? null
                      : captureCurrentScreen,
                  icon: const Icon(
                    Icons.screenshot_monitor,
                  ),
                  label: const Text(
                    '현재 화면 캡처',
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            Row(
              mainAxisAlignment:
                  MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed:
                      referenceImage != null &&
                              !isSearching
                          ? startSearch
                          : null,
                  icon: const Icon(Icons.search),
                  label: const Text(
                    '화면에서 이미지 찾기',
                  ),
                ),

                const SizedBox(width: 12),

                OutlinedButton.icon(
                  onPressed:
                      isSearching ? stopSearch : null,
                  icon: const Icon(Icons.stop),
                  label: const Text(
                    '검색 중지',
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            Text(
              isSearching
                  ? '검색 중...  $searchCount회'
                  : '검색 대기 중',
              style: const TextStyle(
                fontSize: 14,
              ),
            ),

            if (matchPercent > 0)
              Text(
                '현재 최고 일치율: '
                '${(matchPercent * 100).toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: matchPercent >= 0.90
                      ? Colors.red
                      : Colors.grey,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildScreenPanel() {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: foundRect != null
              ? Colors.red
              : Colors.grey.shade300,
          width: 2,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Text(
                  '② 현재 컴퓨터 화면',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (screenImage != null)
                  IconButton(
                    onPressed: isSearching
                        ? null
                        : removeScreenImage,
                    icon: const Icon(Icons.close),
                    tooltip: '삭제',
                  ),
              ],
            ),
          ),

          const Divider(height: 1),

          Expanded(
            child: screenImage == null
                ? const Center(
                    child: Column(
                      mainAxisAlignment:
                          MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.desktop_windows,
                          size: 70,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 15),
                        Text(
                          '아직 화면을 캡처하지 않았습니다',
                          style: TextStyle(
                            color: Colors.grey,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final image =
                          img.decodeImage(screenImage!);

                      if (image == null) {
                        return Image.memory(
                          screenImage!,
                          fit: BoxFit.contain,
                        );
                      }

                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            screenImage!,
                            fit: BoxFit.contain,
                          ),

                          if (foundRect != null &&
                              matchPercent >= 0.90)
                            CustomPaint(
                              painter:
                                  MatchPainter(
                                rect: foundRect!,
                                imageWidth:
                                    image.width,
                                imageHeight:
                                    image.height,
                                borderWidth:
                                    2.0,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildImagePanel({
    required String title,
    required Uint8List? image,
    required IconData emptyIcon,
    required String emptyText,
    VoidCallback? onDelete,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: Colors.grey.shade300,
          width: 2,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (onDelete != null)
                  IconButton(
                    onPressed: onDelete,
                    icon: const Icon(Icons.close),
                    tooltip: '삭제',
                  ),
              ],
            ),
          ),

          const Divider(height: 1),

          Expanded(
            child: image == null
                ? Center(
                    child: Column(
                      mainAxisAlignment:
                          MainAxisAlignment.center,
                      children: [
                        Icon(
                          emptyIcon,
                          size: 70,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 15),
                        Text(
                          emptyText,
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  )
                : ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(
                      bottom: Radius.circular(14),
                    ),
                    child: Image.memory(
                      image,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.contain,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class MatchResult {
  final double percent;
  final Rect? rect;

  const MatchResult({
    required this.percent,
    required this.rect,
  });
}

class MatchPainter extends CustomPainter {
  final Rect rect;
  final int imageWidth;
  final int imageHeight;
  final double borderWidth;

  MatchPainter({
    required this.rect,
    required this.imageWidth,
    required this.imageHeight,
    required this.borderWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
  final double scaleX =
    size.width / imageWidth.toDouble();

final double scaleY =
    size.height / imageHeight.toDouble();

final double scale =
    scaleX < scaleY ? scaleX : scaleY;

    final double displayedWidth =
        imageWidth * scale;

    final double displayedHeight =
        imageHeight * scale;

    final double offsetX =
        (size.width - displayedWidth) / 2;

    final double offsetY =
        (size.height - displayedHeight) / 2;

    final Rect displayRect = Rect.fromLTWH(
      offsetX + rect.left * scale,
      offsetY + rect.top * scale,
      rect.width * scale,
      rect.height * scale,
    );

    final Paint paint = Paint()
      ..color = Colors.red
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth;

    canvas.drawRect(displayRect, paint);
  }

  @override
  bool shouldRepaint(
    covariant MatchPainter oldDelegate,
  ) {
    return oldDelegate.rect != rect ||
        oldDelegate.imageWidth != imageWidth ||
        oldDelegate.imageHeight != imageHeight;
  }
}
