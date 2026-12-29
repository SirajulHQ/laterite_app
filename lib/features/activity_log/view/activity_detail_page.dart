import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/activity_log_filters.dart';
import '../model/audit_log_entry.dart';
import '../utils/activity_log_presenter.dart';
import '../utils/audit_log_sentence.dart';
import '../widgets/activity_entry_widgets.dart';

/// One audit entry in full: who did what and when, the record as it stood,
/// what changed (for edits) and the audit metadata.
class ActivityDetailPage extends StatelessWidget {
  const ActivityDetailPage({super.key, required this.entry});

  final AuditLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final presenter = ActivityPresenter(
      entry,
      activityLookups(RepositoryScope.of(context)),
    );
    final session = AuthScope.of(context).session;
    final quarry = session?.quarryName?.trim() ?? '';
    final changes = entry.action == AuditAction.update
        ? auditLogChangedFields(entry)
        : const <AuditFieldChange>[];
    final snapshot = presenter.snapshot();

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: SlateAppBar(
        title: 'Activity Detail',
        titleFontSize: 17,
        titleSpacing: 0,
        toolbarHeight: d.height(66, minScale: 0.9),
        actions: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: d.width(16)),
              child: Text(
                ActivityLogText.logId(entry),
                style: TextStyle(
                  color: AppColors.onPrimaryMuted,
                  fontSize: d.font(12.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: d.insets(left: 16, top: 16, right: 16, bottom: 32),
        children: [
          _HeaderCard(
            entry: entry,
            presenter: presenter,
            quarry: quarry,
            subtitle: _actorSubtitle(session),
          ),
          if (snapshot.isNotEmpty) ...[
            SizedBox(height: d.height(16)),
            _SnapshotCard(
              entityLabel: ActivityLogText.entityLabel(entry.tableName),
              fields: snapshot,
            ),
          ],
          if (changes.isNotEmpty) ...[
            SizedBox(height: d.height(16)),
            _ChangesCard(changes: changes),
          ],
          SizedBox(height: d.height(16)),
          _MetadataCard(
            rows: [
              if (quarry.isNotEmpty) ('Quarry Site', quarry),
              ('Event Type', ActivityLogText.eventType(entry)),
              ('Performed By', presenter.actor),
              ('Logged At', Fmt.istDateTime(entry.createdAt)),
            ],
          ),
        ],
      ),
    );
  }

  /// "You · Manager" when the signed-in user made the change. The log keeps
  /// only the actor's name, so nothing more is shown for anyone else.
  String? _actorSubtitle(AuthSession? session) {
    if (session == null || entry.actorId != session.userId) return null;
    final role = switch (session.role) {
      AppRole.superuser => 'Manager',
      AppRole.user => 'Staff',
      AppRole.admin => 'Admin',
    };
    return 'You · $role';
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.entry,
    required this.presenter,
    required this.quarry,
    required this.subtitle,
  });

  final AuditLogEntry entry;
  final ActivityPresenter presenter;
  final String quarry;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final (pillBg, pillFg) = switch (entry.action) {
      AuditAction.insert || AuditAction.restore => (
        AppColors.successContainer,
        AppColors.onSuccessContainer,
      ),
      AuditAction.update => (
        AppColors.accentContainer,
        AppColors.onAccentContainer,
      ),
      AuditAction.softDelete => (
        AppColors.errorContainer,
        AppColors.onErrorContainer,
      ),
    };
    final when = Fmt.istDateTime(entry.createdAt).replaceFirst(', ', ' · ');

    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: subtitle == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              ActivityAvatar(name: presenter.actor, size: d.scale(44)),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      presenter.actor,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(17),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      SizedBox(height: d.height(2)),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: d.font(13),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: d.insets(left: 10, top: 4, right: 10, bottom: 4),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
                child: Text(
                  ActivityLogText.actionLabel(entry.action),
                  style: TextStyle(
                    color: pillFg,
                    fontSize: d.font(12),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: d.height(12)),
            child: const AppOutlinedDivider(),
          ),
          ActivitySentenceText(
            fontSize: 15,
            spans: [
              ...presenter.sentence(includeActor: false),
              if (quarry.isNotEmpty) ...[
                const ActivitySpan(' at '),
                ActivitySpan(quarry, bold: true),
              ],
            ],
          ),
          SizedBox(height: d.height(4)),
          Text(
            when,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Record snapshot ───────────────────────────────────────────────────────────

class _SnapshotCard extends StatelessWidget {
  const _SnapshotCard({required this.entityLabel, required this.fields});

  final String entityLabel;
  final List<ActivityField> fields;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final rows = <List<ActivityField>>[
      for (var i = 0; i < fields.length; i += 2)
        fields.sublist(i, i + 2 > fields.length ? fields.length : i + 2),
    ];
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            'Record Snapshot',
            trailing: Container(
              padding: d.insets(left: 8, top: 3, right: 8, bottom: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFE6E8EB),
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Text(
                entityLabel,
                style: TextStyle(
                  color: AppColors.primary,
                  fontSize: d.font(11.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          for (final (i, row) in rows.indexed)
            Padding(
              padding: EdgeInsets.only(top: d.height(i == 0 ? 12 : 14)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (j, field) in row.indexed) ...[
                    if (j > 0) SizedBox(width: d.width(12)),
                    Expanded(
                      child: _SnapshotValue(
                        field: field,
                        emphasise: i == 0 && j == 0,
                      ),
                    ),
                  ],
                  if (row.length == 1) const Expanded(child: SizedBox()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SnapshotValue extends StatelessWidget {
  const _SnapshotValue({required this.field, required this.emphasise});

  final ActivityField field;

  /// The first field (challan / receipt / name) is bold, as in the reference.
  final bool emphasise;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final toneColor = switch (field.tone) {
      ActivityTone.positive => AppColors.success,
      ActivityTone.negative => AppColors.warn,
      null => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          field.label,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: d.font(12.5),
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(height: d.height(3)),
        Text(
          field.value,
          style: TextStyle(
            color: toneColor ?? colors.textPrimary,
            fontSize: d.font(toneColor != null ? 17 : 14.5),
            fontWeight: toneColor != null || emphasise
                ? FontWeight.w700
                : FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

// ── Changes (edits only) ──────────────────────────────────────────────────────

class _ChangesCard extends StatelessWidget {
  const _ChangesCard({required this.changes});

  final List<AuditFieldChange> changes;

  static String _fieldLabel(String key) {
    final words = key.split('_').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return key;
    return [
      words.first[0].toUpperCase() + words.first.substring(1),
      ...words.skip(1),
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardTitle('Changes'),
          for (final change in changes) ...[
            Padding(
              padding: EdgeInsets.symmetric(vertical: d.height(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fieldLabel(change.field),
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: d.font(12.5),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(height: d.height(3)),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: change.oldValue ?? '—',
                          style: TextStyle(
                            color: colors.textSecondary,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        const TextSpan(text: '  →  '),
                        TextSpan(
                          text: change.newValue ?? '—',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: d.font(14),
                    ),
                  ),
                ],
              ),
            ),
            if (change != changes.last) const AppOutlinedDivider(),
          ],
        ],
      ),
    );
  }
}

// ── Audit metadata ────────────────────────────────────────────────────────────

class _MetadataCard extends StatelessWidget {
  const _MetadataCard({required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardTitle('Audit Metadata', divider: false),
          for (final (i, (label, value)) in rows.indexed) ...[
            if (i > 0) const AppOutlinedDivider(),
            Padding(
              padding: EdgeInsets.symmetric(vertical: d.height(11)),
              child: Row(
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: d.font(13),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: d.width(16)),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.text, {this.trailing, this.divider = true});

  final String text;
  final Widget? trailing;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: d.font(17),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
        if (divider) ...[
          SizedBox(height: d.height(10)),
          const AppOutlinedDivider(),
        ] else
          SizedBox(height: d.height(4)),
      ],
    );
  }
}
