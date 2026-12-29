// Provider-aware workflow shared by Settings and the isolated emulator proof.
// No call stores credentials; the email in a form is never used as profile data.
class AccountIdentity {
  final String uid;
  final Set<String> providers;
  final String? googleSubject, email;
  final bool verified, anonymous;
  const AccountIdentity(
    this.uid,
    this.providers,
    this.googleSubject,
    this.email,
    this.verified, {
    this.anonymous = false,
  });

  bool get signedIn => !anonymous && uid.isNotEmpty && !uid.contains('/');
  bool get passwordLinked => signedIn && providers.contains('password');
  // Google-owned/linked email must not be silently reassigned by this client.
  bool get canChangeEmail => passwordLinked && providers.length == 1;
  bool sameOwner(AccountIdentity? other) =>
      other != null &&
      signedIn &&
      other.signedIn &&
      uid == other.uid &&
      googleSubject == other.googleSubject &&
      providers.length == other.providers.length &&
      providers.containsAll(other.providers);
}

class AccountCredentialError implements Exception {
  final String code;
  const AccountCredentialError(this.code);
  @override
  String toString() => switch (code) {
    'provider' => 'Manage these credentials with your sign-in provider.',
    'session' => 'Your sign-in changed. Reopen Settings and try again.',
    'email' => 'Enter a different valid email address.',
    _ => 'Could not confirm this account change.',
  };
}

class AccountCredentials {
  final AccountIdentity? Function() current;
  final Future<void> Function(String uid, String currentPassword)
  reauthenticate;
  final Future<void> Function(String uid, String email) sendVerification;
  final Future<void> Function(String uid, String password) updatePassword;
  final Future<void> Function(String uid) reload;
  final Future<void> Function(String uid, String verifiedEmail) mirrorEmail;

  AccountCredentials({
    required this.current,
    required this.reauthenticate,
    required this.sendVerification,
    required this.updatePassword,
    required this.reload,
    required this.mirrorEmail,
  });

  AccountIdentity _owner(String requestedUid) {
    final owner = current();
    if (owner == null || !owner.signedIn || owner.uid != requestedUid) {
      throw const AccountCredentialError('session');
    }
    return owner;
  }

  AccountIdentity _check(AccountIdentity owner) {
    final now = current();
    if (!owner.sameOwner(now)) throw const AccountCredentialError('session');
    return now!;
  }

  Future<void> requestEmail(
    String uid,
    String requested,
    String password,
  ) async {
    final owner = _owner(uid);
    if (!owner.canChangeEmail) throw const AccountCredentialError('provider');
    final email = requested.trim();
    if (email.isEmpty ||
        !email.contains('@') ||
        email.toLowerCase() == owner.email?.trim().toLowerCase()) {
      throw const AccountCredentialError('email');
    }
    await reauthenticate(uid, password);
    _check(owner);
    await sendVerification(uid, email);
    // Requesting an email is NOT evidence that the recipient verified it.
    // Never write requested or staged values to the Firestore profile.
    _check(owner);
  }

  Future<void> changePassword(
    String uid,
    String currentPassword,
    String next,
  ) async {
    final owner = _owner(uid);
    if (!owner.passwordLinked) throw const AccountCredentialError('provider');
    await reauthenticate(uid, currentPassword);
    _check(owner);
    await updatePassword(uid, next);
    _check(owner);
  }

  // A separate explicit operation. False means verified change not observed.
  // The pending address may guide UX, but is never the value written.
  Future<bool> refreshVerifiedEmail(String uid, {String? expected}) async {
    final owner = _owner(uid);
    await reload(uid);
    final now = _check(owner);
    final verifiedEmail = now.email;
    if (!now.verified ||
        verifiedEmail == null ||
        verifiedEmail.isEmpty ||
        (expected != null &&
            verifiedEmail.toLowerCase() != expected.trim().toLowerCase())) {
      return false;
    }
    await mirrorEmail(uid, verifiedEmail);
    _check(owner);
    return true;
  }
}
