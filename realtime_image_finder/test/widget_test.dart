import 'package:flutter_test/flutter_test.dart';
import 'package:realtime_image_finder/main.dart';

void main() {
  testWidgets(
    '실시간 이미지 찾기 앱이 정상적으로 실행된다',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const RealtimeImageFinderApp(),
      );

      expect(
        find.text('실시간 이미지 찾기'),
        findsOneWidget,
      );

      expect(
        find.text('기준 사진 선택'),
        findsOneWidget,
      );
    },
  );
}