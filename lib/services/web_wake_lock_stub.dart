/// Version non-Web : Wake Lock indisponible, aucune promesse.
class WebWakeLock {
  static bool get supported => false;
  bool get active => false;
  String? get lastError => null;
  Future<bool> request() async => false;
  Future<void> release() async {}
}
