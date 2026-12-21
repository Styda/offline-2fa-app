enum AutoLockReason {
  foregroundIdle,
  backgroundTimeout,
  screenOff,
}

class SessionLock {
  SessionLock({
    this.foregroundIdleTimeout = defaultForegroundIdleTimeout,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const Duration defaultForegroundIdleTimeout = Duration(minutes: 30);

  final Duration foregroundIdleTimeout;
  final DateTime Function() _clock;

  bool _unlocked = false;
  DateTime? _lastActivity;
  DateTime? _backgroundSince;
  int _externalFlowDepth = 0;

  bool get isUnlocked => _unlocked;
  bool get isInBackground => _backgroundSince != null;
  bool get isInExternalFlow => _externalFlowDepth > 0;

  void markUnlocked() {
    _unlocked = true;
    _lastActivity = _clock();
    _backgroundSince = null;
  }

  void markLocked() {
    _unlocked = false;
    _lastActivity = null;
    _backgroundSince = null;
  }

  void registerUserActivity() {
    if (!_unlocked || _backgroundSince != null) {
      return;
    }
    _lastActivity = _clock();
  }

  void beginExternalFlow() {
    _externalFlowDepth++;
  }

  void endExternalFlow() {
    if (_externalFlowDepth > 0) {
      _externalFlowDepth--;
    }
  }

  AutoLockReason? onBackgrounded({required int backgroundLockMinutes}) {
    if (!_unlocked || _externalFlowDepth > 0 || _backgroundSince != null) {
      return null;
    }
    _backgroundSince = _clock();
    if (backgroundLockMinutes <= 0) {
      markLocked();
      return AutoLockReason.backgroundTimeout;
    }
    return null;
  }

  AutoLockReason? onResumed({required int backgroundLockMinutes}) {
    if (!_unlocked) {
      return null;
    }
    final since = _backgroundSince;
    if (since == null) {
      return null;
    }
    _backgroundSince = null;
    if (backgroundLockMinutes > 0 &&
        _clock().difference(since) >= Duration(minutes: backgroundLockMinutes)) {
      markLocked();
      return AutoLockReason.backgroundTimeout;
    }
    return null;
  }

  AutoLockReason? onScreenOff() {
    if (!_unlocked) {
      return null;
    }
    markLocked();
    return AutoLockReason.screenOff;
  }

  AutoLockReason? evaluateForegroundIdle() {
    if (!_unlocked || _backgroundSince != null) {
      return null;
    }
    final last = _lastActivity;
    if (last != null && _clock().difference(last) >= foregroundIdleTimeout) {
      markLocked();
      return AutoLockReason.foregroundIdle;
    }
    return null;
  }
}
