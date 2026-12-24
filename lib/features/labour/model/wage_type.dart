enum WageType {
  daily('daily'),
  perLoad('per_load');

  const WageType(this.wireName);

  final String wireName;

  static WageType fromWire(dynamic value) => switch (value?.toString()) {
    'per_load' || 'perLoad' => WageType.perLoad,
    _ => WageType.daily,
  };
}
