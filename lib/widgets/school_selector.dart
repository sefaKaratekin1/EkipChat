import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import 'hig_hover.dart';
import 'hig_skeleton.dart';

/// Opens a searchable Apple HIG sheet listing high schools in Osmaniye, Adana, and Hatay.
Future<SchoolInfo?> showSchoolPickerSheet(
  BuildContext context, {
  String? selectedCode,
  String? title,
}) {
  final s = AppStrings.of(context);
  return showCupertinoModalPopup<SchoolInfo>(
    context: context,
    builder: (_) => _SchoolPickerSheet(
      selectedCode: selectedCode,
      title: title ?? (s.isTr ? 'Okul Seç' : 'Select School'),
    ),
  );
}

class _SchoolPickerSheet extends StatefulWidget {
  final String? selectedCode;
  final String title;

  const _SchoolPickerSheet({
    this.selectedCode,
    required this.title,
  });

  @override
  State<_SchoolPickerSheet> createState() => _SchoolPickerSheetState();
}

class _SchoolPickerSheetState extends State<_SchoolPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _selectedCity = 'Tümü';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final filtered = SchoolsData.filter(
      city: _selectedCity,
      query: _searchCtrl.text,
    );

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(widget.title),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.close),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: CupertinoSearchTextField(
                    controller: _searchCtrl,
                    placeholder: s.isTr
                        ? 'Okul, ilçe veya şehir ara...'
                        : 'Search school, district or city...',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<String>(
                      groupValue: _selectedCity,
                      onValueChanged: (v) {
                        if (v == null) return;
                        HapticFeedback.selectionClick();
                        setState(() => _selectedCity = v);
                      },
                      children: {
                        'Tümü': HigSegmentLabel(s.isTr ? 'Tümü' : 'All'),
                        'Osmaniye': const HigSegmentLabel('Osmaniye'),
                        'Adana': const HigSegmentLabel('Adana'),
                        'Hatay': const HigSegmentLabel('Hatay'),
                      },
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            s.isTr
                                ? 'Aramaya uygun lise bulunamadı.'
                                : 'No matching schools found.',
                            style: TextStyle(
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => Container(
                            height: 0.5,
                            color: CupertinoColors.separator
                                .resolveFrom(context),
                          ),
                          itemBuilder: (ctx, i) {
                            final school = filtered[i];
                            final selected = school.code == widget.selectedCode;
                            return HigHoverSurface(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.of(context).pop(school);
                              },
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 11,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              baseColor: selected
                                  ? CupertinoColors.systemBlue
                                      .withValues(alpha: 0.12)
                                  : CupertinoColors.transparent,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          school.name,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${school.city} · ${school.district}',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: CupertinoColors
                                                .secondaryLabel
                                                .resolveFrom(ctx),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (selected)
                                    const Icon(
                                      CupertinoIcons.checkmark_circle_fill,
                                      color: CupertinoColors.systemBlue,
                                      size: 20,
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Quick DBFL / TOBB switch with an adjacent "Okulum bunlardan birisi değil" button.
class SchoolQuickSelector extends StatelessWidget {
  final String? selectedCode;
  final ValueChanged<String> onChanged;
  final bool enabled;

  const SchoolQuickSelector({
    super.key,
    required this.selectedCode,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDbfl = selectedCode == SchoolsData.dbflCode;
    final isTobb = selectedCode == SchoolsData.tobbCode;
    final isCustom = selectedCode != null && !isDbfl && !isTobb;
    final customInfo = isCustom ? SchoolsData.byCode(selectedCode) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: CupertinoSlidingSegmentedControl<String>(
                groupValue: isDbfl
                    ? SchoolsData.dbflCode
                    : (isTobb ? SchoolsData.tobbCode : null),
                onValueChanged: !enabled
                    ? (_) {}
                    : (v) {
                        if (v != null) {
                          HapticFeedback.selectionClick();
                          onChanged(v);
                        }
                      },
                children: const {
                  SchoolsData.dbflCode: Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'DBFL',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  SchoolsData.tobbCode: Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'TOBB',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                },
              ),
            ),
            const SizedBox(width: 8),
            HigPointer(
              enabled: enabled,
              child: CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                minimumSize: const Size(0, 36),
                color: isCustom
                    ? CupertinoColors.systemBlue.withValues(alpha: 0.14)
                    : CupertinoColors.tertiarySystemFill.resolveFrom(context),
                borderRadius: BorderRadius.circular(10),
                onPressed: !enabled
                    ? null
                    : () async {
                        final picked = await showSchoolPickerSheet(
                          context,
                          selectedCode: selectedCode,
                        );
                        if (picked != null) {
                          onChanged(picked.code);
                        }
                      },
                child: Text(
                  AppStrings.of(context).isTr
                      ? 'Okulum bunlardan\nbirisi değil'
                      : 'My school is\nnot listed',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.systemBlue,
                    height: 1.15,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (customInfo != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: CupertinoColors.systemBlue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  CupertinoIcons.building_2_fill,
                  size: 16,
                  color: CupertinoColors.systemBlue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${customInfo.name} (${customInfo.city} · ${customInfo.district})',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else if (selectedCode == null) ...[
          const SizedBox(height: 6),
          Text(
            AppStrings.of(context).isTr
                ? 'Lütfen okulunuzu seçin (DBFL, TOBB veya listeden).'
                : 'Please select your school (DBFL, TOBB, or from the list).',
            style: TextStyle(
              fontSize: 12,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ],
      ],
    );
  }
}

/// Non-dismissible one-time school selection screen shown to existing users
/// whose `school_code` has not been set yet.
class SchoolOnboardingScreen extends StatefulWidget {
  final Future<void> Function(String schoolCode) onSave;
  final VoidCallback onSignOut;

  const SchoolOnboardingScreen({
    super.key,
    required this.onSave,
    required this.onSignOut,
  });

  @override
  State<SchoolOnboardingScreen> createState() => _SchoolOnboardingScreenState();
}

class _SchoolOnboardingScreenState extends State<SchoolOnboardingScreen> {
  String _selectedCode = SchoolsData.dbflCode;
  bool _saving = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_selectedCode);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final school = SchoolsData.byCode(_selectedCode);

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.isTr ? 'Okulunu Seç' : 'Choose Your School'),
        automaticallyImplyLeading: false,
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _saving ? null : widget.onSignOut,
          child: Text(
            s.isTr ? 'Çıkış' : 'Sign Out',
            style: const TextStyle(color: CupertinoColors.systemRed),
          ),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const SizedBox(height: 16),
                Center(
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: CupertinoColors.systemBlue.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      CupertinoIcons.building_2_fill,
                      color: CupertinoColors.systemBlue,
                      size: 34,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  s.isTr ? 'Hangi Lisedesin?' : 'Which School Do You Attend?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.isTr
                      ? 'Akışta "Okulum" sekmesini görebilmek ve okuluna özel gönderi paylaşabilmek için bir kez okulunu seçmen gerekiyor. Yanlış seçersen moderatörler düzeltebilir.'
                      : 'Select your school once to unlock the "My School" feed and post with classmates. Moderators can update it if needed.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
                const SizedBox(height: 24),
                SchoolQuickSelector(
                  selectedCode: _selectedCode,
                  enabled: !_saving,
                  onChanged: (code) => setState(() => _selectedCode = code),
                ),
                if (school != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    s.isTr
                        ? 'Seçili okul: ${school.name}'
                        : 'Selected school: ${school.name}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: CupertinoColors.systemRed,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                CupertinoButton.filled(
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const CupertinoActivityIndicator(
                          color: CupertinoColors.white,
                        )
                      : Text(
                          s.isTr
                              ? 'Okulumu Kaydet ve Devam Et'
                              : 'Save School & Continue',
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
