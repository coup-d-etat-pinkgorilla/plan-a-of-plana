// R-33 ②(CM 2026-11-25 16:35): 진단 보고서의 경로에서 사용자 폴더(Windows 사용자 이름)를 가린다.
import 'package:ba_planner_v7/services/diagnostics_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the given user folder is replaced in both slash forms and any case', () {
    const profile = r'C:\Users\Kim Lee';
    final text = redactUserProfilePath(
      r'executable=c:\users\kim lee\Plan A\app\backend\.venv\Scripts\python.exe'
      ' and C:/Users/Kim Lee/Plan A/app',
      userProfile: profile,
    );
    expect(text, isNot(contains('Kim Lee')));
    expect(text, isNot(contains('kim lee')));
    expect(
      text,
      r'executable=%USERPROFILE%\Plan A\app\backend\.venv\Scripts\python.exe'
      ' and %USERPROFILE%/Plan A/app',
    );
  });

  test('another user folder in a backend traceback is replaced too', () {
    final text = redactDiagnosticText(
      r'File "D:\Users\someone\planner\backend\core\scanner_session.py", line 3',
    );
    expect(text, isNot(contains('someone')));
    expect(
      text,
      contains(r'%USERPROFILE%\planner\backend\core\scanner_session.py'),
    );
  });

  test('launch info is redacted for both secrets and the user folder', () {
    const info = BackendLaunchInfo(
      configured: true,
      resolved: true,
      executable:
          r'C:\Users\someone\Plan A\app\backend\.venv\Scripts\python.exe',
      arguments: ['-m', 'core.backend_process', '--token', 'secret-value'],
      workingDirectory: r'C:\Users\someone\Plan A\app\backend',
    );
    final redacted = info.redacted();
    expect(redacted.executable, startsWith('%USERPROFILE%'));
    expect(redacted.workingDirectory, r'%USERPROFILE%\Plan A\app\backend');
    expect(redacted.arguments.join(' '), isNot(contains('secret-value')));
  });

  test('an authorization header with a bearer token keeps no token', () {
    final text = redactDiagnosticText('Authorization: Bearer abc.def-123');
    expect(text, isNot(contains('abc.def-123')));
    expect(text, contains('<redacted>'));
    expect(
      redactDiagnosticText('header bearer xyz-1 ok'),
      'header Bearer <redacted> ok',
    );
  });

  test('paths outside a user folder stay as they are', () {
    const path = r'C:\Program Files\Plan A of Plana\app\backend';
    expect(redactDiagnosticText(path), path);
    expect(
      redactUserProfilePath('connection=connected', userProfile: 'C:'),
      'connection=connected',
    );
  });
}
