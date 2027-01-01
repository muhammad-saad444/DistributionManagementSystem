// Firestore reads and saves that don't keep a booker waiting on a weak signal.
//
// The phone keeps its own copy of everything it reads and writes (persistence is on in main.dart).
// A save is stored on the phone at once and sent to the server in the background, so there is no
// need to wait for the server to answer before moving on.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

/// Saves still on their way to the server after [quickWrite] stopped waiting for them.
final ValueNotifier<int> savesSyncing = ValueNotifier<int>(0);

/// A save that the server refused after [quickWrite] had already reported it saved.
final ValueNotifier<String?> saveProblem = ValueNotifier<String?>(null);

/// Waits for [write] at most [wait]. Returns true once the server has it and false if it is still
/// on its way (it's already stored on the phone and is sent when the signal allows). An error
/// within [wait] is thrown as before. An error after that runs [retry] when given; if there's no
/// retry, or it fails too, [saveProblem] says that [what] didn't save.
Future<bool> quickWrite(
  Future<void> write, {
  String what = 'A change',
  Duration wait = const Duration(milliseconds: 1500),
  Future<void> Function()? retry,
}) {
  final answer = Completer<bool>();
  var counted = false;
  final timer = Timer(wait, () {
    if (answer.isCompleted) return;
    counted = true;
    savesSyncing.value++;
    answer.complete(false);
  });
  void done() {
    if (counted) savesSyncing.value--;
  }

  write.then((_) {
    timer.cancel();
    if (!answer.isCompleted) answer.complete(true);
    done();
  }, onError: (Object e, StackTrace s) async {
    timer.cancel();
    if (!answer.isCompleted) {
      answer.completeError(e, s);
      return;
    }
    debugPrint('$what was not saved on the server: $e');
    try {
      if (retry != null) {
        await retry();
        return;
      }
    } catch (e2) {
      debugPrint('Retry failed: $e2');
    } finally {
      done();
    }
    saveProblem.value = "$what couldn't be saved on the server. Please check it and save it again.";
  });
  return answer.future;
}

/// Reads [q] from the server, or from this phone's copy when the server takes longer than [wait].
Future<QuerySnapshot<T>> quickQuery<T>(Query<T> q, {Duration wait = const Duration(seconds: 4)}) =>
    q.get().timeout(wait, onTimeout: () => q.get(const GetOptions(source: Source.cache)));

/// Reads [ref] from the server, or from this phone's copy when the server takes longer than [wait].
Future<DocumentSnapshot<T>> quickDoc<T>(DocumentReference<T> ref, {Duration wait = const Duration(seconds: 4)}) =>
    ref.get().timeout(wait, onTimeout: () => ref.get(const GetOptions(source: Source.cache)));

/// Shows "Syncing…" while saves are on their way, and a save the server refused.
class SyncStatus extends StatelessWidget {
  final Widget child;
  const SyncStatus({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom + 12;
    return Stack(
      children: [
        child,
        Positioned(
          left: 12,
          right: 12,
          bottom: bottom,
          child: ValueListenableBuilder<String?>(
            valueListenable: saveProblem,
            builder: (context, problem, _) => problem != null
                ? _Pill(
                    key: const ValueKey('problem'),
                    color: const Color(0xFFB3261E),
                    icon: Icons.error_outline,
                    text: problem,
                    onClose: () => saveProblem.value = null,
                  )
                : ValueListenableBuilder<int>(
                    valueListenable: savesSyncing,
                    builder: (context, n, _) => n <= 0
                        ? const SizedBox.shrink()
                        : _Pill(
                            key: const ValueKey('syncing'),
                            color: const Color(0xFF15263F),
                            icon: Icons.cloud_upload_outlined,
                            text: n == 1 ? 'Saved on this phone · syncing…' : '$n saves on this phone · syncing…',
                          ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;
  final VoidCallback? onClose;
  const _Pill({super.key, required this.color, required this.icon, required this.text, this.onClose});

  @override
  Widget build(BuildContext context) => Center(
        child: Material(
          color: color,
          elevation: 3,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 8, onClose == null ? 14 : 4, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: Colors.white),
                const SizedBox(width: 8),
                Flexible(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 12.5))),
                if (onClose != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    color: Colors.white,
                    onPressed: onClose,
                    // Not a tooltip: this sits above the app's screens, where tooltips can't be drawn.
                    icon: const Icon(Icons.close, semanticLabel: 'Close'),
                  ),
              ],
            ),
          ),
        ),
      );
}
