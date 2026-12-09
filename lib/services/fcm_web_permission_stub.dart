/// Version hors Web : aucune API Notification n'existe.
bool get isWebNotificationApiAvailable => false;

String webNotificationPermission() => 'unsupported';

Future<String> requestWebNotificationPermission() async => 'unsupported';
