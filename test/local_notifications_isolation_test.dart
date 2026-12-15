import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    as local;

Map<String, dynamic> _row(int id, String title,
        {int read = 0, int pending = 0}) =>
    {
      'server_id': id,
      'payload': jsonEncode({
        'id': id,
        'is_read': read == 1,
        'created_at': '2026-12-15T10:0$id:00Z',
        'notification': {
          'id': id,
          'title': title,
          'body': 'corps $id',
          'notification_type': 'system',
          'created_at': '2026-12-15T10:0$id:00Z',
        },
      }),
      'is_read': read,
      'pending_read': pending,
      'read_at': read == 1 ? '2026-12-15T11:00:00Z' : null,
      'created_at': '2026-12-15T10:0$id:00Z',
      'deleted': 0,
    };

void main() {
  test('notifications locales isolées par compte et états lu/non lu', () async {
    await local.setOwnerId('101');
    await local.upsertLocalNotification(_row(1, 'Notif A'));
    expect((await local.listLocalNotifications()).length, 1);
    expect((await local.listLocalNotifications()).first['is_read'], 0);

    await local.setOwnerId('202');
    expect(await local.listLocalNotifications(), isEmpty);
    await local.upsertLocalNotification(_row(2, 'Notif B'));
    expect((await local.listLocalNotifications()).single['server_id'], 2);

    await local.setOwnerId('101');
    expect((await local.listLocalNotifications()).single['server_id'], 1);
    await local.markLocalNotificationRead(1, '2026-12-15T12:00:00Z');
    final lue = (await local.findLocalNotification(1))!;
    expect(lue['is_read'], 1);
    expect(lue['pending_read'], 1);
    await local.clearLocalNotificationPending(1);
    expect((await local.findLocalNotification(1))!['pending_read'], 0);

    await local.deleteLocalNotification(1);
    expect(await local.findLocalNotification(1), isNull);
  });

  test('absence de doublon lors de l upsert successif', () async {
    await local.setOwnerId('303');
    await local.upsertLocalNotification(_row(7, 'V1'));
    await local.upsertLocalNotification(_row(7, 'V2'));
    final rows = await local.listLocalNotifications();
    expect(rows.length, 1);
    expect(
        (jsonDecode(rows.first['payload'] as String) as Map)['notification']
            ['title'],
        'V2');
  });
}
