enum TableStatus { available, reserved, occupied }

class TableSlot {
  const TableSlot({
    required this.id,
    required this.label,
    this.seats = 4,
    this.status = TableStatus.available,
    this.lastUpdated,
    this.demoAt,
    this.beforeDemo,
  });

  final String id;
  final String label;
  final int seats;
  final TableStatus status;
  final DateTime? lastUpdated;

  /// When the demo video last set this table; null outside a demo.
  final DateTime? demoAt;

  /// What the table goes back to when the demo video stops.
  final TableStatus? beforeDemo;

  /// While the demo video plays, its value is shown instead of any booking.
  /// The video reports every 2 seconds, so an old mark means it was stopped.
  bool get isDemoLive =>
      demoAt != null &&
      DateTime.now().difference(demoAt!).abs() < const Duration(seconds: 30);

  TableSlot copyWith({
    TableStatus? status,
    int? seats,
    String? label,
    DateTime? lastUpdated,
    TableStatus? beforeDemo,
  }) {
    return TableSlot(
      id: id,
      label: label ?? this.label,
      seats: seats ?? this.seats,
      status: status ?? this.status,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      demoAt: demoAt,
      beforeDemo: beforeDemo ?? this.beforeDemo,
    );
  }
}

