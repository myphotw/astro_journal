import 'package:astro_journal/data/models/shooting_record.dart';
import 'package:astro_journal/services/target_photo_order_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ShootingRecord _record(
  String id, {
  String? backendId,
  String? uri = 'photo.jpg',
}) => ShootingRecord(
  id: id,
  celestialObjectId: 'M31',
  photoUri: uri,
  backendRecordId: backendId,
  capturedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('order survives ID linkage and applies to a filtered subset', () async {
    final order = TargetPhotoOrderService();
    addTearDown(order.dispose);
    final note = _record('note', uri: null);
    final local = _record('local');
    final remote = _record('remote:17', backendId: '17');
    final other = _record('another');
    expect(order.apply('M31', [local, remote]), [local, remote]);
    await order.save('M31', [remote, other, local]);
    final linked = _record('linked', backendId: '17');
    expect(order.apply('M31', [local, note, linked]), [linked, note, local]);
    expect(order.apply('M32', [local, linked]), [local, linked]);
    await (await SharedPreferences.getInstance()).reload();
    final fresh = TargetPhotoOrderService();
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.apply('M31', [local, linked, other]), [linked, other, local]);
  });

  test('a failed write does not publish or replace the saved order', () async {
    var failWrite = false;
    final order = TargetPhotoOrderService(
      writeOrder: (prefs, key, value) async =>
          failWrite ? false : prefs.setString(key, value),
    );
    addTearDown(order.dispose);
    final a = _record('a');
    final b = _record('b');
    await order.save('M31', [b, a]);
    expect(order.revision, 1);
    failWrite = true;
    await expectLater(order.save('M31', [a, b]), throwsStateError);
    expect(order.revision, 1);
    expect(order.apply('M31', [a, b]), [b, a]);

    final reopened = TargetPhotoOrderService();
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.apply('M31', [a, b]), [b, a]);
  });
}
