import 'package:astro_journal/data/models/observation_site.dart';
import 'package:astro_journal/data/repositories/observation_site_repository.dart';
import 'package:astro_journal/shared/widgets/photo_capture_location_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Sites extends Fake implements ObservationSiteRepository {
  _Sites(this.items);
  final List<ObservationSite> items;

  @override
  Future<List<ObservationSite>> list({bool includeDeleted = false}) async =>
      items;
}

void main() {
  testWidgets(
    'site changes replace the complete set, not the address identity',
    (tester) async {
      ObservationSite site(String name, double lat, String? address) =>
          ObservationSite(
            id: name,
            name: name,
            address: address,
            latitude: lat,
            longitude: 127,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          );
      final repository = _Sites([
        site('A', 35, '같은 주소'),
        site('B', 36, '같은 주소'),
        site('C', 37, null),
      ]);
      final name = TextEditingController();
      final address = TextEditingController();
      final latitude = TextEditingController();
      final longitude = TextEditingController();
      for (final controller in [name, address, latitude, longitude]) {
        addTearDown(controller.dispose);
      }
      await tester.pumpWidget(
        Provider<ObservationSiteRepository>.value(
          value: repository,
          child: MaterialApp(
            home: Scaffold(
              body: PhotoCaptureLocationFields(
                latitude: latitude,
                longitude: longitude,
                address: address,
                locationName: name,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> select(String id) async {
        await tester.tap(find.byKey(const Key('capture-site-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('capture-site-$id')));
        await tester.pumpAndSettle();
      }

      await select('A');
      expect((name.text, address.text, latitude.text), ('A', '같은 주소', '35.0'));
      await select('B');
      expect((name.text, address.text, latitude.text), ('B', '같은 주소', '36.0'));
      await tester.enterText(find.widgetWithText(TextField, '관측지명'), '직접 이름');
      expect(
        (name.text, address.text, latitude.text),
        ('직접 이름', '같은 주소', '36.0'),
      );
      await select('C');
      expect((name.text, address.text, latitude.text), ('C', '', '37.0'));
      expect(find.textContaining('주소 검색'), findsNothing);
    },
  );

  for (final width in [320.0, 1400.0]) {
    testWidgets('saved name and address are independent at width $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const address = '전라남도 구례군 산동면 긴 주소 테스트 123-4';
      Future<void> show(String? name, String? address) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PhotoCaptureLocationText(
              locationName: name,
              address: address,
            ),
          ),
        ),
      );
      await show('구례 관측지', address);
      expect(find.text('관측지: 구례 관측지'), findsOneWidget);
      expect(find.text('주소: $address'), findsOneWidget);
      await show('구례 관측지', null);
      expect(find.text('관측지: 구례 관측지'), findsOneWidget);
      expect(find.textContaining('주소:'), findsNothing);
      await show(null, address);
      expect(find.textContaining('관측지:'), findsNothing);
      expect(find.text('주소: $address'), findsOneWidget);
      await show(null, null);
      expect(find.text('위치 없음'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
