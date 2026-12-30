import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this is the Android Automotive OS build, the one that runs in the
/// car itself: `flutter build appbundle --flavor automotive`.
///
/// Fixed when the app is built, like the manifest it comes with. Android Auto
/// is not it: that one runs on the phone.
const bool isAutomotiveBuild = appFlavor == 'automotive';

/// [isAutomotiveBuild], for what a test needs to see both ways.
final runsInCarProvider = Provider<bool>((ref) => isAutomotiveBuild);
