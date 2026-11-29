import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import './app_language.dart';
import './auth_service.dart';

class UserProfile {
  final String id;

  /// The display name (profiles.full_name), shown everywhere.
  final String fullName;

  /// The research ID (REDCap participant_code). Patients only; null for
  /// Careteam/Admin accounts.
  final String? username;
  final String? email;
  final String? phone;

  const UserProfile({
    required this.id,
    required this.fullName,
    this.username,
    this.email,
    this.phone,
  });

  /// Stored as "+digits" / digits; shown as (949) 555-0100 for US numbers.
  String? get phoneDisplay {
    final p = phone;
    if (p == null || p.isEmpty) return null;
    final us10 = RegExp(r'^(\d{3})(\d{3})(\d{4})$').firstMatch(p);
    if (us10 != null) {
      return '(${us10[1]}) ${us10[2]}-${us10[3]}';
    }
    final us11 = RegExp(r'^\+?1(\d{3})(\d{3})(\d{4})$').firstMatch(p);
    if (us11 != null) {
      return '+1 (${us11[1]}) ${us11[2]}-${us11[3]}';
    }
    return p;
  }

  String get displayName =>
      fullName.trim().isNotEmpty ? fullName : (username ?? email ?? '');

  String get firstName {
    final n = displayName.trim();
    return n.isEmpty ? '' : n.split(RegExp(r'\s+')).first;
  }

  String get initial {
    final n = displayName.trim();
    return n.isEmpty ? '?' : n.substring(0, 1).toUpperCase();
  }
}

class ProfileException implements Exception {
  final String message;
  final bool missing;
  const ProfileException(this.message, {this.missing = false});
  @override
  String toString() => message;
}

/// Loads/updates the signed-in user's profile. Results are only returned if the
/// account is still the same one that started the request.
class ProfileService {
  ProfileService._();
  static final ProfileService instance = ProfileService._();

  SupabaseClient get _client => Supabase.instance.client;

  Future<UserProfile> loadMine() async {
    final auth = AuthService.instance;
    final uid = auth.userId;
    final gen = auth.generation;
    if (uid == null) throw ProfileException(appL10n.profileErrorSignIn);

    try {
      final row = await _client
          .from('profiles')
          .select('id, full_name, username, phone')
          .eq('id', uid)
          .maybeSingle();

      if (auth.generation != gen) {
        throw ProfileException(appL10n.profileErrorSessionChanged);
      }
      if (row == null) {
        throw ProfileException(appL10n.profileErrorMissing, missing: true);
      }
      return UserProfile(
        id: row['id'] as String,
        fullName: (row['full_name'] as String?) ?? '',
        username: row['username'] as String?,
        email: auth.email,
        phone: row['phone'] as String?,
      );
    } on PostgrestException catch (e) {
      debugPrint('ProfileService.loadMine failed: $e');
      if (e.code == '42501') {
        throw ProfileException(appL10n.profileErrorPermission);
      }
      throw ProfileException(appL10n.profileErrorLoad);
    } on ProfileException {
      rethrow;
    } catch (_) {
      throw ProfileException(appL10n.profileErrorLoad);
    }
  }

  Future<UserProfile> updateFullName(String fullName) async {
    final auth = AuthService.instance;
    final uid = auth.userId;
    if (uid == null) throw ProfileException(appL10n.profileErrorSignIn);
    final name = fullName.trim();
    if (name.isEmpty) throw ProfileException(appL10n.profileErrorNameEmpty);
    try {
      await _client.from('profiles').update({'full_name': name}).eq('id', uid);
    } catch (e) {
      debugPrint('ProfileService.updateFullName failed: $e');
      throw ProfileException(appL10n.profileErrorSaveName);
    }
    return loadMine();
  }

  /// Changes the signed-in patient's research ID (username). The server checks
  /// the format and that no other account uses it, and records the change.
  Future<UserProfile> updateUsername(String username) async {
    final auth = AuthService.instance;
    if (auth.userId == null) throw ProfileException(appL10n.profileErrorSignIn);
    final value = username.trim();
    if (!usernamePattern.hasMatch(value)) {
      throw ProfileException(appL10n.validationUsernameFormat);
    }
    try {
      await _client.rpc('set_my_username', params: {'p_username': value});
    } on PostgrestException catch (e) {
      debugPrint('ProfileService.updateUsername failed: $e');
      if (e.code == '23505') {
        throw ProfileException(appL10n.authErrorUsernameRejected);
      }
      if (e.code == '22023') {
        throw ProfileException(appL10n.validationUsernameFormat);
      }
      throw ProfileException(appL10n.profileErrorSaveUsername);
    } catch (e) {
      debugPrint('ProfileService.updateUsername failed: $e');
      throw ProfileException(appL10n.profileErrorSaveUsername);
    }
    return loadMine();
  }

  /// Changes the signed-in user's phone number, or removes it (empty). The
  /// server stores it as an optional "+" and digits and logs the change.
  Future<UserProfile> updatePhone(String phone) async {
    final uid = AuthService.instance.userId;
    if (uid == null) throw ProfileException(appL10n.profileErrorSignIn);
    final value = phone.trim();
    if (value.isNotEmpty && !isValidPhone(value)) {
      throw ProfileException(appL10n.validationPhoneInvalid);
    }
    try {
      await _client
          .from('profiles')
          .update({'phone': value.isEmpty ? null : value})
          .eq('id', uid);
    } on PostgrestException catch (e) {
      debugPrint('ProfileService.updatePhone failed: $e');
      if (e.code == '23514') {
        throw ProfileException(appL10n.validationPhoneInvalid);
      }
      throw ProfileException(appL10n.profileErrorSavePhone);
    } catch (e) {
      debugPrint('ProfileService.updatePhone failed: $e');
      throw ProfileException(appL10n.profileErrorSavePhone);
    }
    return loadMine();
  }

  /// Same rule as sign-up and the server: 3–20 letters or digits.
  static final RegExp usernamePattern = RegExp(r'^[A-Za-z0-9]{3,20}$');

  /// Same rule as sign-up and the server: digits with optional "+", spaces,
  /// ( ) . - and 7–15 digits in all.
  static bool isValidPhone(String value) {
    final t = value.trim();
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    return RegExp(r'^\+?[0-9 ().-]+$').hasMatch(t) &&
        digits.length >= 7 &&
        digits.length <= 15;
  }

  /// The stored form of a phone number: optional "+" then digits ('' = none).
  static String normalizePhone(String value) {
    final t = value.trim();
    if (t.isEmpty) return '';
    return (t.startsWith('+') ? '+' : '') + t.replaceAll(RegExp(r'[^0-9]'), '');
  }
}
