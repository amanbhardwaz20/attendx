part of 'admin.dart';

extension _SectionMaintenance on _AdminPageState {
  static const sections = {
    'attendance': (
      name: 'Attendance',
      icon: Icons.fact_check_outlined,
      impact:
          'Clear attendance marks outside finalized semesters. Classes stay on the timetable.',
    ),
    'timetable': (
      name: 'Timetable',
      icon: Icons.view_week_outlined,
      impact:
          'Clear classes, weekly plans, rosters, attendance and correction requests.',
    ),
    'subjects': (
      name: 'Subjects',
      icon: Icons.menu_book_outlined,
      impact:
          'Clear subjects, lab components and links. Reset the timetable first if it contains classes.',
    ),
    'holidays': (
      name: 'Holidays',
      icon: Icons.event_available_outlined,
      impact: 'Clear holidays, weekly rules and one-date exceptions.',
    ),
    'students': (
      name: 'Students',
      icon: Icons.badge_outlined,
      impact:
          'Archive student accounts and pause sign-in. Attendance history stays in place.',
    ),
  };

  Widget maintenance(db.Row dashboard) {
    final statuses = db.record(dashboard['sections']);
    final blocked = db.record(dashboard['blocked_resets']);
    return PageBody(
      onRefresh: refresh,
      children: [
        const PageTitle(
          'Backup and restore',
          subtitle: 'Save a copy before clearing a section',
        ),
        const ToneBanner(
          icon: Icons.shield_outlined,
          title: '24-hour recovery window',
          message:
              'Undo works for 24 hours only while the section stays unchanged. A downloaded file is an archive. In-app restore requires the matching reset within that window. Finalized attendance is kept.',
          tone: 4,
        ),
        Panel(
          padding: 14,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in sections.entries)
                ChoiceChip(
                  label: Text(entry.value.name),
                  selected: recoverySection == entry.key,
                  onSelected: (_) => selectRecoverySection(entry.key),
                ),
            ],
          ),
        ),
        for (final entry in sections.entries.where(
          (item) => item.key == recoverySection,
        ))
          Builder(
            builder: (context) {
              final scope = entry.key, item = entry.value;
              final backup = statuses[scope] as Map?;
              final expires = DateTime.tryParse(
                backup?['expires_at']?.toString() ?? '',
              );
              final stored = expires != null && !expires.isAfter(DateTime.now())
                  ? null
                  : backup;
              final saved = stored?['has_saved_backup'] == true;
              final resetNote = blocked[scope] as String?;
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: AccentIcon(item.icon, tone: saved ? 1 : 4),
                      title: Text(
                        item.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: stored == null
                          ? Text(item.impact)
                          : Text(
                              expires == null
                                  ? 'A backup is available'
                                  : 'Undo until ${DateFormat('d MMM · HH:mm').format(clock.date(expires.toIso8601String()))}',
                            ),
                      trailing: stored == null
                          ? null
                          : const StatusTag('backup ready'),
                    ),
                    if (resetNote != null && stored == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          resetNote,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (stored == null)
                          FilledButton.tonalIcon(
                            onPressed: saving || resetNote != null
                                ? null
                                : () => resetSection(scope),
                            icon: const Icon(Icons.inventory_2_outlined),
                            label: const Text('Back up and reset'),
                          )
                        else
                          FilledButton.tonalIcon(
                            onPressed: saving
                                ? null
                                : () => saved
                                      ? restoreSaved(scope)
                                      : importBackup(scope),
                            icon: const Icon(Icons.undo),
                            label: Text(
                              saved ? 'Undo reset' : 'Restore from file',
                            ),
                          ),
                        if (stored == null || saved)
                          TextButton.icon(
                            onPressed: saving
                                ? null
                                : () => exportSection(scope, saved: saved),
                            icon: const Icon(Icons.download_outlined),
                            label: Text(
                              saved
                                  ? 'Download saved backup'
                                  : 'Download backup',
                            ),
                          ),
                        if (stored != null)
                          PopupMenuButton<String>(
                            tooltip: 'More backup actions',
                            enabled: !saving,
                            onSelected: (action) => action == 'close'
                                ? closeReset(scope)
                                : importBackup(scope),
                            itemBuilder: (_) => [
                              if (saved)
                                const PopupMenuItem(
                                  value: 'import',
                                  child: Text('Restore the matching file'),
                                ),
                              const PopupMenuItem(
                                value: 'close',
                                child: Text('Close recovery window'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Future<void> resetSection(String scope) async {
    final item = sections[scope]!;
    if (await confirm(
      context,
      'Back up and reset ${item.name.toLowerCase()}?',
      '${item.impact} You can undo the reset for the next 24 hours.',
      'Back up and reset',
    )) {
      await mutate('admin_backup_and_reset', {
        'section_key': scope,
      }, 'Section reset. Your backup is ready.');
    }
  }

  Future<void> restoreSaved(String scope) async {
    if (await confirm(
      context,
      'Undo this reset?',
      'Restore ${sections[scope]!.name.toLowerCase()} from the saved backup.',
      'Undo reset',
    )) {
      await mutate('admin_restore_saved_section', {
        'section_key': scope,
      }, 'Section restored.');
    }
  }

  Future<void> exportSection(String scope, {required bool saved}) async {
    if (saving || !mounted) return;
    setSaving(true);
    try {
      final result = await repo.call('admin_export_backup_text', {
        'section_key': scope,
        'saved_copy': saved,
      });
      if (!mounted) return;
      if (result is! String || result.isEmpty) {
        toast(context, 'The server returned an incomplete backup.');
        return;
      }
      final name = 'attendx-$scope-${db.dayKey(clock.now())}';
      if (kIsWeb) {
        final downloaded = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Backup ready'),
            content: const Text(
              'Save the file to your phone or computer. Keep it private because it can contain student data.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: () {
                  try {
                    downloadBackupFile(result, '$name.json');
                    Navigator.pop(dialogContext, true);
                  } catch (_) {
                    Navigator.pop(dialogContext, false);
                  }
                },
                icon: const Icon(Icons.download_outlined),
                label: const Text('Save backup file'),
              ),
            ],
          ),
        );
        if (downloaded != null && mounted) {
          toast(
            context,
            downloaded
                ? 'Backup download started.'
                : 'This browser could not save the backup file.',
          );
        }
      } else {
        final bytes = Uint8List.fromList(utf8.encode(result));
        if ([
          TargetPlatform.android,
          TargetPlatform.iOS,
        ].contains(defaultTargetPlatform)) {
          final target = await FileSaver.instance.saveAs(
            name: name,
            bytes: bytes,
            fileExtension: 'json',
            mimeType: MimeType.json,
          );
          if (target == null) return;
        } else {
          await FileSaver.instance.saveFile(
            name: name,
            bytes: bytes,
            fileExtension: 'json',
            mimeType: MimeType.json,
          );
        }
        if (mounted) toast(context, 'Backup saved.');
      }
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setSaving(false);
    }
  }

  Future<void> importBackup(String scope) async {
    try {
      final String? raw;
      if (canChooseBackupFile) {
        raw = await chooseBackupFile();
      } else {
        final form = await editFields(context, 'Restore backup', [
          const FieldSpec(
            'json',
            'Paste backup JSON',
            required: true,
            lines: 6,
          ),
        ]);
        raw = form?['json'] as String?;
      }
      if (raw == null || !mounted) return;
      final json = jsonDecode(raw);
      if (json is! Map ||
          json['format'] != 'attendx-section-v1' ||
          json['section'] != scope) {
        toast(context, 'Choose the matching backup file for this section.');
        return;
      }
      if (await confirm(
        context,
        'Restore this backup?',
        'Restore the records in this file.',
        'Restore backup',
      )) {
        await mutate('admin_restore_backup_text', {
          'section_key': scope,
          'file_text': raw,
        }, 'Backup restored.');
      }
    } on FormatException {
      if (mounted) {
        toast(context, 'Choose a valid AttendX JSON backup smaller than 8 MB.');
      }
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    }
  }

  Future<void> closeReset(String scope) async {
    final word = 'CLOSE ${scope.toUpperCase()}';
    final form = await editFields(context, 'Close recovery window', [
      FieldSpec(
        'confirmation',
        'Type $word to close this recovery permanently',
        required: true,
      ),
    ], action: 'Close recovery');
    if (form == null || !mounted) return;
    await mutate('admin_close_section_reset', {
      'section_key': scope,
      'confirmation': form['confirmation'],
    }, 'Recovery window closed.');
  }
}
