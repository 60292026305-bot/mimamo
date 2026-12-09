/// 入力バリデーション関数のユニットテスト。
///
/// メール（RFC 5322）, パスワード（8〜128文字・大文字・小文字・数字各1字以上）,
/// 電話番号（E.164）, PairingCode, 認証コードの各ケースを検証する。
///
/// 参照要件: Requirements 2.2, 2.6, 3.1, 3.3
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mimamo/core/validators.dart';

void main() {
  // -------------------------------------------------------------------------
  // メールアドレスバリデーション
  // -------------------------------------------------------------------------
  group('validateEmail', () {
    test('有効なメールアドレスは null を返す', () {
      expect(validateEmail('user@example.com'), isNull);
      expect(validateEmail('name.surname@domain.co.jp'), isNull);
      expect(validateEmail('a_b+c@example.org'), isNull);
      expect(validateEmail('USER@EXAMPLE.COM'), isNull);
      expect(validateEmail("o'neil@example.com"), isNull);
    });

    test('空文字・null はエラーメッセージを返す', () {
      expect(validateEmail(null), isNotNull);
      expect(validateEmail(''), isNotNull);
      expect(validateEmail('   '), isNotNull);
    });

    test('ローカル部に無効な文字を含む場合はエラー', () {
      expect(validateEmail('user name@example.com'), isNotNull);
      expect(validateEmail('user@example..com'), isNotNull);
    });

    test('@ を含まない文字列はエラー', () {
      expect(validateEmail('userexample.com'), isNotNull);
      expect(validateEmail('user@'), isNotNull);
      expect(validateEmail('@example.com'), isNotNull);
    });

    test('ドメインの TLD が短すぎる場合はエラー', () {
      expect(validateEmail('user@example.c'), isNotNull);
    });

    test('日本語文字を含む場合はエラー', () {
      expect(validateEmail('ユーザー@example.com'), isNotNull);
      expect(validateEmail('user@例え.com'), isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // パスワードバリデーション
  // -------------------------------------------------------------------------
  group('validatePassword', () {
    test('有効なパスワードは null を返す', () {
      expect(validatePassword('Abcdef1!'), isNull);
      expect(validatePassword('Password123'), isNull);
      expect(validatePassword('STRONGpass2024'), isNull);
      // 128文字ちょうど
      final long = 'Aa1${'a' * 125}';
      expect(validatePassword(long), isNull);
    });

    test('空・null はエラー', () {
      expect(validatePassword(null), isNotNull);
      expect(validatePassword(''), isNotNull);
    });

    test('7文字以下はエラー', () {
      expect(validatePassword('Aa1aaaa'), isNotNull); // 7文字
      expect(validatePassword('A1a'), isNotNull);
    });

    test('129文字以上はエラー', () {
      final tooLong = 'Aa1${'a' * 126}';
      expect(tooLong.length, greaterThan(128));
      expect(validatePassword(tooLong), isNotNull);
    });

    test('大文字を含まない場合はエラー', () {
      expect(validatePassword('password1'), isNotNull);
      expect(validatePassword('abcdef1234'), isNotNull);
    });

    test('小文字を含まない場合はエラー', () {
      expect(validatePassword('PASSWORD1'), isNotNull);
      expect(validatePassword('ABCDEF1234'), isNotNull);
    });

    test('数字を含まない場合はエラー', () {
      expect(validatePassword('Abcdefgh'), isNotNull);
      expect(validatePassword('ABCabcabc'), isNotNull);
    });

    test('8文字ちょうどで全条件を満たす場合は OK', () {
      expect(validatePassword('Abcd1234'), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // 電話番号バリデーション（E.164）
  // -------------------------------------------------------------------------
  group('validatePhoneNumber (E.164)', () {
    test('有効な E.164 電話番号は null を返す', () {
      expect(validatePhoneNumber('+819012345678'), isNull);
      expect(validatePhoneNumber('+18005551234'), isNull);
      expect(validatePhoneNumber('+442071234567'), isNull);
      expect(validatePhoneNumber('+1'), isNull); // 最低1桁
      // 15桁ちょうど
      expect(validatePhoneNumber('+123456789012345'), isNull);
    });

    test('空・null はエラー', () {
      expect(validatePhoneNumber(null), isNotNull);
      expect(validatePhoneNumber(''), isNotNull);
    });

    test('+ で始まらない場合はエラー', () {
      expect(validatePhoneNumber('819012345678'), isNotNull);
      expect(validatePhoneNumber('09012345678'), isNotNull);
      expect(validatePhoneNumber(' 819012345678'), isNotNull);
    });

    test('+ の後に数字以外が含まれる場合はエラー', () {
      expect(validatePhoneNumber('+81-90-1234-5678'), isNotNull);
      expect(validatePhoneNumber('+81 9012345678'), isNotNull);
      expect(validatePhoneNumber('+81#0'), isNotNull);
    });

    test('16桁以上の数字はエラー', () {
      expect(validatePhoneNumber('+1234567890123456'), isNotNull);
    });

    test('+ のみはエラー', () {
      expect(validatePhoneNumber('+'), isNotNull);
    });

    test('日本語表記はエラー', () {
      expect(validatePhoneNumber('090-1234-5678'), isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // PairingCode バリデーション
  // -------------------------------------------------------------------------
  group('validatePairingCode', () {
    test('有効なコードは null を返す', () {
      expect(validatePairingCode('ABCDEF'), isNull);
      expect(validatePairingCode('A1B2C3'), isNull);
      expect(validatePairingCode('123456'), isNull);
      expect(validatePairingCode('ZZZZZZ'), isNull);
    });

    test('空・null はエラー', () {
      expect(validatePairingCode(null), isNotNull);
      expect(validatePairingCode(''), isNotNull);
    });

    test('5文字・7文字はエラー', () {
      expect(validatePairingCode('ABCDE'), isNotNull);
      expect(validatePairingCode('ABCDEFG'), isNotNull);
    });

    test('小文字を含む場合はエラー', () {
      expect(validatePairingCode('abcDEF'), isNotNull);
      expect(validatePairingCode('Abc123'), isNotNull);
    });

    test('記号を含む場合はエラー', () {
      expect(validatePairingCode('ABC-12'), isNotNull);
      expect(validatePairingCode('ABC 12'), isNotNull);
      expect(validatePairingCode('ABC@12'), isNotNull);
    });
  });

  // -------------------------------------------------------------------------
  // 認証コード バリデーション
  // -------------------------------------------------------------------------
  group('validateVerificationCode', () {
    test('6桁の数字は null を返す', () {
      expect(validateVerificationCode('000000'), isNull);
      expect(validateVerificationCode('123456'), isNull);
      expect(validateVerificationCode('987654'), isNull);
      expect(validateVerificationCode('999999'), isNull);
    });

    test('空・null はエラー', () {
      expect(validateVerificationCode(null), isNotNull);
      expect(validateVerificationCode(''), isNotNull);
    });

    test('5桁・7桁はエラー', () {
      expect(validateVerificationCode('12345'), isNotNull);
      expect(validateVerificationCode('1234567'), isNotNull);
    });

    test('数字以外を含む場合はエラー', () {
      expect(validateVerificationCode('12345A'), isNotNull);
      expect(validateVerificationCode('12345a'), isNotNull);
      expect(validateVerificationCode('123-45'), isNotNull);
      expect(validateVerificationCode('12 3456'), isNotNull);
    });

    test('先頭0埋めも許容', () {
      expect(validateVerificationCode('001234'), isNull);
      expect(validateVerificationCode('000000'), isNull);
    });
  });
}
