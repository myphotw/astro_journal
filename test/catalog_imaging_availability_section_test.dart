import 'package:astro_journal/core/constants/catalog_type.dart';
import 'package:astro_journal/data/models/catalog_object.dart';
import 'package:astro_journal/data/models/observation_site.dart';
import 'package:astro_journal/data/models/object_observation_window.dart';
import 'package:astro_journal/data/models/recommendation_result.dart';
import 'package:astro_journal/data/models/shooting_time_window.dart';
import 'package:astro_journal/data/models/target_imaging_availability.dart';
import 'package:astro_journal/shared/widgets/catalog_imaging_availability_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpAvailabilityWindow(
  WidgetTester tester, {
  required CatalogObject object,
  required List<ObservationSite> sites,
  required DateTime referenceDate,
  required DateTime start,
  required DateTime end,
  DateTime? optimalStart,
  DateTime? optimalEnd,
  ShootingTimeWindow? usableWindow,
}) async {
  final effectiveOptimalStart = optimalStart ?? start;
  final effectiveOptimalEnd = optimalEnd ?? end;
  final recommendation = RecommendationResult(
    object: object,
    reasons: const [],
    season: '가을',
    score: 80,
    moonSeparation: 90,
    observationWindow: ObjectObservationWindow(
      currentAltitude: 35,
      currentAzimuth: 180,
      isCurrentlyVisible: true,
      recommendStartTime: start,
      optimalStartTime: effectiveOptimalStart,
      optimalEndTime: effectiveOptimalEnd,
      observationEndTime: end,
      totalObservableMinutes: end.difference(start).inMinutes,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CatalogImagingAvailabilitySection(
          sites: sites,
          selectedSite: sites.first,
          availability: TargetImagingAvailability(
            object: object,
            referenceDate: referenceDate,
            isAvailableTonight: true,
            recommendation: recommendation,
            state: TargetImagingAvailabilityState.sufficientWindow,
            usableWindow: usableWindow,
            usableMinutes: usableWindow?.duration.inMinutes,
          ),
          isLoading: false,
          onSelectSite: (_) {},
        ),
      ),
    ),
  );
}

Finder _textInAvailabilityRow(String row, String text) => find.descendant(
  of: find.byKey(Key('availability-today-$row')),
  matching: find.text(text),
);

void main() {
  final object = CatalogObject(
    id: 'm31',
    number: 31,
    catalog: CatalogType.messier,
    name: 'M31',
    type: '은하',
    constellation: 'And',
    ra: '00h 42m',
    dec: '+41° 16m',
    magnitude: '3.4',
  );
  final sites = [
    ObservationSite(
      id: 'home',
      name: '집',
      latitude: 37.5,
      longitude: 127,
      bortle: 8,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
    ObservationSite(
      id: 'guree',
      name: '구례',
      latitude: 35.2,
      longitude: 127.4,
      bortle: 4,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];

  testWidgets(
    'shows selected site and unavailable reason without changing site data',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogImagingAvailabilitySection(
              sites: sites,
              selectedSite: sites.first,
              availability: TargetImagingAvailability(
                object: object,
                referenceDate: DateTime(2026, 9, 3),
                isAvailableTonight: false,
                primaryReason: '관측 가능 시간 동안 고도가 부족합니다.',
                tomorrow: TargetImagingAvailability(
                  object: object,
                  referenceDate: DateTime(2026, 9, 4),
                  isAvailableTonight: true,
                ),
                observableSeasonLabel: '9월 ~ 2월',
                optimalSeasonLabel: '11월 ~ 1월',
              ),
              isLoading: false,
              onSelectSite: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('등록 관측지 촬영 가능성'), findsOneWidget);
      expect(find.text('등록 관측지'), findsOneWidget);
      expect(find.text('촬영 가능성'), findsNothing);
      expect(find.text('집 (Bortle 8)'), findsOneWidget);
      expect(find.text('관측 불가'), findsOneWidget);
      expect(find.text('관측 가능 시간 동안 고도가 부족합니다.'), findsOneWidget);
      expect(find.text('오늘 9/3'), findsOneWidget);
      expect(find.text('내일 9/4'), findsOneWidget);
      expect(find.text('· 기상정보 미반영'), findsNothing);
      expect(
        find.byKey(const Key('catalog-availability-days-row')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('availability-today-card')), findsOneWidget);
      expect(
        find.byKey(const Key('availability-tomorrow-card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('availability-today-season')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('availability-tomorrow-season')),
        findsOneWidget,
      );
      expect(find.text('9월 ~ 2월'), findsNWidgets(2));
      for (final row in const [
        'status',
        'shooting-window',
        'optimal-window',
        'season',
      ]) {
        final todayTop = tester
            .getTopLeft(find.byKey(Key('availability-today-$row')))
            .dy;
        final tomorrowRowTop = tester
            .getTopLeft(find.byKey(Key('availability-tomorrow-$row')))
            .dy;
        expect((todayTop - tomorrowRowTop).abs(), lessThanOrEqualTo(1));
      }
    },
  );

  testWidgets('uses a vertical day layout on a narrow screen', (tester) async {
    final value = TargetImagingAvailability(
      object: object,
      referenceDate: DateTime(2026, 9, 3),
      isAvailableTonight: true,
      tomorrow: TargetImagingAvailability(
        object: object,
        referenceDate: DateTime(2026, 9, 4),
        isAvailableTonight: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              child: CatalogImagingAvailabilitySection(
                sites: sites,
                selectedSite: sites.first,
                availability: value,
                isLoading: false,
                onSelectSite: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      find.byKey(const Key('catalog-availability-days-column')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('catalog-availability-days-row')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide day rows align after optional and multiline values', (
    tester,
  ) async {
    const longReason = '등록한 관측지에서는 지평선 시야가 좁아 관측 가능 시간 동안 목표 고도에 도달하지 않습니다.';
    final today = TargetImagingAvailability(
      object: object,
      referenceDate: DateTime(2026, 9, 3),
      isAvailableTonight: false,
      primaryReason: longReason,
      minimumMinutes: 30,
      recommendedMinutes: 90,
      observableSeasonLabel: '9월 ~ 2월',
      optimalSeasonLabel: '11월 ~ 1월',
      tomorrow: TargetImagingAvailability(
        object: object,
        referenceDate: DateTime(2026, 9, 4),
        isAvailableTonight: true,
        recommendedMinutes: 65,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CatalogImagingAvailabilitySection(
              sites: sites,
              selectedSite: sites.first,
              availability: today,
              isLoading: false,
              onSelectSite: (_) {},
            ),
          ),
        ),
      ),
    );

    Finder row(String day, String name) =>
        find.byKey(Key('availability-$day-$name'));
    Finder field(String day, String rowName, String text) =>
        find.descendant(of: row(day, rowName), matching: find.text(text));
    expect(row('today', 'minimum-duration'), findsOneWidget);
    expect(row('tomorrow', 'minimum-duration'), findsNothing);
    for (final fieldName in [
      'recommended-duration',
      'optimal-window',
      'season',
    ]) {
      expect(
        tester.getTopLeft(row('today', fieldName)).dy,
        tester.getTopLeft(row('tomorrow', fieldName)).dy,
      );
    }
    final todayValue = tester.getTopLeft(
      field('today', 'recommended-duration', '90분'),
    );
    final tomorrowValue = tester.getTopLeft(
      field('tomorrow', 'recommended-duration', '65분'),
    );
    expect(
      tester.getTopLeft(field('today', 'reason', longReason)).dx,
      todayValue.dx,
    );
    expect(
      tester.getTopLeft(field('tomorrow', 'season', '9월 ~ 2월')).dx,
      tomorrowValue.dx,
    );
    expect(
      tester.getSize(find.text(longReason)).height,
      greaterThan(tester.getSize(find.text('90분')).height * 2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('observation window keeps first-line alignment after wrapping', (
    tester,
  ) async {
    TargetImagingAvailability day(
      DateTime date, {
      TargetImagingAvailability? tomorrow,
    }) => TargetImagingAvailability(
      object: object,
      referenceDate: date,
      isAvailableTonight: true,
      recommendation: RecommendationResult(
        object: object,
        reasons: const [],
        season: '가을',
        score: 80,
        moonSeparation: 90,
        observationWindow: ObjectObservationWindow(
          currentAltitude: 35,
          currentAzimuth: 180,
          isCurrentlyVisible: true,
          recommendStartTime: date.add(const Duration(hours: 23)),
          observationEndTime: date.add(
            const Duration(days: 1, hours: 1, minutes: 30),
          ),
        ),
      ),
      tomorrow: tomorrow,
    );
    final today = day(
      DateTime(2026, 9, 3),
      tomorrow: day(DateTime(2026, 9, 4)),
    );

    double baselineOf(Finder finder) {
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final painter = TextPainter(
        text: paragraph.text,
        textDirection: paragraph.textDirection,
        textScaler: paragraph.textScaler,
      )..layout(maxWidth: paragraph.size.width);
      final baseline = painter.computeLineMetrics().first.baseline;
      painter.dispose();
      return tester.getTopLeft(finder).dy + baseline;
    }

    for (final (width, scale) in [(800.0, 0.85), (800.0, 1.0), (280.0, 1.5)]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: CatalogImagingAvailabilitySection(
                    sites: sites,
                    selectedSite: sites.first,
                    availability: today,
                    isLoading: false,
                    onSelectSite: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final offsets = <double>[];
      final baselines = <double>[];
      for (final prefix in ['availability-today', 'availability-tomorrow']) {
        final window = find.byKey(Key('$prefix-shooting-window'));
        final status = find.byKey(Key('$prefix-status'));
        final label = find.descendant(
          of: window,
          matching: find.text('관측 가능 시간 (고도·시야 기준)'),
        );
        final value = find.descendant(
          of: window,
          matching: find.text('23:00 ~ 다음 날 01:30'),
        );
        final otherValue = find.descendant(
          of: status,
          matching: find.text('가능'),
        );
        final lineHeight = tester.getSize(otherValue).height;
        expect(
          tester
              .widget<Row>(
                find.descendant(of: window, matching: find.byType(Row)),
              )
              .crossAxisAlignment,
          CrossAxisAlignment.baseline,
        );
        expect(tester.getSize(label).height, greaterThan(lineHeight));
        if (scale == 0.85) {
          expect(tester.getSize(label).height, closeTo(lineHeight * 2, 1));
        } else if (width < 600) {
          expect(tester.getSize(value).height, greaterThan(lineHeight));
        }
        expect(baselineOf(value), closeTo(baselineOf(label), 0.01));
        expect(tester.getTopLeft(value).dx, tester.getTopLeft(otherValue).dx);
        offsets.add(tester.getTopLeft(value).dx - tester.getTopLeft(window).dx);
        baselines.add(baselineOf(value));
      }
      expect(offsets.first, closeTo(offsets.last, 0.01));
      if (width >= 600) expect(baselines.first, closeTo(baselines.last, 0.01));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('shows an empty registered-site state independently', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogImagingAvailabilitySection(
            sites: const [],
            selectedSite: null,
            availability: null,
            isLoading: false,
            onSelectSite: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('등록 관측지 촬영 가능성'), findsOneWidget);
    expect(find.text('등록된 관측지가 없습니다.'), findsOneWidget);
  });

  testWidgets('hides reason counts and skips weather advice without a window', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogImagingAvailabilitySection(
            sites: sites,
            selectedSite: sites.first,
            availability: TargetImagingAvailability(
              object: object,
              referenceDate: DateTime(2026, 9, 3),
              isAvailableTonight: false,
              primaryReason: '관측 가능 시간 부족 (1개)',
              weatherAdvisory: '현재 예보상 촬영 조건이 양호합니다.',
            ),
            isLoading: false,
            onSelectSite: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('관측 가능 시간 부족'), findsOneWidget);
    expect(find.textContaining('(1개)'), findsNothing);
    expect(find.text('현재 예보상 촬영 조건이 양호합니다.'), findsNothing);
    expect(find.text('관측 가능 시간이 없어 기상 조건을 평가하지 않습니다.'), findsOneWidget);
  });

  testWidgets('bad weather remains advice beside astronomical windows', (
    tester,
  ) async {
    final start = DateTime(2026, 9, 3, 21, 10);
    final optimalStart = DateTime(2026, 9, 4, 0, 15);
    final optimalEnd = DateTime(2026, 9, 4, 1, 35);
    final end = DateTime(2026, 9, 4, 4, 20);
    final usableWindow = ShootingTimeWindow(
      start: DateTime(2026, 9, 4, 3, 10),
      end: DateTime(2026, 9, 4, 4),
    );
    final recommendation = RecommendationResult(
      object: object,
      reasons: const [],
      season: '가을',
      score: 35,
      moonSeparation: 90,
      observationWindow: ObjectObservationWindow(
        currentAltitude: 35,
        currentAzimuth: 180,
        isCurrentlyVisible: true,
        recommendStartTime: start,
        optimalStartTime: optimalStart,
        optimalEndTime: optimalEnd,
        observationEndTime: end,
        totalObservableMinutes: end.difference(start).inMinutes,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogImagingAvailabilitySection(
            sites: sites,
            selectedSite: sites.first,
            availability: TargetImagingAvailability(
              object: object,
              referenceDate: DateTime(2026, 9, 3),
              isAvailableTonight: true,
              recommendation: recommendation,
              state: TargetImagingAvailabilityState.sufficientWindow,
              usableWindow: usableWindow,
              usableMinutes: 50,
              minimumMinutes: 30,
              recommendedMinutes: 60,
              weatherAdvisory: '구름량 100% 예보가 있습니다. 실제 하늘 상태를 확인해 주세요.',
            ),
            isLoading: false,
            onSelectSite: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('21:10 ~ 다음 날 04:20'), findsOneWidget);
    expect(find.text('다음 날 03:10 ~ 04:00 · 50분'), findsOneWidget);
    expect(usableWindow.duration.inMinutes, 50);
    expect(find.text('관측 가능 시간 (고도·시야 기준)'), findsOneWidget);
    expect(find.text('권장 촬영 구간'), findsOneWidget);
    expect(find.text('다음 날 00:15 ~ 01:35'), findsOneWidget);
    expect(find.text('기상 참고'), findsOneWidget);
    expect(find.textContaining('실제 하늘 상태를 확인해 주세요.'), findsOneWidget);
    expect(find.text('관측 가능 시간이 없어 기상 조건을 평가하지 않습니다.'), findsNothing);
    expect(find.text('촬영 불가'), findsNothing);
    expect(find.text('관측 불가'), findsNothing);
  });

  testWidgets('same-date windows keep the compact time-only format', (
    tester,
  ) async {
    await _pumpAvailabilityWindow(
      tester,
      object: object,
      sites: sites,
      referenceDate: DateTime(2026, 9, 22),
      start: DateTime(2026, 9, 22, 19),
      end: DateTime(2026, 9, 22, 22),
    );

    expect(
      _textInAvailabilityRow('shooting-window', '19:00 ~ 22:00'),
      findsOneWidget,
    );
    expect(find.textContaining('다음 날'), findsNothing);
  });

  testWidgets('a window crossing midnight marks only its next-day end', (
    tester,
  ) async {
    await _pumpAvailabilityWindow(
      tester,
      object: object,
      sites: sites,
      referenceDate: DateTime(2026, 9, 22),
      start: DateTime(2026, 9, 22, 23),
      end: DateTime(2026, 9, 23, 1, 30),
    );

    expect(
      _textInAvailabilityRow('shooting-window', '23:00 ~ 다음 날 01:30'),
      findsOneWidget,
    );
  });

  testWidgets('next-day dawn windows are marked in every window row', (
    tester,
  ) async {
    final start = DateTime(2026, 9, 23, 2);
    final end = DateTime(2026, 9, 23, 5, 10);
    await _pumpAvailabilityWindow(
      tester,
      object: object,
      sites: sites,
      referenceDate: DateTime(2026, 9, 22),
      start: start,
      end: end,
      usableWindow: ShootingTimeWindow(start: start, end: end),
    );

    expect(
      _textInAvailabilityRow('shooting-window', '다음 날 02:00 ~ 05:10'),
      findsOneWidget,
    );
    expect(
      _textInAvailabilityRow('optimal-window', '다음 날 02:00 ~ 05:10'),
      findsOneWidget,
    );
    expect(
      _textInAvailabilityRow('usable-duration', '다음 날 02:00 ~ 05:10 · 190분'),
      findsOneWidget,
    );
  });

  testWidgets('month-boundary windows use actual calendar dates', (
    tester,
  ) async {
    await _pumpAvailabilityWindow(
      tester,
      object: object,
      sites: sites,
      referenceDate: DateTime(2026, 9, 30),
      start: DateTime(2026, 9, 30, 23),
      end: DateTime(2026, 10, 1, 1, 30),
    );

    expect(
      _textInAvailabilityRow('shooting-window', '23:00 ~ 다음 날 01:30'),
      findsOneWidget,
    );
  });

  testWidgets('year-boundary windows use actual calendar dates', (
    tester,
  ) async {
    await _pumpAvailabilityWindow(
      tester,
      object: object,
      sites: sites,
      referenceDate: DateTime(2026, 12, 31),
      start: DateTime(2026, 12, 31, 23),
      end: DateTime(2027, 1, 1, 1, 30),
    );

    expect(
      _textInAvailabilityRow('shooting-window', '23:00 ~ 다음 날 01:30'),
      findsOneWidget,
    );
  });

  for (final scenario
      in <
        ({
          TargetImagingAvailabilityState state,
          String label,
          int? usableMinutes,
          bool hasReference,
          bool framingMatched,
        })
      >[
        (
          state: TargetImagingAvailabilityState.noObservableWindow,
          label: '관측 불가',
          usableMinutes: null,
          hasReference: false,
          framingMatched: false,
        ),
        (
          state: TargetImagingAvailabilityState.shortWindow,
          label: '시간 부족',
          usableMinutes: 17,
          hasReference: false,
          framingMatched: false,
        ),
        (
          state: TargetImagingAvailabilityState.multiNightAccumulation,
          label: '시간 부족 · 동일구도 누적 가능',
          usableMinutes: 17,
          hasReference: true,
          framingMatched: true,
        ),
        (
          state: TargetImagingAvailabilityState.sufficientWindow,
          label: '가능',
          usableMinutes: 60,
          hasReference: false,
          framingMatched: false,
        ),
      ]) {
    testWidgets('renders semantic availability state: ${scenario.label}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogImagingAvailabilitySection(
              sites: sites,
              selectedSite: sites.first,
              availability: TargetImagingAvailability(
                object: object,
                referenceDate: DateTime(2026, 9, 3),
                isAvailableTonight:
                    scenario.state !=
                    TargetImagingAvailabilityState.noObservableWindow,
                state: scenario.state,
                usableMinutes: scenario.usableMinutes,
                minimumMinutes: 30,
                recommendedMinutes: 60,
                hasFramingReference: scenario.hasReference,
                framingMatched: scenario.framingMatched,
                sameFramingMinutes: scenario.framingMatched ? 17 : null,
              ),
              isLoading: false,
              onSelectSite: (_) {},
            ),
          ),
        ),
      );

      Finder textInTodayRow(String row, String text) => find.descendant(
        of: find.byKey(Key('availability-today-$row')),
        matching: find.text(text),
      );

      expect(textInTodayRow('status', scenario.label), findsOneWidget);
      expect(find.text('촬영 불가'), findsNothing);
      if (scenario.state == TargetImagingAvailabilityState.shortWindow) {
        expect(find.text('연속 촬영시간을 충분히 확보하기 어렵습니다.'), findsOneWidget);
      }
      expect(textInTodayRow('minimum-duration', '일반 최소 기준'), findsOneWidget);
      expect(textInTodayRow('minimum-duration', '30분'), findsOneWidget);
      expect(textInTodayRow('recommended-duration', '권장 촬영시간'), findsOneWidget);
      expect(textInTodayRow('recommended-duration', '60분'), findsOneWidget);
      if (scenario.usableMinutes != null) {
        expect(textInTodayRow('usable-duration', '권장 촬영 구간'), findsOneWidget);
        expect(
          textInTodayRow('usable-duration', '${scenario.usableMinutes}분'),
          findsOneWidget,
        );
      } else {
        expect(
          find.byKey(const Key('availability-today-usable-duration')),
          findsNothing,
        );
      }
      if (scenario.framingMatched) {
        expect(
          textInTodayRow('framing-status', '동일구도 17분 누적 가능'),
          findsOneWidget,
        );
      }
    });
  }

  for (final scenario in <({bool today, bool tomorrow, String name})>[
    (today: true, tomorrow: true, name: 'today and tomorrow available'),
    (
      today: false,
      tomorrow: true,
      name: 'today unavailable tomorrow available',
    ),
    (
      today: true,
      tomorrow: false,
      name: 'today available tomorrow unavailable',
    ),
    (today: false, tomorrow: false, name: 'today and tomorrow unavailable'),
  ]) {
    testWidgets(scenario.name, (tester) async {
      final tomorrow = TargetImagingAvailability(
        object: object,
        referenceDate: DateTime(2026, 9, 4),
        isAvailableTonight: scenario.tomorrow,
        primaryReason: scenario.tomorrow ? null : '고도 부족',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogImagingAvailabilitySection(
              sites: sites,
              selectedSite: sites.first,
              availability: TargetImagingAvailability(
                object: object,
                referenceDate: DateTime(2026, 9, 3),
                isAvailableTonight: scenario.today,
                primaryReason: scenario.today ? null : '구름 많음',
                tomorrow: tomorrow,
                observableSeasonLabel: '8월 ~ 2월',
                optimalSeasonLabel: '10월 ~ 12월',
              ),
              isLoading: false,
              onSelectSite: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('오늘 9/3'), findsOneWidget);
      expect(find.text('내일 9/4'), findsOneWidget);
      expect(find.text('· 기상정보 미반영'), findsNothing);
      expect(find.text('8월 ~ 2월'), findsNWidgets(2));
      expect(find.text('10월 ~ 12월'), findsNWidgets(2));
      if (!scenario.tomorrow) {
        expect(find.text('고도 부족'), findsOneWidget);
      }
    });
  }
}
