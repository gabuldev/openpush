/// Open source code push for Flutter.
///
/// ```dart
/// Future<void> main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   await OpenPush.initialize(); // reads the --dart-define values set by the openpush CLI
///   runApp(const MyApp());
/// }
/// ```
library;

export 'src/config.dart';
export 'src/event_reporter.dart';
export 'src/events.dart';
export 'src/openpush.dart';
export 'src/source.dart';
export 'src/state.dart';
export 'src/status.dart';

export 'package:openpush_protocol/openpush_protocol.dart' show PatchArtifact, SignedEnvelope;
