// Flutter 3.50 moves Material to package:material_ui; keep material.dart so the
// example still builds on the oldest Flutter openpush supports.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:openpush/openpush.dart';

// Change these, run `openpush patch`, restart the app: the patch is working
// when the new value shows up without reinstalling.
const buildLabel = 'BUILD A';
const buildColor = Colors.indigo;

/// Events the plugin reported, newest first. In a real app, forward them:
/// `onEvent: (e) => Posthog().capture(eventName: e.name, properties: e.properties)`.
final reportedEvents = ValueNotifier<List<OpenPushEvent>>([]);

/// Stands in for the signed-in user's token. The example download API
/// (examples/download_api) accepts this one.
Future<String> currentUserToken() async => 'demo-user-token';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OpenPush.initialize(
    source: HttpPatchSource(
      const String.fromEnvironment('OPENPUSH_DOWNLOAD_URL'),
      headers: () async => {'authorization': 'Bearer ${await currentUserToken()}'},
    ),
    onEvent: (event) {
      debugPrint('openpush event: $event');
      reportedEvents.value = [event, ...reportedEvents.value];
    },
  );
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'openpush example',
      theme: ThemeData(colorSchemeSeed: buildColor, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    final openpush = OpenPush.instance;
    final info = openpush.info;
    return Scaffold(
      appBar: AppBar(title: const Text('openpush example')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 40),
            decoration: BoxDecoration(color: buildColor, borderRadius: BorderRadius.circular(16)),
            child: Column(
              children: [
                Text(
                  buildLabel,
                  style: const TextStyle(color: Colors.white, fontSize: 48, fontWeight: FontWeight.bold),
                ),
                Text(
                  openpush.runningPatch == null ? 'running bundled code' : 'running ${openpush.runningPatch}',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          ValueListenableBuilder<OpenPushStatus>(
            valueListenable: openpush.status,
            builder:
                (context, status, _) => ListTile(
                  leading: const Icon(Icons.sync),
                  title: const Text('Status'),
                  subtitle: Text(_describe(status)),
                ),
          ),
          if (info != null) ...[
            ListTile(
              leading: const Icon(Icons.phone_android),
              title: Text('${info.applicationId} ${info.releaseId}'),
              subtitle: Text('${info.abi} · engine ${openpush.config.engineRevision}'),
            ),
          ],
          ValueListenableBuilder<PatchState?>(
            valueListenable: openpush.state,
            builder:
                (context, state, _) =>
                    state == null
                        ? const SizedBox.shrink()
                        : Column(
                          children: [
                            ListTile(
                              leading: const Icon(Icons.layers),
                              title: Text('active: ${state.active ?? '-'}   staged: ${state.staged ?? '-'}'),
                              subtitle: Text(
                                'boot attempts ${state.bootAttempts}, failures ${state.bootFailures}'
                                '${state.badPatches.isEmpty ? '' : ' · blocked: ${state.badPatches.map((p) => p.patchNumber).join(', ')}'}',
                              ),
                            ),
                            for (final event in state.events.reversed.take(5))
                              ListTile(
                                dense: true,
                                leading: const Icon(Icons.history, size: 18),
                                title: Text('${event.type} patch ${event.patchNumber}'),
                                subtitle: event.detail.isEmpty ? null : Text(event.detail),
                              ),
                          ],
                        ),
          ),
          ValueListenableBuilder<List<OpenPushEvent>>(
            valueListenable: reportedEvents,
            builder:
                (context, events, _) => Column(
                  children: [
                    for (final event in events.take(4))
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.insights, size: 18),
                        title: Text(event.name),
                        subtitle: Text(
                          event.extra.entries
                              .map((e) => '${e.key.replaceFirst('openpush_', '')}: ${e.value}')
                              .join(' · '),
                        ),
                      ),
                  ],
                ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: openpush.checkForUpdate,
            icon: const Icon(Icons.download),
            label: const Text('Check for patch'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => openpush.rollback(),
            icon: const Icon(Icons.undo),
            label: const Text('Rollback to bundled code'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => throw StateError('simulated crash'),
            icon: const Icon(Icons.bug_report),
            label: const Text('Throw (does not crash the process)'),
          ),
        ],
      ),
    );
  }

  String _describe(OpenPushStatus status) => switch (status) {
    Idle() => 'idle',
    Disabled(:final reason) => 'disabled: $reason',
    Checking() => 'checking server…',
    Downloading(:final patchNumber, :final progress) =>
      'downloading patch $patchNumber: ${(progress * 100).toStringAsFixed(0)}%',
    Staged(:final patch) => '$patch staged — restart the app to boot it',
    UpToDate() => 'up to date',
    NotApplicable(:final reason) => 'not applicable: $reason',
    Failed(:final error) => 'failed: $error',
  };
}
