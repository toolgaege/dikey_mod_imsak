import 'dart:async';
import 'dart:convert';

import 'package:dikey_mod_sultan_mescidi/models/place_model.dart';
import 'package:dikey_mod_sultan_mescidi/models/prayer_times_model.dart';
import 'package:dikey_mod_sultan_mescidi/screens/home_page.dart';
import 'package:dikey_mod_sultan_mescidi/screens/vertical_clock_page.dart';
import 'package:dikey_mod_sultan_mescidi/services/storage_service.dart';
import 'package:dikey_mod_sultan_mescidi/services/vakit_api_service.dart';
import 'package:dikey_mod_sultan_mescidi/utils/date_utils.dart' as dates;
import 'package:dikey_mod_sultan_mescidi/widgets/drawer_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _day1 = '2026-12-31';
const _day2 = '2027-01-01';
const _recordKey = 'cached_hijri_record';
final _midnight = DateTime(2027, 1, 1);
final _beforeMidnight = _midnight.subtract(const Duration(seconds: 1));

const _unavailable = '—';

class _Api extends VakitApiService {
  final requests = <DateTime>[];
  final responses = <Completer<HijriDate?>>[];

  @override
  Future<HijriDate?> getHijriDate(DateTime gregorian) {
    requests.add(gregorian);
    final response = Completer<HijriDate?>();
    responses.add(response);
    return response.future;
  }
}

class _Storage extends StorageService {
  @override
  Future<PlaceModel?> loadSelectedPlace() async => PlaceModel(
        id: 'test',
        country: 'Turkey',
        region: 'Denizli',
        city: 'Denizli',
        latitude: 37.77,
        longitude: 29.09,
      );

  @override
  Future<Map<String, String>?> getPrayerTimesFromDB(
    String date,
    String placeId,
  ) async =>
      {'İmsak': '05:00'};

  @override
  Future<bool> hasYearDataInDB(int year, String placeId) async => true;

  @override
  Future<void> cleanOldYearData() async {}

  @override
  Future<void> printDBStats() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('tr', null));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('persists Hijri value and Gregorian date in one record', () async {
    await StorageService().cacheHijriDate('10 (7) Recep 1448', _day1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_recordKey), isNotNull);
    expect(jsonDecode(prefs.getString(_recordKey)!),
        {'date': _day1, 'value': '10 (7) Recep 1448'});
  });

  test('does not trust legacy cache that may contain a DB value', () async {
    SharedPreferences.setMockInitialValues({
      'hijri_source_version': 'diyanet_v1',
      'cached_hijri_date_for': _day2,
      'cached_hijri_date': 'Legacy DB value',
    });
    expect(await StorageService().loadSpCachedHijriDate(_day2), isNull);
  });

  for (final isHome in [true, false]) {
    final screen = isHome ? 'Home' : 'Vertical clock';
    testWidgets(
        '$screen clears yesterday at rollover and ignores late API results',
        (tester) async {
      var now = _beforeMidnight;
      final api = _Api();
      final storage = _Storage();
      await tester.pumpWidget(MaterialApp(
        home: isHome
            ? HomePage(now: () => now, api: api, storage: storage)
            : VerticalClockPage(now: () => now, api: api, storage: storage),
      ));
      await tester.pump();
      expect(find.text(_unavailable), findsOneWidget);
      expect(api.requests, [_beforeMidnight]);

      final yesterday = HijriDate(day: 25, month: 7, year: 1448);
      now = _midnight;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_unavailable), findsOneWidget);
      expect(api.requests, [_beforeMidnight, _midnight]);

      final today = HijriDate(day: 26, month: 7, year: 1448);
      api.responses[1].complete(today);
      await tester.pump();
      api.responses[0].complete(yesterday);
      await tester.pump();
      expect(
          find.text(dates.DateUtils.formatHijriFromApi(today)), findsOneWidget);
      expect(find.text(dates.DateUtils.formatHijriFromApi(yesterday)),
          findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(_recordKey)!)['date'], _day2);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('failed API shows no offline date and retries after one hour',
      (tester) async {
    var now = _midnight;
    final api = _Api();
    final storage = _Storage();
    await storage.cacheHijriDate('Dünün tarihi', _day1);
    await tester.pumpWidget(MaterialApp(
      home: VerticalClockPage(now: () => now, api: api, storage: storage),
    ));
    await tester.pump();
    expect(find.text('Dünün tarihi'), findsNothing);
    api.responses.single.complete(null);
    await tester.pump();
    expect(find.text(_unavailable), findsOneWidget);

    now = _midnight.add(const Duration(minutes: 59));
    await tester.pump(const Duration(seconds: 1));
    expect(api.requests, hasLength(1));
    now = _midnight.add(const Duration(hours: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(api.requests, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    api.responses[1].complete(HijriDate(day: 26, month: 7, year: 1448));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString(_recordKey)!)['date'], _day1);
  });

  testWidgets('test mode ignores pending API and does not write to cache',
      (tester) async {
    final api = _Api();
    await tester.pumpWidget(MaterialApp(
      home: HomePage(now: () => _midnight, api: api, storage: _Storage()),
    ));
    await tester.pump();
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    (scaffold.drawer! as DrawerMenu).onTestModeChanged(true);
    final hijri = HijriDate(day: 26, month: 7, year: 1448);
    api.responses.single.complete(hijri);
    await tester.pump();
    expect(find.text(_unavailable), findsOneWidget);
    expect(find.text(dates.DateUtils.formatHijriFromApi(hijri)), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_recordKey), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('same-day SP hit prevents network and stays visible across ticks',
      (tester) async {
    var now = _beforeMidnight;
    final api = _Api();
    final storage = _Storage();
    await storage.cacheHijriDate('Bugünün tarihi', _day1);
    await tester.pumpWidget(MaterialApp(
      home: VerticalClockPage(now: () => now, api: api, storage: storage),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Bugünün tarihi'), findsOneWidget);
    expect(api.requests, isEmpty);
    now = _midnight;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Bugünün tarihi'), findsNothing);
    expect(find.text(_unavailable), findsOneWidget);
    expect(api.requests, [_midnight]);
    api.responses.single.complete(null);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
