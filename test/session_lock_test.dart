import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/session_lock.dart';

void main() {
  late DateTime now;
  late SessionLock sessionLock;

  setUp(() {
    now = DateTime.utc(2026, 6, 1, 12, 0, 0);
    sessionLock = SessionLock(clock: () => now);
  });

  void advance(Duration delta) {
    now = now.add(delta);
  }

  test('ignores all events while locked', () {
    expect(sessionLock.isUnlocked, isFalse);
    expect(sessionLock.onScreenOff(), isNull);
    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 0), isNull);
    expect(sessionLock.onResumed(backgroundLockMinutes: 5), isNull);
    advance(const Duration(hours: 2));
    expect(sessionLock.evaluateForegroundIdle(), isNull);
  });

  test('locks after foreground idle timeout and resets deadline on user activity', () {
    sessionLock.markUnlocked();

    advance(const Duration(minutes: 29, seconds: 59));
    expect(sessionLock.evaluateForegroundIdle(), isNull);

    sessionLock.registerUserActivity();
    advance(const Duration(minutes: 20));
    expect(sessionLock.evaluateForegroundIdle(), isNull);

    advance(const Duration(minutes: 10));
    expect(sessionLock.evaluateForegroundIdle(), AutoLockReason.foregroundIdle);
    expect(sessionLock.isUnlocked, isFalse);

    // Subsequent evaluations are idempotent once locked.
    expect(sessionLock.evaluateForegroundIdle(), isNull);
  });

  test('locks immediately on background when grace period is 0', () {
    sessionLock.markUnlocked();
    expect(
      sessionLock.onBackgrounded(backgroundLockMinutes: 0),
      AutoLockReason.backgroundTimeout,
    );
    expect(sessionLock.isUnlocked, isFalse);
  });

  test('respects configured background grace period on resume', () {
    sessionLock.markUnlocked();

    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 5), isNull);
    expect(sessionLock.isInBackground, isTrue);

    // Duplicate background signals do not reset the original timestamp.
    advance(const Duration(minutes: 3));
    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 5), isNull);

    // Foreground idle & activity are ignored while in background.
    sessionLock.registerUserActivity();
    expect(sessionLock.evaluateForegroundIdle(), isNull);

    // Returning before 5 minutes keeps the session unlocked.
    advance(const Duration(minutes: 1, seconds: 59));
    expect(sessionLock.onResumed(backgroundLockMinutes: 5), isNull);
    expect(sessionLock.isInBackground, isFalse);
    expect(sessionLock.isUnlocked, isTrue);

    // Staying in background for >= 5 minutes locks on resume.
    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 5), isNull);
    advance(const Duration(minutes: 5));
    expect(
      sessionLock.onResumed(backgroundLockMinutes: 5),
      AutoLockReason.backgroundTimeout,
    );
    expect(sessionLock.isUnlocked, isFalse);
  });

  test('exempts nested external flows from background locking', () {
    sessionLock.markUnlocked();
    sessionLock.beginExternalFlow();
    sessionLock.beginExternalFlow();
    expect(sessionLock.isInExternalFlow, isTrue);

    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 0), isNull);
    expect(sessionLock.isInBackground, isFalse);
    expect(sessionLock.isUnlocked, isTrue);

    sessionLock.endExternalFlow();
    expect(sessionLock.isInExternalFlow, isTrue);
    expect(sessionLock.onBackgrounded(backgroundLockMinutes: 0), isNull);

    sessionLock.endExternalFlow();
    expect(sessionLock.isInExternalFlow, isFalse);
    expect(
      sessionLock.onBackgrounded(backgroundLockMinutes: 0),
      AutoLockReason.backgroundTimeout,
    );
  });

  test('locks immediately on screen off even during background or external flow', () {
    sessionLock.markUnlocked();
    sessionLock.beginExternalFlow();

    expect(sessionLock.onScreenOff(), AutoLockReason.screenOff);
    expect(sessionLock.isUnlocked, isFalse);
    expect(sessionLock.onScreenOff(), isNull);
  });
}
