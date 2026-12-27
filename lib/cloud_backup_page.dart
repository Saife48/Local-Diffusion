import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_backup_client.dart';

class CloudBackupPage extends StatefulWidget {
  const CloudBackupPage({super.key});

  @override
  State<CloudBackupPage> createState() => _CloudBackupPageState();
}

class _CloudBackupPageState extends State<CloudBackupPage> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  Map<String, dynamic> _state = <String, dynamic>{};
  bool _loading = true;
  bool _working = false;
  bool _hidePassword = true;
  String? _notice;
  bool _noticeIsError = false;
  Timer? _restoreTimer;

  bool get _configured => _state['configured'] == true;
  bool get _signedIn => _state['signedIn'] == true;
  bool get _restoring => _state['restoringSession'] == true;
  bool get _backupEnabled => _state['backupEnabled'] == true;
  bool get _wifiOnly => _state['wifiOnly'] != false;
  bool get _allowMobileData => _state['allowMobileData'] == true;

  @override
  void initState() {
    super.initState();
    _refresh();
    _restoreTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted && (_restoring || _backupEnabled)) _refresh();
    });
  }

  @override
  void dispose() {
    _restoreTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final state = await CloudBackupClient.getState();
    if (!mounted) return;
    setState(() {
      _state = state;
      _loading = false;
    });
  }

  void _showNotice(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsError = error;
    });
  }

  Future<void> _login() async {
    if (_emailController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      _showNotice('Enter your MEGA email and password.', error: true);
      return;
    }
    setState(() => _working = true);
    final response = await CloudBackupClient.login(
      email: _emailController.text.trim(),
      password: _passwordController.text,
    );
    // Never keep the password in the form after the login request finishes.
    _passwordController.clear();
    await _refresh();
    if (!mounted) return;
    setState(() => _working = false);
    _showNotice(
      (response['message'] ?? (response['success'] == true
              ? 'Connected to MEGA.'
              : 'MEGA sign-in failed.'))
          .toString(),
      error: response['success'] != true,
    );
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out of MEGA?'),
        content: const Text(
          'This removes the saved session from this device and turns off automatic backup. Existing files in your MEGA account are not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _working = true);
    final response = await CloudBackupClient.logout();
    await _refresh();
    if (!mounted) return;
    setState(() => _working = false);
    _showNotice(
      (response['message'] ?? 'Signed out.').toString(),
      error: response['success'] != true,
    );
  }

  Future<void> _changeBackup(bool value) async {
    if (!_signedIn && value) {
      _showNotice('Sign in to MEGA before enabling cloud backup.', error: true);
      return;
    }
    setState(() => _working = true);
    final saved = await CloudBackupClient.setBackupEnabled(value);
    await _refresh();
    if (!mounted) return;
    setState(() => _working = false);
    _showNotice(
      saved
          ? (value
              ? 'Automatic backup is enabled for new images.'
              : 'Automatic backup is off. Existing cloud files are untouched.')
          : 'Could not update the backup setting.',
      error: !saved,
    );
  }

  Future<void> _changeWifiOnly(bool value) async {
    await CloudBackupClient.setWifiOnly(value);
    await _refresh();
  }

  Future<void> _changeMobileData(bool value) async {
    await CloudBackupClient.setAllowMobileData(value);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeBytes = (_state['activeTransferBytes'] as num?)?.toInt() ?? 0;
    final activeTotal = (_state['activeTransferTotalBytes'] as num?)?.toInt() ?? 0;
    final lastUploadAt = (_state['lastUploadAt'] as num?)?.toInt() ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloud Backup'),
        actions: [
          IconButton(
            tooltip: 'Refresh cloud status',
            onPressed: _working ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.cloud_outlined, size: 30),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'MEGA',
                                style: theme.textTheme.titleLarge,
                              ),
                            ),
                            if (_signedIn)
                              const Chip(
                                avatar: Icon(Icons.check_circle, size: 16),
                                label: Text('Connected'),
                              )
                            else if (_restoring)
                              const Chip(label: Text('Restoring session')),
                            else
                              const Chip(label: Text('Not connected')),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          (_state['status'] ??
                                  'Check cloud connection status.')
                              .toString(),
                        ),
                        if (_state['lastError'] is String &&
                            (_state['lastError'] as String).isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            (_state['lastError'] as String),
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ],
                        if (lastUploadAt > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Last successful upload: ${DateTime.fromMillisecondsSinceEpoch(lastUploadAt).toLocal().toString().split('.').first}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (_backupEnabled && activeTotal > 0) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Uploading image • ${(activeBytes / 1048576).toStringAsFixed(1)} / ${(activeTotal / 1048576).toStringAsFixed(1)} MB',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: (activeBytes / activeTotal).clamp(0.0, 1.0),
                          ),
                        ],
                        if (_state['email'] is String &&
                            (_state['email'] as String).isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Account: ${_state['email']}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (!_configured) ...[
                  const SizedBox(height: 12),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.info_outline),
                    title: Text('MEGA app key required'),
                    subtitle: Text(
                      'This build does not contain a MEGA developer app key. Register an app key with MEGA and add it as the MEGA_APP_KEY GitHub Actions secret before building the cloud-enabled APK.',
                    ),
                  ),
                ],
                if (!_signedIn && !_restoring && _configured) ...[
                  const SizedBox(height: 12),
                  Text('Sign in once', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _emailController,
                    enabled: !_working,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.username],
                    decoration: const InputDecoration(
                      labelText: 'MEGA email',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _passwordController,
                    enabled: !_working,
                    obscureText: _hidePassword,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'MEGA password',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () =>
                            setState(() => _hidePassword = !_hidePassword),
                        icon: Icon(_hidePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                      ),
                    ),
                    onSubmitted: (_) => _working ? null : _login(),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _working ? null : _login,
                    icon: const Icon(Icons.login),
                    label: Text(_working ? 'Signing in…' : 'Sign in to MEGA'),
                  ),
                ],
                if (_signedIn) ...[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Automatic cloud backup'),
                    subtitle: const Text(
                      'Upload newly generated images after generation finishes. Existing images are not uploaded.',
                    ),
                    value: _backupEnabled,
                    onChanged: _working ? null : _changeBackup,
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Wi-Fi only'),
                    subtitle: const Text(
                      'Queue uploads while connected through mobile data.',
                    ),
                    value: _wifiOnly,
                    onChanged: _working ? null : _changeWifiOnly,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow mobile data'),
                    subtitle: const Text(
                      'Separate permission for cellular uploads. Wi-Fi-only takes priority.',
                    ),
                    value: _allowMobileData,
                    onChanged: _working ? null : _changeMobileData,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _working ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _notice!,
                    style: TextStyle(
                      color: _noticeIsError
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Divider(),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.lock_outline),
                  title: Text('Encryption and privacy'),
                  subtitle: Text(
                    'The MEGA SDK encrypts files on this device before upload. The app stores only an encrypted MEGA session using Android Keystore. Your password and generation prompts are not saved or uploaded.',
                  ),
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.photo_library_outlined),
                  title: Text('What gets uploaded?'),
                  subtitle: Text(
                    'Only newly generated image bytes are queued when automatic backup is enabled. Prompts, negative prompts and generation settings are not sent.',
                  ),
                ),
              ],
            ),
    );
  }
}
