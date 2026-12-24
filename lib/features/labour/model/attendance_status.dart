enum AttendanceStatus {
  present,
  absent,
  off;

  static AttendanceStatus? fromWire(dynamic value) {
    final wire = value?.toString();
    for (final status in AttendanceStatus.values) {
      if (status.name == wire) return status;
    }
    return null;
  }
}
