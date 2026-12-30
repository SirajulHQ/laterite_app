import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../controller/admin_api.dart';
import '../model/admin_quarry.dart';
import '../model/admin_user.dart';
import '../model/admin_user_filters.dart';
import '../widgets/admin_user_widgets.dart';
import 'user_detail_page.dart';
import 'user_form_page.dart';

/// The admin console's Users tab: every account, searchable and filterable
/// by role, with an Add User button.
class AdminUsersTab extends StatefulWidget {
  const AdminUsersTab({super.key, required this.quarries});

  /// Quarries for the assigned-quarry lines and the add/edit form. Null
  /// while the shell is still loading them.
  final List<AdminQuarry>? quarries;

  @override
  State<AdminUsersTab> createState() => _AdminUsersTabState();
}

class _AdminUsersTabState extends State<AdminUsersTab> {
  late final AdminApi _api = AdminApi(Supabase.instance.client);
  final _search = TextEditingController();

  List<AdminUser>? _users;
  String? _loadError;
  AdminRoleFilter _filter = AdminRoleFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<Object?> _load() async {
    try {
      final users = await _api.listAllUsers();
      if (!mounted) return null;
      setState(() {
        _users = users;
        _loadError = null;
      });
      return null;
    } catch (error) {
      if (!mounted) return null;
      if (_users == null) {
        setState(() => _loadError = friendlyErrorMessage(error));
      }
      return error;
    }
  }

  /// Pull-to-refresh: keeps the list on a failure and shows ONE toast.
  Future<void> _refresh() async {
    final error = await _load();
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _addUser() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => UserFormPage(quarries: widget.quarries),
      ),
    );
    if (saved == true && mounted) _load();
  }

  Future<void> _openUser(AdminUser user) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            UserDetailPage(user: user, quarries: widget.quarries ?? const []),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        key: const ValueKey('admin-users-add'),
        tooltip: 'Add user',
        onPressed: _addUser,
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        child: Icon(Icons.person_add_alt_1_outlined, size: d.scale(26)),
      ),
      body: RefreshIndicator(onRefresh: _refresh, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    final d = context.dimensions;
    final users = _users;
    if (users == null && _loadError != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
          EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load users',
            message: _loadError,
          ),
        ],
      );
    }
    if (users == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final shown = AdminUserFilters.apply(
      users,
      filter: _filter,
      query: _search.text,
    );
    final quarries = widget.quarries ?? const <AdminQuarry>[];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: d.insets(left: 16, top: 16, right: 16, bottom: 96),
      children: [
        _SearchField(controller: _search, onChanged: (_) => setState(() {})),
        SizedBox(height: d.height(14)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, f) in AdminRoleFilter.values.indexed) ...[
                if (i > 0) SizedBox(width: d.width(8)),
                _FilterPill(
                  label: '${f.label} (${AdminUserFilters.count(users, f)})',
                  selected: _filter == f,
                  onTap: () => setState(() => _filter = f),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: d.height(16)),
        if (shown.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: d.height(24)),
            child: EmptyState(
              icon: Icons.people_outline,
              title: users.isEmpty ? 'No users yet' : 'No users match',
              message: users.isEmpty
                  ? 'Add the first user with the button below.'
                  : 'Try a different name, phone or role.',
            ),
          )
        else
          for (final user in shown) ...[
            _UserCard(
              user: user,
              quarryLine: AdminUserFilters.quarryLine(user, quarries),
              onTap: () => _openUser(user),
            ),
            SizedBox(height: d.height(12)),
          ],
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.full),
      borderSide: BorderSide(color: colors.textSecondary),
    );
    return TextField(
      key: const ValueKey('admin-users-search'),
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: TextStyle(fontSize: d.font(14.5), color: colors.textPrimary),
      decoration: InputDecoration(
        hintText: 'Search name, phone, or role…',
        hintStyle: TextStyle(
          color: colors.textTertiary,
          fontSize: d.font(14.5),
        ),
        prefixIcon: Icon(Icons.search, color: colors.textPrimary),
        filled: true,
        fillColor: colors.card,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: d.height(14)),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(
          color: selected ? AppColors.primary : colors.textSecondary,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.full),
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 14, top: 11, right: 14, bottom: 11),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : colors.textPrimary,
              fontSize: d.font(13),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.quarryLine,
    required this.onTap,
  });

  final AdminUser user;
  final String quarryLine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return AppOutlinedCard(
      onTap: onTap,
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdminUserAvatar(name: user.name, role: user.role, size: 44),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name.isEmpty ? 'Unnamed user' : user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(16.5),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: d.height(2)),
                    Text(
                      AdminUserFilters.displayPhone(user.phone),
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: d.font(13.5),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: d.width(8)),
              AdminRolePill(role: user.highestRole),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: d.height(12)),
            child: const AppOutlinedDivider(),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  quarryLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: d.font(12.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              AdminUserStatus(active: user.isActive),
            ],
          ),
        ],
      ),
    );
  }
}
