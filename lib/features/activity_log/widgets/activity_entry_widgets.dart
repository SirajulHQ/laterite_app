import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controller/quarry_repository.dart';
import '../utils/activity_log_presenter.dart';

/// Name lookups backed by the repository's master data.
ActivityLookups activityLookups(QuarryRepository repo) => ActivityLookups(
  customerName: (id) => repo.customerById(id)?.name,
  productName: (id) => repo.productById(id)?.name,
  truckNumber: (id) => repo.truckById(id)?.number,
  labourName: (id) => repo.labourById(id)?.name,
);

/// Initials avatar whose tint is stable per person, like the reference list
/// (slate, green, rose, grey).
class ActivityAvatar extends StatelessWidget {
  const ActivityAvatar({super.key, required this.name, required this.size});

  final String name;
  final double size;

  static const _palette = <(Color, Color)>[
    (AppColors.primary, Colors.white),
    (AppColors.successContainer, AppColors.onSuccessContainer),
    (AppColors.errorContainer, AppColors.onErrorContainer),
    (Color(0xFFE6E8EB), AppColors.primary),
    (AppColors.accentContainer, AppColors.onAccentContainer),
  ];

  @override
  Widget build(BuildContext context) {
    final key = name.trim().toLowerCase();
    var hash = 0;
    for (final unit in key.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final (bg, fg) = _palette[hash % _palette.length];
    return InitialsAvatar(
      name: key.isEmpty ? '?' : name,
      size: size,
      background: bg,
      foreground: fg,
    );
  }
}

/// An activity sentence with the actor and identifier in bold.
class ActivitySentenceText extends StatelessWidget {
  const ActivitySentenceText({
    super.key,
    required this.spans,
    this.fontSize = 14,
  });

  final List<ActivitySpan> spans;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return RichText(
      text: TextSpan(
        style: TextStyle(
          color: context.colors.textPrimary,
          fontSize: d.font(fontSize),
          height: 1.35,
        ),
        children: [
          for (final span in spans)
            TextSpan(
              text: span.text,
              style: span.bold
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
        ],
      ),
    );
  }
}
